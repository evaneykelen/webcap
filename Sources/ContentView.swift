import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class AppViewModel: ObservableObject {
    @Published var selectedPreset: ResolutionPreset = .default2056 {
        didSet {
            if let res = selectedPreset.resolution {
                customWidthText = String(res.width)
                customHeightText = String(res.height)
            }
            persistSettings()
            updateIdleStatus()
        }
    }
    @Published var ignoreHeight: Bool = false {
        didSet {
            persistSettings()
            updateIdleStatus()
        }
    }
    @Published var scale: CaptureScale = .x1 {
        didSet {
            persistSettings()
            updateIdleStatus()
        }
    }
    @Published var delay: CaptureDelay = .auto {
        didSet {
            persistSettings()
            updateIdleStatus()
        }
    }
    @Published var customWidthText: String = "2056" {
        didSet {
            persistSettings()
            if selectedPreset == .custom {
                updateIdleStatus()
            }
        }
    }
    @Published var customHeightText: String = "1329" {
        didSet {
            persistSettings()
            if selectedPreset == .custom {
                updateIdleStatus()
            }
        }
    }
    @Published var isBusy: Bool = false
    @Published var statusText: String = "Ready — 2056×1329 PNG (1×) → ~/Desktop"
    @Published var isError: Bool = false
    @Published var lastSavedURL: URL?
    @Published var isDropTargeted: Bool = false

    private let renderer = WebRenderer()
    private let homeDir = OutputPath.resolveHomeDir()
    private let defaults: UserDefaults
    private var isInitializing = true
    private var pendingDrops: [String] = []
    private var batchSavedCount: Int = 0

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let saved = AppSettings.load(from: defaults)
        self.selectedPreset = saved.preset
        self.customWidthText = saved.customWidth
        self.customHeightText = saved.customHeight
        self.ignoreHeight = saved.ignoreHeight
        self.scale = saved.scale
        self.delay = saved.delay
        self.isInitializing = false
        updateIdleStatus()
    }

    private func persistSettings() {
        guard !isInitializing else { return }
        AppSettings(
            preset: selectedPreset,
            customWidth: customWidthText,
            customHeight: customHeightText,
            ignoreHeight: ignoreHeight,
            scale: scale,
            delay: delay
        ).save(to: defaults)
    }

    private func updateIdleStatus() {
        guard !isInitializing, !isBusy && !isError && lastSavedURL == nil else { return }
        let suffix = delay.fixedSeconds.map { " (\(scale.label), \($0)s delay)" } ?? " (\(scale.label))"
        if let res = selectedPreset.resolution {
            let scaled = res.scaled(by: scale)
            if ignoreHeight {
                statusText = "Ready — \(scaled.width)×auto PNG\(suffix) → ~/Desktop"
            } else {
                statusText = "Ready — \(scaled.label) PNG\(suffix) → ~/Desktop"
            }
        } else if let w = Int(customWidthText.trimmingCharacters(in: .whitespaces)) {
            if ignoreHeight {
                statusText = "Ready — \(w * scale.rawValue)×auto PNG\(suffix) → ~/Desktop"
            } else if let h = Int(customHeightText.trimmingCharacters(in: .whitespaces)) {
                statusText = "Ready — \(w * scale.rawValue)×\(h * scale.rawValue) PNG\(suffix) → ~/Desktop"
            }
        }
    }

    func activeResolution() throws -> CaptureResolution {
        if let presetRes = selectedPreset.resolution {
            return presetRes
        }
        guard let width = Int(customWidthText.trimmingCharacters(in: .whitespaces)) else {
            throw WebcapError.message("Enter a whole number for custom width.")
        }
        if ignoreHeight {
            let parsedH = Int(customHeightText.trimmingCharacters(in: .whitespaces))
            let probeH = (parsedH.map { (CaptureResolution.minDimension...CaptureResolution.maxDimension).contains($0) } == true)
                ? parsedH!
                : CaptureResolution.defaultResolution.height
            return try CaptureResolution.validated(width: width, height: probeH)
        }
        guard let height = Int(customHeightText.trimmingCharacters(in: .whitespaces)) else {
            throw WebcapError.message("Enter whole numbers for custom width and height.")
        }
        return try CaptureResolution.validated(width: width, height: height)
    }

    func swapCustomDimensions() {
        let oldW = customWidthText
        customWidthText = customHeightText
        customHeightText = oldW
    }

    func enqueueDroppedStrings(_ items: [String]) {
        let cleaned = items
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !cleaned.isEmpty else { return }
        pendingDrops.append(contentsOf: cleaned)
        if !isBusy {
            batchSavedCount = 0
            processNextDrop()
        }
    }

    func handleDroppedString(_ dropped: String) {
        enqueueDroppedStrings([dropped])
    }

    func handleDroppedURLs(_ urls: [URL]) {
        let items = urls.map { $0.isFileURL ? $0.standardizedFileURL.path : $0.absoluteString }
        enqueueDroppedStrings(items)
    }

    private func queuedSuffix() -> String {
        pendingDrops.isEmpty ? "" : " (+\(pendingDrops.count) queued)"
    }

    private func processNextDrop() {
        guard !isBusy, !pendingDrops.isEmpty else { return }

        let rawInput = pendingDrops.removeFirst()
        let target: NormalizedURL
        let resolution: CaptureResolution
        do {
            target = try URLNormalizer.normalize(rawInput, homeDir: homeDir)
            resolution = try activeResolution()
        } catch {
            pendingDrops.removeAll()
            batchSavedCount = 0
            showError(error.localizedDescription)
            return
        }

        let fullPage = ignoreHeight
        let selectedScale = scale
        let selectedDelay = delay
        let output = OutputPath.buildDesktopURL(homeDir: homeDir)
        isBusy = true
        isError = false
        lastSavedURL = nil
        statusText = (fullPage
            ? "Rendering \(resolution.width * selectedScale.rawValue)×auto (\(selectedScale.label))…"
            : "Rendering \(resolution.scaled(by: selectedScale).label) (\(selectedScale.label))…")
            + queuedSuffix()

        Task {
            do {
                let actual = try await renderer.capture(
                    target: target,
                    resolution: resolution,
                    scale: selectedScale,
                    ignoreHeight: fullPage,
                    wait: selectedDelay.wait,
                    onStatus: { message in
                        guard self.isBusy else { return }
                        self.statusText = message + self.queuedSuffix()
                    },
                    outputURL: output.url
                )
                batchSavedCount += 1
                isBusy = false
                isError = false
                lastSavedURL = output.url
                if !pendingDrops.isEmpty {
                    processNextDrop()
                } else {
                    if batchSavedCount > 1 {
                        statusText = "Saved \(batchSavedCount) captures to Desktop — latest: \(output.filename) (\(actual.label) · \(selectedScale.label))"
                    } else {
                        statusText = "Saved to Desktop: \(output.filename) (\(actual.label) · \(selectedScale.label))"
                    }
                    batchSavedCount = 0
                }
            } catch {
                isBusy = false
                pendingDrops.removeAll()
                batchSavedCount = 0
                showError(error.localizedDescription)
            }
        }
    }

    func handleDropProviders(_ providers: [NSItemProvider]) -> Bool {
        guard !providers.isEmpty else { return false }

        let group = DispatchGroup()
        let lock = NSLock()
        var results = Array<String?>(repeating: nil, count: providers.count)
        var acceptedAny = false

        for (index, provider) in providers.enumerated() {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                acceptedAny = true
                group.enter()
                provider.loadDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier) { data, _ in
                    if let value = Self.extractDroppedString(from: data, preferFilePath: true) {
                        lock.lock()
                        results[index] = value
                        lock.unlock()
                    }
                    group.leave()
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                acceptedAny = true
                group.enter()
                provider.loadDataRepresentation(forTypeIdentifier: UTType.url.identifier) { data, _ in
                    if let value = Self.extractDroppedString(from: data, preferFilePath: false) {
                        lock.lock()
                        results[index] = value
                        lock.unlock()
                    }
                    group.leave()
                }
            } else if provider.canLoadObject(ofClass: NSString.self) {
                acceptedAny = true
                group.enter()
                _ = provider.loadObject(ofClass: NSString.self) { object, _ in
                    if let str = object as? NSString {
                        lock.lock()
                        results[index] = str as String
                        lock.unlock()
                    }
                    group.leave()
                }
            }
        }

        guard acceptedAny else { return false }

        group.notify(queue: .main) { [weak self] in
            let items = results.compactMap { $0 }
            Task { @MainActor [weak self] in
                self?.enqueueDroppedStrings(items)
            }
        }
        return true
    }

    nonisolated private static func extractDroppedString(from data: Data?,
                                                       preferFilePath: Bool) -> String? {
        guard let data else { return nil }
        if let url = URL(dataRepresentation: data, relativeTo: nil) {
            return (preferFilePath && url.isFileURL) ? url.standardizedFileURL.path : url.absoluteString
        }
        return String(data: data, encoding: .utf8)
    }

    private func showError(_ message: String) {
        isError = true
        lastSavedURL = nil
        statusText = "Error: \(message)"
    }
}

