import Foundation

private func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() {
        fputs("FAIL: \(message)\n", stderr)
        exit(1)
    }
}

private func testURLNormalization() throws {
    let home = "/Users/test"

    let https = try URLNormalizer.normalize("https://example.com", homeDir: home)
    check(!https.isFileURL, "https should not be file URL")
    check(https.url.absoluteString == "https://example.com", "https preserved")

    let http = try URLNormalizer.normalize("http://example.com/a?b=1", homeDir: home)
    check(!http.isFileURL, "http should not be file URL")
    check(http.url.absoluteString == "http://example.com/a?b=1", "http preserved")

    let bare = try URLNormalizer.normalize("example.com/path", homeDir: home)
    check(!bare.isFileURL && bare.url.absoluteString == "https://example.com/path",
          "bare domain gets https://")

    let localHost = try URLNormalizer.normalize("localhost:3000", homeDir: home)
    check(!localHost.isFileURL && localHost.url.absoluteString == "http://localhost:3000",
          "localhost gets http://")

    let loopback = try URLNormalizer.normalize("127.0.0.1:8080/hi", homeDir: home)
    check(!loopback.isFileURL && loopback.url.absoluteString == "http://127.0.0.1:8080/hi",
          "127.0.0.1 gets http://")

    let ipv6 = try URLNormalizer.normalize("[::1]:8000", homeDir: home)
    check(!ipv6.isFileURL && ipv6.url.absoluteString == "http://[::1]:8000",
          "[::1] gets http://")

    let spacedPath = try URLNormalizer.normalize("/tmp/my file #1.html", homeDir: home)
    check(spacedPath.isFileURL && spacedPath.url.path == "/tmp/my file #1.html",
          "absolute path with space and # preserved")

    let tilde = try URLNormalizer.normalize("~/index.html", homeDir: home)
    check(tilde.isFileURL && tilde.url.path == "/Users/test/index.html",
          "tilde path expanded")

    let fileURL = try URLNormalizer.normalize("file:///tmp/a%20b.html", homeDir: home)
    check(fileURL.isFileURL && fileURL.url.path == "/tmp/a b.html",
          "file:// decoded")

    let trimmed = try URLNormalizer.normalize("  https://example.com/trimmed \t\n", homeDir: home)
    check(trimmed.url.absoluteString == "https://example.com/trimmed", "whitespace trimmed")

    for bad in ["", "   \t\r\n  ", "file://relative.html"] {
        do {
            _ = try URLNormalizer.normalize(bad, homeDir: home)
            check(false, "expected error for '\(bad)'")
        } catch {
            // Expected
        }
    }
}

private func testResolutions() throws {
    check(ResolutionPreset.default2056.resolution == CaptureResolution(width: 2056, height: 1329),
          "default preset must be 2056x1329")
    check(ResolutionPreset.tailwindSm.resolution == CaptureResolution(width: 640, height: 960),
          "tailwind sm preset width must be 640")
    check(ResolutionPreset.tailwindMd.resolution == CaptureResolution(width: 768, height: 1024),
          "tailwind md preset width must be 768")
    check(ResolutionPreset.tailwindLg.resolution == CaptureResolution(width: 1024, height: 768),
          "tailwind lg preset width must be 1024")
    check(ResolutionPreset.tailwindXl.resolution == CaptureResolution(width: 1280, height: 800),
          "tailwind xl preset width must be 1280")
    check(ResolutionPreset.tailwind2xl.resolution == CaptureResolution(width: 1536, height: 960),
          "tailwind 2xl preset width must be 1536")
    check(ResolutionPreset.custom.resolution == nil, "custom preset has nil fixed resolution")

    check(CaptureResolution.clampedFullPageHeight(5) == 16, "full page height clamps below min")
    check(CaptureResolution.clampedFullPageHeight(2400) == 2400, "full page height preserves normal height")
    check(CaptureResolution.clampedFullPageHeight(50_000) == 16_384, "full page height clamps above max")

    check(CaptureScale.x1.label == "1×" && CaptureScale.x1.dpi == 72, "1x scale and DPI")
    check(CaptureScale.x2.label == "2×" && CaptureScale.x2.dpi == 144, "2x scale and DPI")
    check(CaptureScale.x3.label == "3×" && CaptureScale.x3.dpi == 216, "3x scale and DPI")

    let xl = CaptureResolution(width: 1280, height: 800)
    check(xl.scaled(by: .x2) == CaptureResolution(width: 2560, height: 1600), "2x scaled resolution")
    check(xl.scaled(by: .x3) == CaptureResolution(width: 3840, height: 2400), "3x scaled resolution")

    let ok = try CaptureResolution.validated(width: 1280, height: 720)
    check(ok.label == "1280×720", "label format")

    for (w, h) in [(0, 100), (-1, 100), (15, 100), (100, 9000)] {
        do {
            _ = try CaptureResolution.validated(width: w, height: h)
            check(false, "expected validation error for \(w)x\(h)")
        } catch {
            // Expected
        }
    }
}

