import Foundation

enum CaptureScale: Int, CaseIterable, Identifiable, Sendable {
    case x1 = 1
    case x2 = 2
    case x3 = 3

    var id: Int { rawValue }
    var label: String { "\(rawValue)×" }
    var dpi: Int { 72 * rawValue }
}

enum CaptureWait: Equatable, Sendable {
    case auto
    case none
    case fixed(TimeInterval)

    static let maxSeconds: TimeInterval = 60

    static func parseCLI(_ raw: String) -> CaptureWait? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return nil }
        if trimmed == "auto" { return .auto }
        if trimmed == "none" { return CaptureWait.none }

        let numericPart = trimmed.hasSuffix("s") ? String(trimmed.dropLast()) : trimmed
        guard !numericPart.isEmpty,
              let seconds = Double(numericPart),
              seconds.isFinite,
              seconds >= 0,
              seconds <= maxSeconds else {
            return nil
        }
        return seconds == 0 ? CaptureWait.none : .fixed(seconds)
    }
}

enum CaptureDelay: String, CaseIterable, Identifiable, Sendable {
    case auto
    case none
    case s1 = "1"
    case s2 = "2"
    case s3 = "3"
    case s5 = "5"
    case s10 = "10"

    static let manualPresets: [CaptureDelay] = [.none, .s1, .s2, .s3, .s5, .s10]

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .auto: return "Auto delay"
        case .none: return "No delay"
        case .s1:   return "1s delay"
        case .s2:   return "2s delay"
        case .s3:   return "3s delay"
        case .s5:   return "5s delay"
        case .s10:  return "10s delay"
        }
    }

    var wait: CaptureWait {
        switch self {
        case .auto: return .auto
        case .none: return .none
        case .s1:   return .fixed(1)
        case .s2:   return .fixed(2)
        case .s3:   return .fixed(3)
        case .s5:   return .fixed(5)
        case .s10:  return .fixed(10)
        }
    }

    var fixedSeconds: Int? {
        switch self {
        case .auto, .none: return nil
        case .s1:  return 1
        case .s2:  return 2
        case .s3:  return 3
        case .s5:  return 5
        case .s10: return 10
        }
    }
}

struct CaptureResolution: Equatable, Hashable, Sendable {
    let width: Int
    let height: Int

    static let defaultResolution = CaptureResolution(width: 2056, height: 1329)
    static let minDimension = 16
    static let maxDimension = 8192
    static let maxFullPageHeight = 16_384

    var label: String {
        "\(width)×\(height)"
    }

    func scaled(by scale: CaptureScale) -> CaptureResolution {
        CaptureResolution(width: width * scale.rawValue, height: height * scale.rawValue)
    }

    static func validated(width: Int, height: Int) throws -> CaptureResolution {
        guard (minDimension...maxDimension).contains(width),
              (minDimension...maxDimension).contains(height) else {
            throw WebcapError.message(
                "Resolution must be between \(minDimension) and \(maxDimension) px on each side."
            )
        }
        return CaptureResolution(width: width, height: height)
    }

    static func clampedFullPageHeight(_ measured: Int) -> Int {
        max(minDimension, min(maxFullPageHeight, measured))
    }
}

enum ResolutionPreset: String, CaseIterable, Identifiable {
    case default2056
    case macbook1440
    case fhd1080
    case uhd4k
    case mobile

    case tailwindSm
    case tailwindMd
    case tailwindLg
    case tailwindXl
    case tailwind2xl

    case custom

    static let standardPresets: [ResolutionPreset] = [
        .default2056, .macbook1440, .fhd1080, .uhd4k, .mobile
    ]

    static let tailwindPresets: [ResolutionPreset] = [
        .tailwindSm, .tailwindMd, .tailwindLg, .tailwindXl, .tailwind2xl
    ]

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .default2056: return "Default (2056×1329)"
        case .macbook1440: return "MacBook (1440×900)"
        case .fhd1080:     return "Full HD (1920×1080)"
        case .uhd4k:       return "4K UHD (3840×2160)"
        case .mobile:      return "Mobile (390×844)"
        case .tailwindSm:  return "Tailwind sm (640×960)"
        case .tailwindMd:  return "Tailwind md (768×1024)"
        case .tailwindLg:  return "Tailwind lg (1024×768)"
        case .tailwindXl:  return "Tailwind xl (1280×800)"
        case .tailwind2xl: return "Tailwind 2xl (1536×960)"
        case .custom:      return "Custom…"
        }
    }

    var resolution: CaptureResolution? {
        switch self {
        case .default2056: return CaptureResolution(width: 2056, height: 1329)
        case .macbook1440: return CaptureResolution(width: 1440, height: 900)
        case .fhd1080:     return CaptureResolution(width: 1920, height: 1080)
        case .uhd4k:       return CaptureResolution(width: 3840, height: 2160)
        case .mobile:      return CaptureResolution(width: 390, height: 844)
        case .tailwindSm:  return CaptureResolution(width: 640, height: 960)
        case .tailwindMd:  return CaptureResolution(width: 768, height: 1024)
        case .tailwindLg:  return CaptureResolution(width: 1024, height: 768)
        case .tailwindXl:  return CaptureResolution(width: 1280, height: 800)
        case .tailwind2xl: return CaptureResolution(width: 1536, height: 960)
        case .custom:      return nil
        }
    }
}

