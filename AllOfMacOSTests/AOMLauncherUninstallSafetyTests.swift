import AOMCore
import Foundation
import XCTest
@testable import AllOfMacOS

@MainActor
final class AOMLauncherUninstallSafetyTests: XCTestCase {
    private typealias Flow = PaletteUninstallFlow
    private let app = URL(fileURLWithPath: "/Applications/AOM Uninstall Fixture.app")
    private let leftover = CleanupCandidate(url: URL(fileURLWithPath: "/Fixtures/preferences"), size: 45, note: "Preferences")

    private var appCandidate: CleanupCandidate { CleanupCandidate(url: app, size: 100, note: "App") }

    func testNothingCanBeConfirmedWhileCheckingQuittingOrScanning() {
        for phase: Flow.Phase in [.checking, .needsQuit("Fixture"), .quitting("Fixture"), .scanning, .moving, .failed(title: "Failed", detail: "")] {
            XCTAssertNil(Flow.trashSelection(phase: phase, app: app, chosen: [appCandidate], revision: 1))
        }
        XCTAssertNil(Flow.trashSelection(phase: .review, app: app, chosen: [], revision: 1))
    }

    func testConfirmationNamesWhetherTheAppIsIncluded() throws {
        let appAndData = try XCTUnwrap(Flow.trashSelection(phase: .review, app: app, chosen: [appCandidate, leftover], revision: 1))
        XCTAssertTrue(appAndData.includesApp)
        XCTAssertEqual(appAndData.leftovers, 1)
        XCTAssertEqual(appAndData.totalSize, 145)

        let dataOnly = try XCTUnwrap(Flow.trashSelection(phase: .review, app: app, chosen: [leftover], revision: 1))
        XCTAssertFalse(dataOnly.includesApp)
        XCTAssertEqual(dataOnly.leftovers, 1)
    }

    func testOnlyTheExactReviewedSelectionReachesTheMockMove() throws {
        let selected = [appCandidate, leftover]
        let reviewed = try XCTUnwrap(Flow.trashSelection(phase: .review, app: app, chosen: selected, revision: 1))
        let other = CleanupCandidate(url: URL(fileURLWithPath: "/Fixtures/other"), size: 45, note: "Preferences")
        var moves: [[CleanupCandidate]] = []
        let move = { (files: [CleanupCandidate]) in moves.append(files) }

        reviewed.performIfCurrent(nil, move: move)
        reviewed.performIfCurrent(Flow.trashSelection(phase: .review, app: app, chosen: [appCandidate, other], revision: 1), move: move)
        reviewed.performIfCurrent(Flow.trashSelection(phase: .review, app: app, chosen: selected, revision: 2), move: move)
        XCTAssertTrue(moves.isEmpty, "no confirmation, changed targets, or a new scan cannot move anything")

        reviewed.performIfCurrent(Flow.trashSelection(phase: .review, app: app, chosen: selected, revision: 1), move: move)
        reviewed.performIfCurrent(Flow.trashSelection(phase: .moving, app: app, chosen: selected, revision: 1), move: move)
        XCTAssertEqual(moves, [selected])
    }

    func testAnUninstallOrConfirmationCannotConsumeHeldReturn() {
        // The guard runs before route dispatch; the root and every review share it.
        for code: UInt16 in [36, 76] {
            XCTAssertTrue(QuickCommandPalette.blocksRepeatedReturn(code: code, isRepeat: true, multiline: false))
            XCTAssertFalse(QuickCommandPalette.blocksRepeatedReturn(code: code, isRepeat: false, multiline: false))
            XCTAssertFalse(QuickCommandPalette.blocksRepeatedReturn(code: code, isRepeat: true, multiline: true))
        }
        XCTAssertFalse(QuickCommandPalette.blocksRepeatedReturn(code: 125, isRepeat: true, multiline: false))
    }

    func testShiftReturnNeverFallsThroughToADeletionOrThePrimary() {
        typealias Action = QuickCommandPalette.PaletteAction
        var calls: [String] = []
        func row(_ actions: [Action]) -> QuickCommandPalette.PaletteItem {
            .init(id: "fixture", title: "Fixture", subtitle: "", icon: "doc", section: .commands,
                  primary: Action(title: "Open") { calls.append("open") }, secondaries: actions)
        }
        let first = Action(title: "First") { calls.append("first") }
        let second = Action(title: "Second") { calls.append("second") }
        let remove = Action(title: "Remove", isDestructive: true) { calls.append("remove") }
        row([]).shiftReturnAction?.run()
        row([first]).shiftReturnAction?.run()
        row([first, remove]).shiftReturnAction?.run()
        row([first, second]).shiftReturnAction?.run()
        XCTAssertEqual(calls, ["second"])
    }
}
