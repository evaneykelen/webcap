import Foundation

enum WebcapError: LocalizedError {
    case message(String)

    var errorDescription: String? {
        switch self {
        case .message(let text):
            return text
        }
    }
}

struct NormalizedURL: Equatable, Sendable {
    let url: URL
    let isFileURL: Bool
    let displayString: String
}

enum URLNormalizer {
    static func normalize(_ rawInput: String, homeDir: String) throws -> NormalizedURL {
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw WebcapError.message("Please enter a URL or local file path.")
        }

        let lower = trimmed.lowercased()

        // Case 1: file:// URL (also handles file://localhost/...)
        if lower.hasPrefix("file://") {
            let afterScheme = String(trimmed.dropFirst(7))
            let afterLower = afterScheme.lowercased()
            let pathPart: String
            if afterLower.hasPrefix("localhost/") {
                pathPart = String(afterScheme.dropFirst(9))
            } else {
                pathPart = afterScheme
            }

            guard pathPart.hasPrefix("/") else {
                throw WebcapError.message("file:// URL must specify an absolute path.")
            }
            guard let url = URL(string: trimmed), url.isFileURL else {
                throw WebcapError.message("Invalid file:// URL: \(trimmed)")
            }
            return NormalizedURL(url: url, isFileURL: true, displayString: url.path)
        }

        // Case 2: http:// or https:// URL
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") {
            guard let url = URL(string: trimmed) else {
                throw WebcapError.message("Invalid URL: \(trimmed)")
            }
            return NormalizedURL(url: url, isFileURL: false, displayString: trimmed)
        }

        // Case 3: Absolute local filesystem path
        if trimmed.hasPrefix("/") {
            let url = URL(fileURLWithPath: trimmed)
            return NormalizedURL(url: url, isFileURL: true, displayString: trimmed)
        }

        // Case 4: Tilde-expanded local filesystem path
        if trimmed == "~" || trimmed.hasPrefix("~/") {
            guard !homeDir.isEmpty else {
                throw WebcapError.message("Unable to determine home directory for ~ expansion.")
            }
            var cleanHome = homeDir
            while cleanHome.count > 1 && cleanHome.hasSuffix("/") {
                cleanHome.removeLast()
            }
            let suffix = trimmed.count > 1 ? String(trimmed.dropFirst(1)) : ""
            let expanded = cleanHome + suffix
            let url = URL(fileURLWithPath: expanded)
            return NormalizedURL(url: url, isFileURL: true, displayString: expanded)
        }

        // Case 5: Bare loopback host -> http://
        if looksLikeLoopback(lower) {
            let candidate = "http://" + trimmed
            guard let url = URL(string: candidate) else {
                throw WebcapError.message("Invalid URL: \(candidate)")
            }
            return NormalizedURL(url: url, isFileURL: false, displayString: candidate)
        }

        // Case 6: Default remote host -> https://
        let candidate = "https://" + trimmed
        guard let url = URL(string: candidate) else {
            throw WebcapError.message("Invalid URL: \(candidate)")
        }
        return NormalizedURL(url: url, isFileURL: false, displayString: candidate)
    }

    private static func looksLikeLoopback(_ lower: String) -> Bool {
        if hasHostPrefix(lower, host: "localhost") { return true }
        if hasHostPrefix(lower, host: "127.0.0.1") { return true }
        if lower.hasPrefix("[::1]") { return true }
        return false
    }

    private static func hasHostPrefix(_ value: String, host: String) -> Bool {
        guard value.hasPrefix(host) else { return false }
        let idx = value.index(value.startIndex, offsetBy: host.count)
        if idx == value.endIndex { return true }
        let next = value[idx]
        return next == ":" || next == "/" || next == "?" || next == "#"
    }
}