struct ContentView: View {
    @ObservedObject var model: AppViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Resolution, full-page, delay, and DPI controls in a single row
            HStack(spacing: 12) {
                Picker("Resolution", selection: $model.selectedPreset) {
                    ForEach(ResolutionPreset.standardPresets) { preset in
                        Text(preset.displayName).tag(preset)
                    }
                    Divider()
                    ForEach(ResolutionPreset.tailwindPresets) { preset in
                        Text(preset.displayName).tag(preset)
                    }
                    Divider()
                    Text(ResolutionPreset.custom.displayName).tag(ResolutionPreset.custom)
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .fixedSize()
                .help("Capture viewport resolution")

                if model.selectedPreset == .custom {
                    HStack(spacing: 5) {
                        TextField("W", text: $model.customWidthText)
                            .textFieldStyle(.roundedBorder)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 58)
                        Text("×")
                            .foregroundStyle(.secondary)
                        TextField("H", text: $model.customHeightText)
                            .textFieldStyle(.roundedBorder)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 58)
                            .disabled(model.ignoreHeight)
                            .opacity(model.ignoreHeight ? 0.45 : 1.0)
                        Button {
                            model.swapCustomDimensions()
                        } label: {
                            Image(systemName: "arrow.left.arrow.right")
                        }
                        .buttonStyle(.borderless)
                        .help("Swap width and height")
                        .disabled(model.ignoreHeight)
                        .opacity(model.ignoreHeight ? 0.45 : 1.0)
                        Text("px")
                            .foregroundStyle(.secondary)
                    }
                }

