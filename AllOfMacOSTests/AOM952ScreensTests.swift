@testable import AllOfMacOS
@testable import AOMCore
import SwiftUI
import XCTest

/// 9.5.2: what the screens say in low windows and while a thing is only kept.
final class AOM952ScreensTests: XCTestCase {
    @MainActor
    func testDeskRejectsLateWallpaperAfterChangeOrClose() throws {
        let desk = AOMDesk()
        let one = URL(fileURLWithPath: "/one"), two = URL(fileURLWithPath: "/two")
        let image = try XCTUnwrap(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0,
                                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage())
        XCTAssertEqual(desk.requestWallpapers([1: one, 2: two]).count, 2)
        desk.receiveWallpaper(image, for: 1, from: one)
        XCTAssertNotNil(desk.wallpapers[1])
        XCTAssertEqual(desk.requestWallpapers([2: one]), [2: one])
        desk.receiveWallpaper(image, for: 2, from: two)
        XCTAssertTrue(desk.wallpapers.isEmpty)
        desk.receiveWallpaper(image, for: 2, from: one)
        XCTAssertNotNil(desk.wallpapers[2])
        desk.follow(false)
        desk.receiveWallpaper(image, for: 2, from: one)
        XCTAssertTrue(desk.wallpapers.isEmpty)
        XCTAssertEqual(desk.requestWallpapers([2: one]), [2: one])
    }

    @MainActor
    func testDeskReadGateCoalescesAndRejectsObsoleteSnapshots() throws {
        var reads = AOMDesk.ReadGate()
        let before = try XCTUnwrap(reads.request())
        XCTAssertTrue(reads.isCurrent(before))
        for _ in 0..<20 { XCTAssertNil(reads.request()) }
        XCTAssertFalse(reads.isCurrent(before))
        XCTAssertTrue(reads.finish(before), "twenty refreshes need one follow-up")
        let after = try XCTUnwrap(reads.request())
        XCTAssertTrue(reads.isCurrent(after))
        XCTAssertFalse(reads.finish(before), "old completion doesn't release the new slot")
        XCTAssertNil(reads.request())
        XCTAssertTrue(reads.finish(after))
    }

    @MainActor
    func testDeskReadGateClosingAndReopeningDuringRead() throws {
        var reads = AOMDesk.ReadGate()
        let before = try XCTUnwrap(reads.request())
        reads.invalidate()
        XCTAssertFalse(reads.isCurrent(before))
        XCTAssertFalse(reads.finish(before), "closed page doesn't request another read")
        let open = try XCTUnwrap(reads.request())
        reads.invalidate()
        XCTAssertNil(reads.request(), "reopen while the previous read is still in flight")
        XCTAssertFalse(reads.isCurrent(open))
        XCTAssertTrue(reads.finish(open))
        let latest = try XCTUnwrap(reads.request())
        XCTAssertTrue(reads.isCurrent(latest))
        XCTAssertFalse(reads.finish(latest))
    }

    func testFocusMinutesAreIndependentOfTheRunTotal() {
        let now = Date()
        let recap = AOMRecap.make(runs: Array(repeating: now, count: 30), focus: [(now, 30)],
                                  made: [], firstSeen: nil, now: now)
        XCTAssertEqual(recap.total, 30)
        XCTAssertEqual(AOMRecapPoster.figures(recap, isLow: true).first(where: \.isDuration)?.displayValue, "30m")
        XCTAssertEqual(AOMRecap.Figure(isDuration: true, title: "Focus minutes", value: 515, previous: nil).displayValue, "8h 35m")
    }

    func testALowRecapTellsTheTotalOnce() {
        func recap(_ total: Int) -> AOMRecap {
            AOMRecap(sentence: "", figures: [.init(title: "Automations", value: total, previous: nil), .init(title: "Captures", value: 3, previous: nil)],
                     days: [], isFirstWeek: false, total: total)
        }
        XCTAssertEqual(AOMRecapPoster.figures(recap(41), isLow: true).map(\.title), ["Captures"])
        XCTAssertEqual(AOMRecapPoster.figures(recap(41), isLow: false).count, 2, "a high window keeps all of them")
        XCTAssertEqual(AOMRecapPoster.figures(recap(0), isLow: true).count, 2, "nothing yet: the sentence has no number")
    }

    func testAFolderRuleSaysFirstWhereThingsGo() {
        let move = FolderRuleAction(kind: .move, folderPath: "/Sample/Invoices"), tag = FolderRuleAction(kind: .addTags, tags: ["Paid"])
        let name = FolderRuleCondition(attribute: .name, values: ["invoice"])
        let one = FolderRulesText.summary(FolderRule(folderID: UUID(), name: "", conditions: [name], actions: [move]))
        XCTAssertTrue(one.hasPrefix(move.stepTitle + " · "), one)
        let more = FolderRulesText.summary(FolderRule(folderID: UUID(), name: "", conditions: [name, name, name], actions: [move, tag]))
        XCTAssertTrue(more.hasPrefix(move.stepTitle + " +1 · ") && more.hasSuffix(" +2"), more)
        XCTAssertEqual(FolderRulesText.summary(FolderRule(folderID: UUID(), name: "", conditions: [], actions: [])), "No actions · No conditions")
    }

    func testALineNamesItsOutput() {
        func route(_ uid: String?, _ label: String, missing: Bool = false) -> AudioWorkspaceDirectory.Route { .init(uid: uid, label: label, detail: "", missing: missing) }
        XCTAssertEqual(AudioSoundLinesPlan.words(route("a", "Headphones"), system: "Speakers", isKept: false), "To Headphones")
        XCTAssertEqual(AudioSoundLinesPlan.words(route(nil, "System"), system: "Speakers", isKept: true), "Kept: Speakers")
        XCTAssertEqual(AudioSoundLinesPlan.words(route(nil, "System"), system: nil, isKept: false), "To the Mac's output")
        XCTAssertEqual(AudioSoundLinesPlan.words(route("b", "Missing", missing: true), system: "Speakers", isKept: false), "Its output isn't connected")
    }

    func testAKeptLineIsDottedAndTheChosenOneWider() {
        let kept = AudioSoundLineShape.stroke(volume: 1, isKept: true, isSelected: false)
        let plain = AudioSoundLineShape.stroke(volume: 1, isKept: false, isSelected: false)
        XCTAssertFalse(kept.dash.isEmpty)
        XCTAssertTrue(plain.dash.isEmpty)
        XCTAssertLessThan(kept.lineWidth, plain.lineWidth)
        XCTAssertGreaterThan(AudioSoundLineShape.stroke(volume: 1, isKept: false, isSelected: true).lineWidth, plain.lineWidth)
    }

    func testTheDeskSaysWhatItsKeysDo() {
        let one = AOMLiveDesk.keys(displays: 1)
        let two = AOMLiveDesk.keys(displays: 2)
        XCTAssertTrue(one.contains("place it") && one.contains("Return"))
        XCTAssertTrue(two.contains("changes the display") && two.contains("brings it to the front"))
        XCTAssertFalse(one.contains("to a side"), "the arrows also center, fill and lower the window")
        // 9.14: every place under the desk has a word of its own.
        let names = AOMLiveDesk.quick.map(AOMLiveDesk.short)
        XCTAssertEqual(names, ["Left", "Right", "Top", "Bottom", "Center", "Fill"])
    }
}
