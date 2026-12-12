import AppKit
import XCTest
@testable import AllOfMacOS

final class WindowSnapUndoTests: XCTestCase {
    private let original = CGRect(x: 160, y: 100, width: 640, height: 480)
    private let landed = CGRect(x: 0, y: 24, width: 720, height: 876)
    private let screen = CGRect(x: 0, y: 24, width: 1440, height: 876)

    func testNoReceiptForARefusalUnchangedWindowOrBackgroundReflow() {
        XCTAssertNil(WindowManager.SnapUndo(successful: false, interactiveSnap: true, before: original, landed: landed))
        XCTAssertNil(WindowManager.SnapUndo(successful: true, interactiveSnap: true, before: original, landed: original))
        XCTAssertNil(WindowManager.SnapUndo(successful: true, interactiveSnap: false, before: original, landed: landed))
    }

    func testOnlyTheExactLandedWindowAndReceiptCanBeUndone() throws {
        let receipt = try XCTUnwrap(WindowManager.SnapUndo(successful: true, interactiveSnap: true, before: original, landed: landed))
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
        let receipt = try XCTUnwrap(WindowManager.SnapUndo(successful: true, interactiveSnap: true, before: original, landed: moved))
        XCTAssertTrue(receipt.canRestore(request: receipt.id, current: moved, original: original, visibleAreas: [screen, second]))
        XCTAssertFalse(receipt.canRestore(request: receipt.id, current: moved, original: original, visibleAreas: [second]))
        XCTAssertFalse(receipt.canRestore(request: receipt.id, current: moved, original: original, visibleAreas: [screen]))
    }
}
