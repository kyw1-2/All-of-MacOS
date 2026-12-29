import AOMCore
import AppKit
import XCTest
@testable import AllOfMacOS

final class WindowSnapUndoTests: XCTestCase {
    private let original = CGRect(x: 160, y: 100, width: 640, height: 480)
    private let landed = CGRect(x: 0, y: 24, width: 720, height: 876)
    private let screen = CGRect(x: 0, y: 24, width: 1440, height: 876)

    func testDisplayOrderAndUnavailableIdentity() throws {
        let second = screen.offsetBy(dx: screen.width, dy: 0)
        var layout = SavedWindowLayout(name: "Work", windows: [])
        let legacy = try JSONDecoder().decode(SavedWindowLayout.self, from: JSONEncoder().encode(layout))
        XCTAssertFalse(legacy.changedDisplays(["left": screen]))
        layout.displayFrames = ["left": screen, "right": second]
        XCTAssertFalse(layout.changedDisplays(["right": second, "left": screen]))
        XCTAssertTrue(layout.changedDisplays(["left": second, "right": screen]))
        XCTAssertTrue(layout.changedDisplays(["right": second]))
        let window = SavedWindowPlacement(bundleID: "test", title: "Doc", identifier: "", displayID: "same",
                                          normalizedFrame: CGRect(x: 0, y: 0, width: 1, height: 1))
        let plan = SavedWindowRestorePlan.make([window], candidates: [window], displayIDs: ["same", "same"],
                                               visibleFrames: [screen, second])
        XCTAssertTrue(plan.moves.isEmpty)
        XCTAssertEqual(plan.skipped.first?.reason, .displayAmbiguous)
        XCTAssertTrue(plan.needsReview)
        var closed = SavedWindowRestorePlan.make([window], candidates: [], displayIDs: ["same"], visibleFrames: [screen])
        XCTAssertEqual(closed.skipped.first?.reason, .windowNotFound)
        XCTAssertFalse(closed.needsReview, "a closed app doesn't stop the others from going back at one press")
        closed.displaysChanged = true
        XCTAssertTrue(closed.needsReview)
    }

    func testSurvivingWindowKeepsItsOwnPlacementWithSharedIdentifier() {
        let left = SavedWindowPlacement(bundleID: "com.apple.finder", title: "Documents", identifier: "FinderWindow",
                                         displayID: "desk", normalizedFrame: CGRect(x: 0, y: 0, width: 0.5, height: 1))
        var right = left
        right.title = "Downloads"
        right.normalizedFrame.origin.x = 0.5
        func restore(_ saved: [SavedWindowPlacement], _ open: SavedWindowPlacement) -> SavedWindowRestorePlan {
            SavedWindowRestorePlan.make(saved, candidates: [open], displayIDs: ["desk"], visibleFrames: [screen])
        }
        for saved in [[left, right], [right, left]] {
            let plan = restore(saved, right)
            XCTAssertEqual(plan.moves.map(\.frame), [landed.offsetBy(dx: landed.width, dy: 0)])
            XCTAssertEqual(plan.skipped.map { saved[$0.placement].title }, ["Documents"])
            XCTAssertFalse(plan.needsReview)
        }
        var renamed = right
        renamed.title = "Pictures"
        XCTAssertTrue(restore([left, right], renamed).moves.isEmpty)
        XCTAssertEqual(restore([left], renamed).moves.map(\.frame), [landed], "one saved window may change its title")
    }

    func testAnUndoOfferBelongsOnlyToItsPlacement() throws {
        var history = WindowManager.PlacementHistory<String>()
        history.append(["First frame"])
        let first = try XCTUnwrap(history.lastID)
        history.append(["Second frame"])
        XCTAssertNotEqual(first, history.lastID)
        XCTAssertEqual(history.popLast(), ["Second frame"])
        XCTAssertEqual(history.lastID, first)
    }

    func testNoReceiptForARefusalUnchangedWindowOrBackgroundReflow() {
        XCTAssertNil(WindowManager.SnapUndo(request: UUID(), successful: false, interactiveSnap: true, before: original, landed: landed))
        XCTAssertNil(WindowManager.SnapUndo(request: UUID(), successful: true, interactiveSnap: true, before: original, landed: original))
        XCTAssertNil(WindowManager.SnapUndo(request: UUID(), successful: true, interactiveSnap: false, before: original, landed: landed))
    }

    func testOnlyTheExactLandedWindowAndReceiptCanBeUndone() throws {
        let receipt = try XCTUnwrap(WindowManager.SnapUndo(request: UUID(), successful: true, interactiveSnap: true, before: original, landed: landed))
        XCTAssertTrue(receipt.canRestore(request: receipt.id, current: landed, original: original, visibleAreas: [screen]))
        XCTAssertFalse(receipt.canRestore(request: UUID(), current: landed, original: original, visibleAreas: [screen]))
        XCTAssertFalse(receipt.canRestore(request: receipt.id, current: landed.offsetBy(dx: 20, dy: 0),
                                          original: original, visibleAreas: [screen]))
        XCTAssertFalse(receipt.canRestore(request: receipt.id, current: landed.insetBy(dx: 0, dy: 10),
                                          original: original, visibleAreas: [screen]))
    }