struct AppSettings: Equatable, Sendable {
    var preset: ResolutionPreset = .default2056
    var customWidth: String = "2056"
    var customHeight: String = "1329"
    var ignoreHeight: Bool = false
    var scale: CaptureScale = .x1
    var delay: CaptureDelay = .auto

    private enum Keys {
        static let preset = "webcap.preset"
        static let customWidth = "webcap.customWidth"
        static let customHeight = "webcap.customHeight"
        static let ignoreHeight = "webcap.ignoreHeight"
        static let scale = "webcap.scale"
        static let delay = "webcap.delay"
    }

    static func load(from defaults: UserDefaults = .standard) -> AppSettings {
        var settings = AppSettings()
        if let rawPreset = defaults.string(forKey: Keys.preset),
           let parsed = ResolutionPreset(rawValue: rawPreset) {
            settings.preset = parsed
        }
        if let width = defaults.string(forKey: Keys.customWidth) {
            settings.customWidth = width
        }
        if let height = defaults.string(forKey: Keys.customHeight) {
            settings.customHeight = height
        }
        if defaults.object(forKey: Keys.ignoreHeight) != nil {
            settings.ignoreHeight = defaults.bool(forKey: Keys.ignoreHeight)
        }
        if defaults.object(forKey: Keys.scale) != nil,
           let parsedScale = CaptureScale(rawValue: defaults.integer(forKey: Keys.scale)) {
            settings.scale = parsedScale
        }
        if let rawDelay = defaults.string(forKey: Keys.delay),
           let parsedDelay = CaptureDelay(rawValue: rawDelay) {
            settings.delay = parsedDelay
        }
        return settings
    }

    func save(to defaults: UserDefaults = .standard) {
        defaults.set(preset.rawValue, forKey: Keys.preset)
        defaults.set(customWidth, forKey: Keys.customWidth)
        defaults.set(customHeight, forKey: Keys.customHeight)
        defaults.set(ignoreHeight, forKey: Keys.ignoreHeight)
        defaults.set(scale.rawValue, forKey: Keys.scale)
        defaults.set(delay.rawValue, forKey: Keys.delay)
    }
}

enum OutputPath {
    static func resolveHomeDir() -> String {
        if let envHome = ProcessInfo.processInfo.environment["HOME"], !envHome.isEmpty {
            return envHome
        }
        return FileManager.default.homeDirectoryForCurrentUser.path
    }

    static func formatFilename(date: Date,
                               timeZone: TimeZone = .current,
                               collisionIndex: Int = 0) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let year = c.year ?? 1970
        let month = c.month ?? 1
        let day = c.day ?? 1
        let hour = c.hour ?? 0
        let minute = c.minute ?? 0
        let second = c.second ?? 0

        let stamp = String(format: "webcap-%04d-%02d-%02d-%02d%02d%02d",
                           year, month, day, hour, minute, second)
        if collisionIndex <= 0 {
            return "\(stamp).png"
        }
        return "\(stamp)-\(collisionIndex).png"
    }

    static func buildDesktopURL(homeDir: String,
                                date: Date = Date(),
                                timeZone: TimeZone = .current) -> (url: URL, filename: String) {
        var cleanHome = homeDir
        while cleanHome.count > 1 && cleanHome.hasSuffix("/") {
            cleanHome.removeLast()
        }
        let desktopDir = URL(fileURLWithPath: cleanHome, isDirectory: true)
            .appendingPathComponent("Desktop", isDirectory: true)
        let fm = FileManager.default

        for index in 0..<1000 {
            let filename = formatFilename(date: date, timeZone: timeZone, collisionIndex: index)
            let candidate = desktopDir.appendingPathComponent(filename, isDirectory: false)
            if !fm.fileExists(atPath: candidate.path) {
                return (candidate, filename)
            }
        }

        let fallback = formatFilename(date: date, timeZone: timeZone, collisionIndex: 999)
        return (desktopDir.appendingPathComponent(fallback, isDirectory: false), fallback)
    }
}
