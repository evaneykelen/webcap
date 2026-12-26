import AppKit
import CoreGraphics
import Foundation
import ImageIO
import WebKit

private final class CaptureWindow: NSWindow {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}

@MainActor
final class WebRenderer: NSObject, WKNavigationDelegate {
    private var offscreenWindow: NSWindow?
    private var webView: WKWebView?
    private var navigationContinuation: CheckedContinuation<Void, Error>?
    private var timeoutTask: Task<Void, Never>?

    @discardableResult
    func capture(target: NormalizedURL,
                 resolution: CaptureResolution,
                 scale: CaptureScale = .x1,
                 ignoreHeight: Bool = false,
                 wait: CaptureWait = .auto,
                 onStatus: (@MainActor (String) -> Void)? = nil,
                 outputURL: URL) async throws -> CaptureResolution {
        if target.isFileURL && !FileManager.default.fileExists(atPath: target.url.path) {
            throw WebcapError.message("Local file not found: \(target.url.path)")
        }

        defer { teardown() }

        let size = NSSize(width: resolution.width, height: resolution.height)
        let origin = NSScreen.main?.frame.origin ?? .zero
        let frame = NSRect(origin: origin, size: size)

        // Keep the window on-screen (nearly invisible and click-through) so WindowServer
        // does not mark it occluded and WebKit continues firing requestAnimationFrame.
        let window = CaptureWindow(
            contentRect: frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.alphaValue = 0.001
        window.ignoresMouseEvents = true
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        window.setFrame(frame, display: true)

        let config = WKWebViewConfiguration()
        if wait == .auto {
            let trackerScript = WKUserScript(
                source: Self.activityTrackerScript,
                injectionTime: .atDocumentStart,
                forMainFrameOnly: true
            )
            config.userContentController.addUserScript(trackerScript)
        }

        let wv = WKWebView(frame: NSRect(origin: .zero, size: size),
                           configuration: config)
        wv.navigationDelegate = self
        window.contentView = wv
        window.orderBack(nil)

        offscreenWindow = window
        webView = wv

        onStatus?("Loading page…")
        try await loadAndWait(target: target, webView: wv)

        switch wait {
        case .none:
            await waitForPageReady(webView: wv)
        case .auto:
            onStatus?("Waiting for page to settle…")
            await waitForAutoSettle(webView: wv, quietMs: 450, maxWaitMs: 6000)
            await waitForPageReady(webView: wv)
        case .fixed(let seconds):
            let label = seconds.rounded() == seconds
                ? "\(Int(seconds))s"
                : String(format: "%.1fs", seconds)
            onStatus?("Waiting \(label)…")
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            await waitForPageReady(webView: wv)
        }

        var finalLogical = resolution
        if ignoreHeight {
            let measured = await measureDocumentHeight(webView: wv)
            let targetHeight = CaptureResolution.clampedFullPageHeight(measured ?? resolution.height)
            finalLogical = CaptureResolution(width: resolution.width, height: targetHeight)

            if finalLogical.height != resolution.height {
                let fullSize = NSSize(width: finalLogical.width, height: finalLogical.height)
                window.setFrame(NSRect(origin: origin, size: fullSize), display: true)
                wv.frame = NSRect(origin: .zero, size: fullSize)
                if wait == .auto {
                    await waitForAutoSettle(webView: wv, quietMs: 350, maxWaitMs: 2500)
                }
                await waitForPageReady(webView: wv, eagerLoadImages: true)
            }
        }

        let outputPixels = finalLogical.scaled(by: scale)
        onStatus?("Capturing \(outputPixels.label) PNG…")
        let windowBackingScale = max(1.0, Double(window.backingScaleFactor))
        let snapshotPointsWidth = max(
            Double(finalLogical.width),
            Double(outputPixels.width) / windowBackingScale
        )

        if outputPixels.height <= 8192 {
            let snapshot = try await takeSnapshot(
                webView: wv,
                rect: CGRect(x: 0, y: 0, width: finalLogical.width, height: finalLogical.height),
                snapshotWidth: snapshotPointsWidth
            )
            try writePNG(image: snapshot,
                         resolution: outputPixels,
                         dpi: scale.dpi,
                         to: outputURL)
        } else {
            try await writeSlicedPNG(webView: wv,
                                     logicalResolution: finalLogical,
                                     outputPixels: outputPixels,
                                     scale: scale,
                                     snapshotPointsWidth: snapshotPointsWidth,
                                     to: outputURL)
        }

        return outputPixels
    }

    private func measureDocumentHeight(webView: WKWebView) async -> Int? {
        let script = """
        const body = document.body;
        const doc = document.documentElement;
        return Math.ceil(Math.max(
          body ? body.scrollHeight : 0,
          body ? body.offsetHeight : 0,
          doc ? doc.scrollHeight : 0,
          doc ? doc.offsetHeight : 0
        ));
        """

        return await withCheckedContinuation { (continuation: CheckedContinuation<Int?, Never>) in
            webView.callAsyncJavaScript(script, arguments: [:], in: nil, in: .page) { result in
                if case .success(let value) = result {
                    if let num = value as? NSNumber {
                        continuation.resume(returning: num.intValue)
                        return
                    }
                    if let intVal = value as? Int {
                        continuation.resume(returning: intVal)
                        return
                    }
                    if let dblVal = value as? Double {
                        continuation.resume(returning: Int(ceil(dblVal)))
                        return
                    }
                }
                continuation.resume(returning: nil)
            }
        }
    }

    private func takeSnapshot(webView: WKWebView,
                              rect: CGRect,
                              snapshotWidth: Double) async throws -> NSImage {
        let config = WKSnapshotConfiguration()
        config.rect = rect
        config.snapshotWidth = NSNumber(value: snapshotWidth)
        config.afterScreenUpdates = true

        return try await withCheckedThrowingContinuation { continuation in
            webView.takeSnapshot(with: config) { image, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if let image {
                    continuation.resume(returning: image)
                } else {
                    continuation.resume(throwing: WebcapError.message(
                        "WebKit returned an empty snapshot image."
                    ))
                }
            }
        }
    }

    private func writeSlicedPNG(webView: WKWebView,
                                logicalResolution: CaptureResolution,
                                outputPixels: CaptureResolution,
                                scale: CaptureScale,
                                snapshotPointsWidth: Double,
                                to outputURL: URL) async throws {
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil,
                  width: outputPixels.width,
                  height: outputPixels.height,
                  bitsPerComponent: 8,
                  bytesPerRow: outputPixels.width * 4,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
              ) else {
            throw WebcapError.message("Failed to allocate \(outputPixels.label) bitmap context.")
        }

        let bounds = CGRect(x: 0, y: 0, width: outputPixels.width, height: outputPixels.height)
        ctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        ctx.fill(bounds)
        ctx.interpolationQuality = .high

        let sliceLogicalMaxHeight = max(256, 4096 / scale.rawValue)
        var sliceY = 0
        while sliceY < logicalResolution.height {
            let sliceH = min(sliceLogicalMaxHeight, logicalResolution.height - sliceY)
            let rect = CGRect(x: 0, y: sliceY, width: logicalResolution.width, height: sliceH)
            let image = try await takeSnapshot(webView: webView,
                                               rect: rect,
                                               snapshotWidth: snapshotPointsWidth)
            let pixelSliceH = sliceH * scale.rawValue
            var proposed = CGRect(x: 0, y: 0, width: outputPixels.width, height: pixelSliceH)
            guard let cgSlice = image.cgImage(forProposedRect: &proposed, context: nil, hints: nil) else {
                throw WebcapError.message("Failed to extract CGImage for slice at y=\(sliceY).")
            }
            // CoreGraphics uses a bottom-left origin; web coordinates use top-left.
            let destRect = CGRect(x: 0,
                                  y: (logicalResolution.height - sliceY - sliceH) * scale.rawValue,
                                  width: outputPixels.width,
                                  height: pixelSliceH)
            ctx.draw(cgSlice, in: destRect)
            sliceY += sliceH
        }

        guard let finalImage = ctx.makeImage() else {
            throw WebcapError.message("Failed to create final \(outputPixels.label) CGImage.")
        }
        try saveCGImageAsPNG(finalImage, dpi: scale.dpi, to: outputURL)
    }

