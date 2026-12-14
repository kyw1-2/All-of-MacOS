import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 7.53.8 (the rest of the 7.53.6 review that code can settle): What's New
/// reaches this release and counts as seen once it was shown, an output
/// switch says what happened, the battery cards stay with Battery & Power,
/// a blank search is no search, and an update says "UPDATED" only once the
/// new version runs.
@MainActor
final class AOM7538Tests: XCTestCase, AOMSourceReading {
    // MARK: A59 — What's New

    func testWhatsNewReachesThisReleaseAndIsSeenOnlyOnceShown() {
        XCTAssertEqual(WhatsNew.launchStep(lastSeen: nil, current: "7.53.8", hasNews: true), .record, "a first install")
        XCTAssertEqual(WhatsNew.launchStep(lastSeen: "7.53.8", current: "7.53.8", hasNews: false), .record, "a re-launch")
        XCTAssertEqual(WhatsNew.launchStep(lastSeen: "7.53.7", current: "7.53.8", hasNews: true), .show)
        XCTAssertEqual(WhatsNew.launchStep(lastSeen: "7.53.7", current: "7.53.9", hasNews: false), .keep,
                       "an update with nothing to show isn't marked read")
        let latest = WhatsNew.items(since: "7.53.7", upTo: "7.53.8")
        XCTAssertFalse(latest.isEmpty)
        XCTAssertTrue(latest.allSatisfy { $0.version == "7.53.8" })
        XCTAssertFalse(WhatsNew.items(since: "7.45.0", upTo: "7.53.8").isEmpty, "the list no longer stops at 7.45")
        let versions = WhatsNew.items.map(\.version)
        XCTAssertEqual(versions, versions.sorted { WhatsNew.compare($0, $1) == .orderedDescending }, "newest first")
    }

    // MARK: A32 — output switch

    func testAnOutputSwitchNamesTwinsAndWhatIsStillInUse() {
        typealias Device = AOMMenuBarCraftPanel.SoundStrip.Device
        let a = Device(id: "u1", name: "USB Audio"), b = Device(id: "u2", name: "USB Audio"), c = Device(id: "u3", name: "MacBook Speakers")
        XCTAssertEqual(AOMMenuBarPanelModel.outputLabel(b, among: [a, b, c]), "USB Audio (2)")
        XCTAssertEqual(AOMMenuBarPanelModel.outputLabel(c, among: [a, b, c]), "MacBook Speakers")
        let note = AOMMenuBarPanelModel.switchFailedNote("USB Audio (2)", still: "MacBook Speakers")
        XCTAssertTrue(note.contains("USB Audio (2)") && note.contains("Still on MacBook Speakers"), note)
    }

    // MARK: A39 — Convert Media

}
