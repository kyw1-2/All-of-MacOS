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
        XCTAssertTrue(QuickCommandPalette.blocksRepeatedReturn(on: .uninstallApps))
        XCTAssertTrue(QuickCommandPalette.blocksRepeatedReturn(on: .uninstallReview(app)))
        XCTAssertTrue(QuickCommandPalette.blocksRepeatedReturn(on: .confirm))
        XCTAssertFalse(QuickCommandPalette.blocksRepeatedReturn(on: nil))
    }

    func testConfirmationDefaultsToCancelAndTheReviewCannotAutoMove() throws {
        let tree = AOMSourceTree.repository
        let launcher = tree.appendingPathComponent("AllOfMacOS/Views/Launcher")
        let results = try String(contentsOf: launcher.appendingPathComponent("QuickCommandPalette+Results.swift"), encoding: .utf8)
        let confirmation = try String(contentsOf: launcher.appendingPathComponent("QuickCommandPalette+AI.swift"), encoding: .utf8)
        XCTAssertTrue(results.contains("confirmUninstall(flow)"))
        XCTAssertTrue(confirmation.contains("return [cancel, accept]"))
        XCTAssertFalse(results.contains("trashNowOrWhenReady"))
    }
}