    private static let activityTrackerScript = """
    (() => {
      if (window.__webcapTracker) return;
      let pending = 0;
      let lastActivity = Date.now();
      const bump = () => { lastActivity = Date.now(); };

      if (typeof window.fetch === 'function') {
        const origFetch = window.fetch;
        window.fetch = function (...args) {
          pending += 1;
          bump();
          let finished = false;
          const finish = () => {
            if (finished) return;
            finished = true;
            pending = Math.max(0, pending - 1);
            bump();
          };
          try {
            const result = origFetch.apply(this, args);
            if (result && typeof result.then === 'function') {
              result.then(finish, finish);
            } else {
              finish();
            }
            return result;
          } catch (err) {
            finish();
            throw err;
          }
        };
      }

      if (typeof window.XMLHttpRequest === 'function') {
        const origOpen = XMLHttpRequest.prototype.open;
        const origSend = XMLHttpRequest.prototype.send;
        XMLHttpRequest.prototype.open = function (...args) {
          this.__webcapTracked = true;
          return origOpen.apply(this, args);
        };
        XMLHttpRequest.prototype.send = function (...args) {
          if (!this.__webcapTracked) {
            return origSend.apply(this, args);
          }
          pending += 1;
          bump();
          let finished = false;
          const finish = () => {
            if (finished) return;
            finished = true;
            pending = Math.max(0, pending - 1);
            bump();
          };
          this.addEventListener('loadend', finish, { once: true });
          this.addEventListener('error', finish, { once: true });
          this.addEventListener('abort', finish, { once: true });
          try {
            return origSend.apply(this, args);
          } catch (err) {
            finish();
            throw err;
          }
        };
      }

      try {
        if (typeof PerformanceObserver === 'function') {
          const perfObserver = new PerformanceObserver(() => {
            bump();
          });
          perfObserver.observe({ type: 'resource', buffered: false });
        }
      } catch (_) {}

      window.__webcapTracker = {
        getPending: () => pending,
        getLastActivity: () => lastActivity
      };
    })();
    """