private func testOutputNaming() throws {
    let utc = TimeZone(secondsFromGMT: 0)!
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = utc
    let date = calendar.date(from: DateComponents(
        year: 2026, month: 1, day: 5, hour: 9, minute: 4, second: 7
    ))!

    check(OutputPath.formatFilename(date: date, timeZone: utc) == "webcap-2026-01-05-090407.png",
          "base datetime filename")
    check(OutputPath.formatFilename(date: date, timeZone: utc, collisionIndex: 1) == "webcap-2026-01-05-090407-1.png",
          "collision filename")

    let fm = FileManager.default
    let tmpHome = fm.temporaryDirectory.appendingPathComponent("webcap_test_\(UUID().uuidString)")
    let desktop = tmpHome.appendingPathComponent("Desktop")
    try fm.createDirectory(at: desktop, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: tmpHome) }

    let first = OutputPath.buildDesktopURL(homeDir: tmpHome.path, date: date, timeZone: utc)
    check(first.filename == "webcap-2026-01-05-090407.png", "first desktop filename")
    try Data().write(to: first.url)

    let second = OutputPath.buildDesktopURL(homeDir: tmpHome.path, date: date, timeZone: utc)
    check(second.filename == "webcap-2026-01-05-090407-1.png", "second desktop filename avoids collision")
}

private func testCaptureDelays() {
    check(CaptureDelay.auto.displayName == "Auto delay" && CaptureDelay.auto.wait == .auto && CaptureDelay.auto.fixedSeconds == nil,
          "auto delay metadata")
    check(CaptureDelay.none.displayName == "No delay" && CaptureDelay.none.wait == .none && CaptureDelay.none.fixedSeconds == nil,
          "none delay metadata")
    check(CaptureDelay.s1.displayName == "1s delay" && CaptureDelay.s1.wait == .fixed(1) && CaptureDelay.s1.fixedSeconds == 1,
          "1s delay metadata")
    check(CaptureDelay.s2.displayName == "2s delay" && CaptureDelay.s2.wait == .fixed(2) && CaptureDelay.s2.fixedSeconds == 2,
          "2s delay metadata")
    check(CaptureDelay.s3.displayName == "3s delay" && CaptureDelay.s3.wait == .fixed(3) && CaptureDelay.s3.fixedSeconds == 3,
          "3s delay metadata")
    check(CaptureDelay.s5.displayName == "5s delay" && CaptureDelay.s5.wait == .fixed(5) && CaptureDelay.s5.fixedSeconds == 5,
          "5s delay metadata")
    check(CaptureDelay.s10.displayName == "10s delay" && CaptureDelay.s10.wait == .fixed(10) && CaptureDelay.s10.fixedSeconds == 10,
          "10s delay metadata")

    check(CaptureWait.parseCLI("auto") == .auto, "parseCLI auto")
    check(CaptureWait.parseCLI("AUTO") == .auto, "parseCLI AUTO")
    check(CaptureWait.parseCLI("none") == CaptureWait.none, "parseCLI none")
    check(CaptureWait.parseCLI("0") == CaptureWait.none, "parseCLI 0")
    check(CaptureWait.parseCLI("0s") == CaptureWait.none, "parseCLI 0s")
    check(CaptureWait.parseCLI("2") == .fixed(2), "parseCLI 2")
    check(CaptureWait.parseCLI("1.5s") == .fixed(1.5), "parseCLI 1.5s")
    check(CaptureWait.parseCLI("10") == .fixed(10), "parseCLI 10")

    for bad in ["", "-1", "61", "abc", "nan", "inf"] {
        check(CaptureWait.parseCLI(bad) == nil, "expected nil for CLI delay '\(bad)'")
    }
}

private func testSettingsPersistence() {
    let suiteName = "io.webcap.test.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let initial = AppSettings.load(from: defaults)
    check(initial == AppSettings(), "default settings mismatch")

    let custom = AppSettings(
        preset: .custom,
        customWidth: "1600",
        customHeight: "900",
        ignoreHeight: true,
        scale: .x3,
        delay: .s3
    )
    custom.save(to: defaults)

    let reloaded = AppSettings.load(from: defaults)
    check(reloaded == custom, "reloaded settings should match saved settings")
}