                Toggle("Ignore height", isOn: $model.ignoreHeight)
                    .toggleStyle(.checkbox)
                    .fixedSize()

                Spacer(minLength: 8)

                Picker("Delay", selection: $model.delay) {
                    Text(CaptureDelay.auto.displayName).tag(CaptureDelay.auto)
                    Divider()
                    ForEach(CaptureDelay.manualPresets) { option in
                        Text(option.displayName).tag(option)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .fixedSize()
                .help("Auto waits for network requests and DOM updates to settle. Choose a fixed delay for animations or slow scripts, or No delay for immediate capture.")

                HStack(spacing: 6) {
                    Text("DPI:")
                        .foregroundStyle(.secondary)
                    Picker("DPI", selection: $model.scale) {
                        ForEach(CaptureScale.allCases) { s in
                            Text(s.label).tag(s)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 114)
                }
            }
            .frame(height: 26)

            // Drop zone banner
            ZStack {
                RoundedRectangle(cornerRadius: 10)
                    .fill(model.isDropTargeted ? Color.accentColor.opacity(0.12) : Color.secondary.opacity(0.06))
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(
                        model.isDropTargeted ? Color.accentColor : Color.secondary.opacity(0.35),
                        style: StrokeStyle(lineWidth: model.isDropTargeted ? 2 : 1, dash: [6, 4])
                    )

                if model.isDropTargeted {
                    HStack(spacing: 10) {
                        Image(systemName: "arrow.down.circle.fill")
                            .font(.title3)
                            .foregroundStyle(Color.accentColor)
                        Text(model.isBusy ? "Release to queue capture" : "Release to capture")
                            .font(.callout)
                            .foregroundStyle(Color.accentColor)
                    }
                    .padding(.horizontal, 12)
                } else {
                    VStack(spacing: 4) {
                        HStack(spacing: 8) {
                            Image(systemName: "arrow.down.doc")
                                .font(.title3)
                                .foregroundStyle(.secondary)
                            Text("Drop an HTML file or browser URL here")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                        Text("or drop onto the Webcap icon in the Dock or Finder")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 12)
                }
            }
            .frame(minHeight: 72, maxHeight: .infinity)

            // Status footer
            HStack(spacing: 8) {
                if model.isBusy {
                    ProgressView()
                        .controlSize(.small)
                }

                Text(model.statusText)
                    .font(.caption)
                    .foregroundStyle(model.isError ? Color.red : .secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)

                Spacer(minLength: 8)

                if let savedURL = model.lastSavedURL, !model.isBusy {
                    Button("Reveal in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([savedURL])
                    }
                    .controlSize(.small)
                }
            }
            .frame(height: 24)
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .frame(minWidth: 720, minHeight: 184)
        .onDrop(of: [.fileURL, .url, .plainText], isTargeted: $model.isDropTargeted) { providers in
            model.handleDropProviders(providers)
        }
    }
}