    private func waitForAutoSettle(webView: WKWebView, quietMs: Int, maxWaitMs: Int) async {
        let script = """
        const start = Date.now();
        let lastDomMutation = start;
        const target = document.documentElement || document.body;
        const observer = target ? new MutationObserver(() => {
          lastDomMutation = Date.now();
        }) : null;
        if (observer && target) {
          observer.observe(target, { childList: true, subtree: true });
        }
        try {
          while (Date.now() - start < maxWaitMs) {
            const now = Date.now();
            const tracker = window.__webcapTracker;
            const pending = tracker ? tracker.getPending() : 0;
            const lastNet = tracker ? tracker.getLastActivity() : start;
            const fontsReady = !document.fonts || document.fonts.status === 'loaded';
            const imgsReady = Array.from(document.images).every(img => img.complete);
            const lastEvent = Math.max(lastDomMutation, lastNet);
            if (pending === 0 && fontsReady && imgsReady && (now - lastEvent) >= quietMs) {
              return true;
            }
            await new Promise(resolve => setTimeout(resolve, 50));
          }
          return false;
        } finally {
          if (observer) {
            observer.disconnect();
          }
        }
        """

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            var resumed = false
            let finish: @MainActor () -> Void = {
                guard !resumed else { return }
                resumed = true
                continuation.resume()
            }

            let guardNs = UInt64(maxWaitMs + 1000) * 1_000_000
            let guardTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: guardNs)
                finish()
            }

            webView.callAsyncJavaScript(
                script,
                arguments: ["quietMs": quietMs, "maxWaitMs": maxWaitMs],
                in: nil,
                in: .page
            ) { _ in
                guardTask.cancel()
                Task { @MainActor in
                    finish()
                }
            }
        }
    }

    private func waitForPageReady(webView: WKWebView, eagerLoadImages: Bool = false) async {
        let script = """
        const raf = () => new Promise(resolve => requestAnimationFrame(resolve));
        if (document.fonts && document.fonts.ready) {
          await document.fonts.ready;
        }
        const imgs = Array.from(document.images);
        if (eagerLoadImages) {
          for (const img of imgs) {
            if (img.loading === 'lazy') {
              img.loading = 'eager';
            }
          }
        }
        await Promise.all(imgs.map(img => {
          if (img.complete) {
            return typeof img.decode === 'function' ? img.decode().catch(() => {}) : Promise.resolve();
          }
          return new Promise(resolve => {
            img.addEventListener('load', () => {
              if (typeof img.decode === 'function') {
                img.decode().catch(() => {}).finally(resolve);
              } else {
                resolve();
              }
            }, { once: true });
            img.addEventListener('error', resolve, { once: true });
          });
        }));
        window.dispatchEvent(new Event('resize'));
        await raf();
        await raf();
        await raf();
        return true;
        """

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            var resumed = false
            let finish: @MainActor () -> Void = {
                guard !resumed else { return }
                resumed = true
                continuation.resume()
            }

            let guardTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                finish()
            }

            webView.callAsyncJavaScript(
                script,
                arguments: ["eagerLoadImages": eagerLoadImages],
                in: nil,
                in: .page
            ) { _ in
                guardTask.cancel()
                Task { @MainActor in
                    finish()
                }
            }
        }

        try? await Task.sleep(nanoseconds: 100_000_000)
    }

    private func loadAndWait(target: NormalizedURL, webView: WKWebView) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            navigationContinuation = continuation

            timeoutTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 30_000_000_000)
                guard !Task.isCancelled else { return }
                self?.resumeNavigation(with: .failure(
                    WebcapError.message("Timed out while loading the webpage.")
                ))
            }

            if target.isFileURL {
                webView.loadFileURL(target.url,
                                    allowingReadAccessTo: target.url.deletingLastPathComponent())
            } else {
                let request = URLRequest(url: target.url,
                                         cachePolicy: .reloadIgnoringLocalCacheData,
                                         timeoutInterval: 30)
                webView.load(request)
            }
        }
    }

    private func resumeNavigation(with result: Result<Void, Error>) {
        timeoutTask?.cancel()
        timeoutTask = nil
        guard let continuation = navigationContinuation else { return }
        navigationContinuation = nil
        continuation.resume(with: result)
    }

    private func teardown() {
        timeoutTask?.cancel()
        timeoutTask = nil
        if let continuation = navigationContinuation {
            navigationContinuation = nil
            continuation.resume(throwing: CancellationError())
        }
        webView?.navigationDelegate = nil
        webView?.stopLoading()
        webView = nil
        offscreenWindow?.contentView = nil
        offscreenWindow?.orderOut(nil)
        offscreenWindow = nil
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard webView === self.webView else { return }
        resumeNavigation(with: .success(()))
    }

    func webView(_ webView: WKWebView,
                 didFail navigation: WKNavigation!,
                 withError error: Error) {
        guard webView === self.webView else { return }
        resumeNavigation(with: .failure(error))
    }

    func webView(_ webView: WKWebView,
                 didFailProvisionalNavigation navigation: WKNavigation!,
                 withError error: Error) {
        guard webView === self.webView else { return }
        resumeNavigation(with: .failure(error))
    }

    private func writePNG(image: NSImage,
                          resolution: CaptureResolution,
                          dpi: Int,
                          to outputURL: URL) throws {
        var proposed = CGRect(origin: .zero,
                              size: CGSize(width: resolution.width, height: resolution.height))
        guard let srcImage = image.cgImage(forProposedRect: &proposed, context: nil, hints: nil) else {
            throw WebcapError.message("Failed to extract CGImage from snapshot.")
        }

        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil,
                  width: resolution.width,
                  height: resolution.height,
                  bitsPerComponent: 8,
                  bytesPerRow: resolution.width * 4,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
              ) else {
            throw WebcapError.message("Failed to allocate \(resolution.label) bitmap context.")
        }

        let bounds = CGRect(x: 0, y: 0, width: resolution.width, height: resolution.height)
        ctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        ctx.fill(bounds)
        ctx.interpolationQuality = .high
        ctx.draw(srcImage, in: bounds)

        guard let finalImage = ctx.makeImage() else {
            throw WebcapError.message("Failed to create final \(resolution.label) CGImage.")
        }

        try saveCGImageAsPNG(finalImage, dpi: dpi, to: outputURL)
    }

    private func saveCGImageAsPNG(_ image: CGImage, dpi: Int, to outputURL: URL) throws {
        guard let destination = CGImageDestinationCreateWithURL(
            outputURL as CFURL,
            "public.png" as CFString,
            1,
            nil
        ) else {
            throw WebcapError.message("Failed to create PNG destination at \(outputURL.path).")
        }

        let props: [CFString: Any] = [
            kCGImagePropertyDPIWidth: dpi,
            kCGImagePropertyDPIHeight: dpi,
        ]
        CGImageDestinationAddImage(destination, image, props as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw WebcapError.message("Failed to write PNG file to disk.")
        }
    }
}