private func testShortcutFiles() throws {
    let fm = FileManager.default
    let home = "/Users/test"
    let tmpDir = fm.temporaryDirectory.appendingPathComponent("webcap_shortcut_\(UUID().uuidString)")
    try fm.createDirectory(at: tmpDir, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: tmpDir) }

    // XML .webloc
    let xmlWebloc = tmpDir.appendingPathComponent("page.webloc")
    let xmlData = try PropertyListSerialization.data(
        fromPropertyList: ["URL": "https://example.com/page"],
        format: .xml,
        options: 0
    )
    try xmlData.write(to: xmlWebloc)
    let resolvedXML = try URLNormalizer.normalize(xmlWebloc.path, homeDir: home)
    check(!resolvedXML.isFileURL && resolvedXML.url.absoluteString == "https://example.com/page",
          "XML .webloc resolves to https URL")

    // Binary plist .webloc
    let binWebloc = tmpDir.appendingPathComponent("binary.webloc")
    let binData = try PropertyListSerialization.data(
        fromPropertyList: ["URL": "https://example.com/binary"],
        format: .binary,
        options: 0
    )
    try binData.write(to: binWebloc)
    let resolvedBin = try URLNormalizer.normalize(binWebloc.path, homeDir: home)
    check(!resolvedBin.isFileURL && resolvedBin.url.absoluteString == "https://example.com/binary",
          "Binary .webloc resolves to https URL")

    // .inetloc
    let inetloc = tmpDir.appendingPathComponent("link.inetloc")
    let inetData = try PropertyListSerialization.data(
        fromPropertyList: ["URL": "https://example.com/inet"],
        format: .xml,
        options: 0
    )
    try inetData.write(to: inetloc)
    let resolvedInet = try URLNormalizer.normalize(inetloc.path, homeDir: home)
    check(!resolvedInet.isFileURL && resolvedInet.url.absoluteString == "https://example.com/inet",
          ".inetloc resolves to https URL")

    // Windows .url (uppercase URL= with CRLF)
    let winURL = tmpDir.appendingPathComponent("site.url")
    try Data("[InternetShortcut]\r\nURL=https://example.com/win\r\n".utf8).write(to: winURL)
    let resolvedWin = try URLNormalizer.normalize(winURL.path, homeDir: home)
    check(!resolvedWin.isFileURL && resolvedWin.url.absoluteString == "https://example.com/win",
          ".url resolves uppercase URL=")

    // Windows .url (lowercase url=)
    let winLower = tmpDir.appendingPathComponent("lower.url")
    try Data("[InternetShortcut]\nurl=https://example.com/lower\n".utf8).write(to: winLower)
    let resolvedLower = try URLNormalizer.normalize(winLower.path, homeDir: home)
    check(!resolvedLower.isFileURL && resolvedLower.url.absoluteString == "https://example.com/lower",
          ".url resolves lowercase url=")

    // .webloc pointing to a file:// HTML path (no infinite recursion)
    let htmlFile = tmpDir.appendingPathComponent("local.html")
    try Data("<html></html>".utf8).write(to: htmlFile)
    let fileWebloc = tmpDir.appendingPathComponent("local.webloc")
    let fileWeblocData = try PropertyListSerialization.data(
        fromPropertyList: ["URL": htmlFile.absoluteString],
        format: .xml,
        options: 0
    )
    try fileWeblocData.write(to: fileWebloc)
    let resolvedFile = try URLNormalizer.normalize(fileWebloc.path, homeDir: home)
    check(resolvedFile.isFileURL && resolvedFile.url.path == htmlFile.path,
          ".webloc resolves to local file URL")

    // Self-referential .webloc must not recurse infinitely
    let selfWebloc = tmpDir.appendingPathComponent("self.webloc")
    let selfData = try PropertyListSerialization.data(
        fromPropertyList: ["URL": selfWebloc.absoluteString],
        format: .xml,
        options: 0
    )
    try selfData.write(to: selfWebloc)
    let resolvedSelf = try URLNormalizer.normalize(selfWebloc.path, homeDir: home)
    check(resolvedSelf.isFileURL && resolvedSelf.url.path == selfWebloc.path,
          "self-referential .webloc stops after one resolution")

    // Malformed .webloc throws
    let badWebloc = tmpDir.appendingPathComponent("bad.webloc")
    try Data("not a plist".utf8).write(to: badWebloc)
    do {
        _ = try URLNormalizer.normalize(badWebloc.path, homeDir: home)
        check(false, "expected error for malformed .webloc")
    } catch {
        // Expected
    }
}

@main
struct TestCore {
    static func main() throws {
        try testURLNormalization()
        try testShortcutFiles()
        try testResolutions()
        try testOutputNaming()
        testCaptureDelays()
        testSettingsPersistence()
        print("All Webcap unit tests passed.")
    }
}
