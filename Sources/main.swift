import AppKit
import SwiftUI

private struct CLIOptions {
    var captureURL: String?
    var outputPath: String?
    var width: Int = CaptureResolution.defaultResolution.width
    var height: Int = CaptureResolution.defaultResolution.height
    var scale: CaptureScale = .x1
    var ignoreHeight: Bool = false
    var wait: CaptureWait = .auto
}

private func printUsage() {
    print("""
    Usage:
      Webcap                                                                                                             Launch GUI
      Webcap --capture <url> [--width <px>] [--height <px>] [--scale <1|2|3>] [--delay <auto|none|seconds>] [--full-page] [--out <path>]
    """)
}

private func parseArgs(_ args: [String]) -> CLIOptions {
    var opts = CLIOptions()
    var i = 1
    while i < args.count {
        switch args[i] {
        case "--capture":
            guard i + 1 < args.count else {
                fputs("Error: --capture requires a URL or file path.\n", stderr)
                exit(1)
            }
            i += 1
            opts.captureURL = args[i]
        case "--out":
            guard i + 1 < args.count else {
                fputs("Error: --out requires an output file path.\n", stderr)
                exit(1)
            }
            i += 1
            opts.outputPath = args[i]
        case "--width":
            guard i + 1 < args.count, let w = Int(args[i + 1]) else {
                fputs("Error: --width requires an integer pixel value.\n", stderr)
                exit(1)
            }
            i += 1
            opts.width = w
        case "--height":
            guard i + 1 < args.count, let h = Int(args[i + 1]) else {
                fputs("Error: --height requires an integer pixel value.\n", stderr)
                exit(1)
            }
            i += 1
            opts.height = h
        case "--scale":
            guard i + 1 < args.count,
                  let raw = Int(args[i + 1]),
                  let parsedScale = CaptureScale(rawValue: raw) else {
                fputs("Error: --scale must be 1, 2, or 3.\n", stderr)
                exit(1)
            }
            i += 1
            opts.scale = parsedScale
        case "--delay":
            guard i + 1 < args.count,
                  let parsedWait = CaptureWait.parseCLI(args[i + 1]) else {
                fputs("Error: --delay must be auto, none, or seconds between 0 and 60.\n", stderr)
                exit(1)
            }
            i += 1
            opts.wait = parsedWait
        case "--full-page", "--ignore-height":
            opts.ignoreHeight = true
        case "-h", "--help":
            printUsage()
            exit(0)
        default:
            fputs("Unknown argument: \(args[i])\n", stderr)
            printUsage()
            exit(1)
        }
        i += 1
    }
    return opts
}

private func buildMenuBar() -> NSMenu {
    let mainMenu = NSMenu()

    let appItem = NSMenuItem()
    let appMenu = NSMenu()
    appMenu.addItem(withTitle: "Quit Webcap",
                    action: #selector(NSApplication.terminate(_:)),
                    keyEquivalent: "q")
    appItem.submenu = appMenu
    mainMenu.addItem(appItem)

    let editItem = NSMenuItem()
    let editMenu = NSMenu(title: "Edit")
    editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
    editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
    editMenu.addItem(.separator())
    editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
    editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
    editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
    editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
    editItem.submenu = editMenu
    mainMenu.addItem(editItem)

    return mainMenu
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let viewModel = AppViewModel()
    var window: NSWindow?

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.servicesProvider = self
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.servicesProvider = self
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            bringWindowToFront()
        }
        return true
    }

    func bringWindowToFront() {
        if window == nil {
            showMainWindow()
        }
        window?.deminiaturize(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard !urls.isEmpty else { return }
        bringWindowToFront()
        viewModel.handleDroppedURLs(urls)
    }

    @objc func handleDropService(_ pboard: NSPasteboard,
                                 userData: String?,
                                 error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        let items: [String]
        if let urls = pboard.readObjects(forClasses: [NSURL.self], options: nil) as? [URL],
           !urls.isEmpty {
            items = urls.map { $0.isFileURL ? $0.standardizedFileURL.path : $0.absoluteString }
        } else if let urlStr = pboard.string(forType: .URL)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
                  !urlStr.isEmpty {
            items = [urlStr]
        } else if let text = pboard.string(forType: .string)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
                  !text.isEmpty {
            items = [text]
        } else {
            error.pointee = "No URL or file found to capture." as NSString
            return
        }

        bringWindowToFront()
        viewModel.enqueueDroppedStrings(items)
    }

    func showMainWindow() {
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 740, height: 196),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.title = "Webcap"
        win.minSize = NSSize(width: 720, height: 184)
        let hosting = NSHostingView(rootView: ContentView(model: viewModel))
        hosting.sizingOptions = []
        win.contentView = hosting
        win.center()
        win.makeKeyAndOrderFront(nil)
        self.window = win
    }
}

private let options = parseArgs(CommandLine.arguments)
let app = NSApplication.shared

var retainedDelegate: AppDelegate?

if let captureURL = options.captureURL {
    app.setActivationPolicy(.accessory)
    Task { @MainActor in
        let renderer = WebRenderer()
        do {
            let homeDir = OutputPath.resolveHomeDir()
            let target = try URLNormalizer.normalize(captureURL, homeDir: homeDir)
            let resolution = try CaptureResolution.validated(width: options.width,
                                                             height: options.height)
            let outputURL: URL
            if let explicitOut = options.outputPath {
                outputURL = URL(fileURLWithPath: explicitOut)
            } else {
                outputURL = OutputPath.buildDesktopURL(homeDir: homeDir).url
            }
            try await renderer.capture(target: target,
                                       resolution: resolution,
                                       scale: options.scale,
                                       ignoreHeight: options.ignoreHeight,
                                       wait: options.wait,
                                       outputURL: outputURL)
            print(outputURL.path)
            fflush(stdout)
            exit(0)
        } catch {
            fputs("Error: \(error.localizedDescription)\n", stderr)
            fflush(stderr)
            exit(1)
        }
    }
    app.run()
} else {
    MainActor.assumeIsolated {
        let delegate = AppDelegate()
        retainedDelegate = delegate
        app.delegate = delegate
        app.servicesProvider = delegate
        app.setActivationPolicy(.regular)
        app.mainMenu = buildMenuBar()
        delegate.showMainWindow()
        app.activate(ignoringOtherApps: true)
    }
    app.run()
}
