import AppKit
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 7.31.0 (docs/design-7.31.md): unfinished items from the ledgers and the
/// efficiency audit.
@MainActor
final class AOM7310Tests: XCTestCase {
    // MARK: Screen-text triggers edit in place (7.23 §3)

    func testScreenTextTriggersRoundTripThroughOneEncoding() {
        let region = ScreenTextArea.region(x: 10, y: 20, width: 300, height: 120)
        let kind = SystemTriggerKind.screenText("Build failed", interval: 7, area: region)
        XCTAssertEqual(kind, .screenTextAppearsIn(text: "Build failed", intervalSeconds: 7, area: region))
        XCTAssertEqual(kind.screenTextParts?.text, "Build failed")
        XCTAssertEqual(kind.screenTextParts?.interval, 7)
        XCTAssertEqual(kind.screenTextParts?.area, region)
        // The whole display keeps the 7.22 case, so older triggers still match.
        XCTAssertEqual(SystemTriggerKind.screenText("OK", interval: 5, area: .display),
                       .screenTextAppears(text: "OK", intervalSeconds: 5))
        XCTAssertEqual(SystemTriggerKind.screenTextAppears(text: "OK", intervalSeconds: 5).screenTextParts?.area, .display)
    }

    // MARK: Clipboard expiry on AOM's icon (7.23 §3)

    func testTheStatusItemTitleCarriesWeatherAndExpiringItems() {
        XCTAssertEqual(AppDelegate.statusTitle(weather: nil), "")
        XCTAssertEqual(AppDelegate.statusTitle(weather: "12°"), " 12°")
        // 7.33: expiring items are an hourglass and a count inside the
        // template icon, not "⏳" in the title.
        let plain = AOMMenuBarIcon.image(.active, expiring: 0)
        let marked = AOMMenuBarIcon.image(.active, expiring: 3)
        XCTAssertEqual(plain.size, AOMMenuBarIcon.size)
        XCTAssertGreaterThan(marked.size.width, AOMMenuBarIcon.size.width)
        XCTAssertTrue(marked.isTemplate)
        XCTAssertEqual(marked.accessibilityDescription?.contains("3 clipboard items"), true)
    }

    // MARK: aom://link (7.28 §6a)

    func testLinkedItemDeepLinksParseOnlyAValidID() throws {
        let id = UUID()
        let url = try XCTUnwrap(URL(string: ItemLinks.deepLink(for: id)))
        XCTAssertEqual(AOMCaptureDeepLink.parse(url), .openLinkedItem(id))
        XCTAssertNil(AOMCaptureDeepLink.parse(URL(string: "aom://link?id=not-a-uuid")!))
        XCTAssertNil(AOMCaptureDeepLink.parse(URL(string: "aom://link")!))
        XCTAssertNil(AOMCaptureDeepLink.parse(URL(string: "aom://link?id=\(id.uuidString)&id=\(id.uuidString)")!))
        XCTAssertNil(AOMCaptureDeepLink.parse(URL(string: "aom://link?id=\(id.uuidString)&open=1")!))
    }

    // MARK: Efficiency

    func testTheClassifierKeyFollowsEveryChangeTheClassifierReads() {
        let items = [[NSPasteboard.PasteboardType.string.rawValue: Data("hello".utf8)]]
        let entry = ClipboardEntry(title: "note", items: items)
        let key = ClipboardIntelligence.verdictKey(entry)
        XCTAssertEqual(ClipboardIntelligence.verdictKey(entry), key, "stable while nothing changes")
        var renamed = entry; renamed.title = "password"
        XCTAssertNotEqual(ClipboardIntelligence.verdictKey(renamed), key, "a rename is read by the classifier")
        var recognised = entry; recognised.recognizedText = "sk-live-…"
        XCTAssertNotEqual(ClipboardIntelligence.verdictKey(recognised), key, "image text is read by the classifier")
        var edited = entry; edited.contentRevision = UUID()
        XCTAssertNotEqual(ClipboardIntelligence.verdictKey(edited), key, "an edit sets a new revision")
    }

    func testTheTypingFixSwitchIsReadWithoutTheMainActor() {
        let key = TypingAutoFix.defaultsKey
        let saved = UserDefaults.standard.object(forKey: key)
        defer { if let saved { UserDefaults.standard.set(saved, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) } }
        UserDefaults.standard.set(false, forKey: key)
        XCTAssertFalse(TypingAutoFix.isEnabledForTap)
        UserDefaults.standard.set(true, forKey: key)
        XCTAssertTrue(TypingAutoFix.isEnabledForTap)
    }

    // The idle audio backstop (20 s) is checked in AOM63Tests, which already
    // carries AppAudioEngine's macOS 14.2 availability.

    func testOnePassImageReadsDoNotFillThePasteCache() {
        ClipboardBlobVault.shared.clearCache()
        let png = Data([0x89, 0x50, 0x4E, 0x47])
        let entry = ClipboardEntry(title: "image", items: [[NSPasteboard.PasteboardType.png.rawValue: png]])
        XCTAssertEqual(entry.imageData(caching: false), png)
        XCTAssertEqual(entry.imageData, png)
        XCTAssertEqual(ClipboardBlobVault.shared.cachedByteCount, 0, "inline bytes are never cached either way")
    }
}