    func testCrossDisplayUndoRequiresBothAreasToStillExist() throws {
        let second = screen.offsetBy(dx: screen.width, dy: 0)
        let moved = landed.offsetBy(dx: screen.width, dy: 0)
        let receipt = try XCTUnwrap(WindowManager.SnapUndo(request: UUID(), successful: true, interactiveSnap: true, before: original, landed: moved))
        XCTAssertTrue(receipt.canRestore(request: receipt.id, current: moved, original: original, visibleAreas: [screen, second]))
        XCTAssertFalse(receipt.canRestore(request: receipt.id, current: moved, original: original, visibleAreas: [second]))
        XCTAssertFalse(receipt.canRestore(request: receipt.id, current: moved, original: original, visibleAreas: [screen]))
    }

    private func receipt(_ id: UUID) throws -> WindowManager.SnapUndo {
        try XCTUnwrap(WindowManager.SnapUndo(request: id, successful: true, interactiveSnap: true,
                                             before: original, landed: landed))
    }

    func testLateWindowNeverStealsNewerSnapOrMakesUndoPopTheWrongHistoryEntry() throws {
        for finishesBFirst in [true, false] {
            var history = WindowManager.PlacementHistory<String>()
            let a = history.begin()
            let b = history.begin()
            if finishesBFirst { history.append(["B"], snap: try receipt(b)) }
            history.append(["A"], snap: try receipt(a))
            XCTAssertNil(history.frame(for: a))
            if !finishesBFirst {
                XCTAssertNil(history.snap)
                history.append(["B"], snap: try receipt(b))
            }
            XCTAssertEqual(history.snap?.id, b)
            XCTAssertEqual(history.frame(for: b), "B")
            history.consume(b)
            XCTAssertNil(history.snap)
            XCTAssertEqual(history.popLast(), ["A"])
            XCTAssertEqual(history.count, 0)
        }
    }

    func testNativePendingSuccessOrRejectionNeverOffersThePreviousWindow() throws {
        var history = WindowManager.PlacementHistory<String>()
        let a = history.begin()
        history.append(["A"], snap: try receipt(a))
        XCTAssertEqual(history.snap?.id, a)
        let native = history.begin()
        XCTAssertNil(history.snap)
        XCTAssertNil(history.frame(for: a))
        history.invalidate(native)
        XCTAssertNil(history.snap)
        XCTAssertEqual(history.popLast(), ["A"])
    }

    func testNativeFallbackReusesItsTicketEvenAfterAnotherWindowTakesPriority() throws {
        var history = WindowManager.PlacementHistory<String>()
        let first = history.begin()
        history.append(["AX fallback"], snap: try receipt(first))
        XCTAssertEqual(history.snap?.id, first)
        let late = history.begin()
        let current = history.begin()
        history.append(["C"], snap: try receipt(current))
        history.append(["late fallback"], snap: try receipt(late))
        history.invalidate(late)
        XCTAssertEqual(history.frame(for: current), "C")
        XCTAssertNil(history.frame(for: late))
        XCTAssertEqual(history.popLast(), ["late fallback"])
        XCTAssertNil(history.snap)
        XCTAssertEqual(history.popLast(), ["C"])
    }

    func testFailedLatestBatchAndEvictionDoNotResurrectAnOldReceipt() throws {
        var history = WindowManager.PlacementHistory<String>()
        let a = history.begin()
        _ = history.begin() // B was refused or did not move.
        history.append(["A"], snap: try receipt(a))
        XCTAssertNil(history.snap)
        let c = history.begin()
        history.append(["C"], snap: try receipt(c))
        history.invalidate()
        history.append(["D", "E"])
        XCTAssertNil(history.snap)
        let f = history.begin()
        history.append(["F"], snap: try receipt(f))
        for _ in 0..<50 { history.append(["late"]) }
        XCTAssertNil(history.snap)
        XCTAssertEqual(history.count, 50)
    }

    func testUndoCancelsOnlyItsWindowBeforeAndAfterDisplayFrameRead() throws {
        var queue = TitleBarWindowSnap.ResnapQueue()
        queue.schedule(["A", "B", "C"])
        queue.cancel("A") // Waiting for the displays to settle.
        let batch = try XCTUnwrap(queue.take())
        XCTAssertEqual(batch.keys, Set(["B", "C"]))
        queue.cancel("B") // The worker already copied B's frame.
        XCTAssertFalse(queue.allows(batch.id, key: "A"))
        XCTAssertFalse(queue.allows(batch.id, key: "B"))
        XCTAssertTrue(queue.allows(batch.id, key: "C"))
        XCTAssertNil(queue.take())
    }

    func testFreshDisplayChangeCannotAuthoriseAnEarlierPendingWrite() throws {
        var queue = TitleBarWindowSnap.ResnapQueue()
        queue.schedule(["A", "B"])
        let first = try XCTUnwrap(queue.take())
        queue.cancel("A")
        queue.schedule(["A", "B"])
        let second = try XCTUnwrap(queue.take())
        XCTAssertFalse(queue.allows(first.id, key: "A"))
        XCTAssertFalse(queue.allows(first.id, key: "B"))
        XCTAssertTrue(queue.allows(second.id, key: "A"))
        XCTAssertTrue(queue.allows(second.id, key: "B"))
    }
}
