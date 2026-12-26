import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class AppViewModel: ObservableObject {
    @Published var urlText: String = ""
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

    func chooseFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        var types: [UTType] = [.html, .svg]
        if let xhtml = UTType(filenameExtension: "xhtml") {
            types.append(xhtml)
        }
        panel.allowedContentTypes = types
        panel.prompt = "Choose"
        if panel.runModal() == .OK, let url = panel.url {
            urlText = url.path
            isError = false
            lastSavedURL = nil
            updateIdleStatus()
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

    func submit() {
        guard !isBusy else { return }

        let target: NormalizedURL
        let resolution: CaptureResolution
        do {
            target = try URLNormalizer.normalize(urlText, homeDir: homeDir)
            resolution = try activeResolution()
        } catch {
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
        statusText = fullPage
            ? "Rendering \(resolution.width * selectedScale.rawValue)×auto (\(selectedScale.label))…"
            : "Rendering \(resolution.scaled(by: selectedScale).label) (\(selectedScale.label))…"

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
                        self.statusText = message
                    },
                    outputURL: output.url
                )
                isBusy = false
                isError = false
                urlText = ""
                lastSavedURL = output.url
                statusText = "Saved to Desktop: \(output.filename) (\(actual.label) · \(selectedScale.label))"
            } catch {
                isBusy = false
                showError(error.localizedDescription)
            }
        }
    }

    func handleDroppedString(_ dropped: String) {
        let trimmed = dropped.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        urlText = trimmed
        submit()
    }

    func handleDropProviders(_ providers: [NSItemProvider]) -> Bool {
        if let fileProvider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }) {
            fileProvider.loadDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier) { [weak self] data, _ in
                guard let value = Self.extractDroppedString(from: data, preferFilePath: true) else { return }
                Task { @MainActor [weak self] in
                    self?.handleDroppedString(value)
                }
            }
            return true
        }

        if let urlProvider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.url.identifier) }) {
            urlProvider.loadDataRepresentation(forTypeIdentifier: UTType.url.identifier) { [weak self] data, _ in
                guard let value = Self.extractDroppedString(from: data, preferFilePath: false) else { return }
                Task { @MainActor [weak self] in
                    self?.handleDroppedString(value)
                }
            }
            return true
        }

        if let textProvider = providers.first(where: { $0.canLoadObject(ofClass: NSString.self) }) {
            _ = textProvider.loadObject(ofClass: NSString.self) { [weak self] object, _ in
                guard let str = object as? NSString else { return }
                let value = str as String
                Task { @MainActor [weak self] in
                    self?.handleDroppedString(value)
                }
            }
            return true
        }

        return false
    }

    nonisolated private static func extractDroppedString(from data: Data?,
                                                       preferFilePath: Bool) -> String? {
        guard let data else { return nil }
        if let url = URL(dataRepresentation: data, relativeTo: nil) {
            return (preferFilePath && url.isFileURL) ? url.path : url.absoluteString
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
            // URL entry + Submit
            HStack(spacing: 8) {
                TextField("https://example.com or /path/to/index.html", text: $model.urlText)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { model.submit() }

                Button {
                    model.chooseFile()
                } label: {
                    Image(systemName: "folder")
                }
                .accessibilityLabel("Choose local file")
                .help("Choose local file…")
                .disabled(model.isBusy)

                Button("Save") {
                    model.submit()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(model.isBusy)
            }

            // Resolution Picker (+ inline custom W x H) and full-page option
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Picker("Resolution:", selection: $model.selectedPreset) {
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
                    .pickerStyle(.menu)
                    .frame(maxWidth: 270, alignment: .leading)

                    if model.selectedPreset == .custom {
                        HStack(spacing: 5) {
                            TextField("W", text: $model.customWidthText)
                                .textFieldStyle(.roundedBorder)
                                .multilineTextAlignment(.trailing)
                                .frame(width: 68)
                            Text("×")
                                .foregroundStyle(.secondary)
                            TextField("H", text: $model.customHeightText)
                                .textFieldStyle(.roundedBorder)
                                .multilineTextAlignment(.trailing)
                                .frame(width: 68)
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
                    Spacer(minLength: 0)
                }
                .frame(height: 26)

                HStack(spacing: 12) {
                    Toggle("Ignore height", isOn: $model.ignoreHeight)
                        .toggleStyle(.checkbox)

                    Spacer(minLength: 8)

                    HStack(spacing: 6) {
                        Text("Delay:")
                            .foregroundStyle(.secondary)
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
                        .help("Auto waits for network requests and DOM updates to settle. Choose a fixed delay for animations or slow scripts, or None for immediate capture.")
                    }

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
            }

            // Drop zone banner
            ZStack {
                RoundedRectangle(cornerRadius: 10)
                    .fill(model.isDropTargeted ? Color.accentColor.opacity(0.12) : Color.secondary.opacity(0.06))
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(
                        model.isDropTargeted ? Color.accentColor : Color.secondary.opacity(0.35),
                        style: StrokeStyle(lineWidth: model.isDropTargeted ? 2 : 1, dash: [6, 4])
                    )

                HStack(spacing: 10) {
                    Image(systemName: model.isDropTargeted ? "arrow.down.circle.fill" : "arrow.down.doc")
                        .font(.title3)
                        .foregroundStyle(model.isDropTargeted ? Color.accentColor : .secondary)
                    Text(model.isDropTargeted
                         ? "Release to capture immediately"
                         : "Drop a local HTML file or browser URL anywhere here to capture")
                        .font(.callout)
                        .foregroundStyle(model.isDropTargeted ? Color.accentColor : .secondary)
                }
                .padding(.horizontal, 12)
            }
            .frame(height: 56)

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
        .frame(minWidth: 480, minHeight: 228)
        .onDrop(of: [.fileURL, .url, .plainText], isTargeted: $model.isDropTargeted) { providers in
            model.handleDropProviders(providers)
        }
    }
}
