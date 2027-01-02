import AppKit
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

@MainActor
final class BackendButtonDragFencePass6Tests: XCTestCase {
    func testCancelledPressConsumesOnlyItsOwnReleaseAndCannotRevive() {
        var drag = ButtonDragTracker()
        XCTAssertEqual(drag.down(3, use: .desktops, at: .zero), .take)
        drag.cancelCurrent()
        XCTAssertEqual(drag.moved(3, to: CGPoint(x: -300, y: 0), time: 1), .take)
        XCTAssertEqual(drag.moved(4, to: .zero, time: 1), .pass)
        XCTAssertEqual(drag.up(4, time: 1), .pass)
        XCTAssertEqual(drag.up(3, time: 1), .take)
        XCTAssertEqual(drag.down(3, use: .desktops, at: .zero), .take)
        XCTAssertEqual(drag.moved(3, to: CGPoint(x: -300, y: 0), time: 2), .go(.nextDesktop))
    }

    private func event(_ type: CGEventType, at point: CGPoint) throws -> CGEvent {
        let event = try XCTUnwrap(CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .center))
        event.setIntegerValueField(.mouseEventButtonNumber, value: 2)
        event.flags = []
        return event
    }

    func testSettingOrPauseChangeCancelsHeldEffectsAndQueuedDesktopAction() throws {
        let tap = ButtonDragTap()
        var allowed = true
        var permits: [() -> Bool] = []
        var posted: [CGEvent] = []
        tap.isAllowed = { allowed }
        tap.go = { _, _, permitted in permits.append(permitted) }
        tap.post = { posted.append($0) }
        tap.updateUses([2: .desktops])
        XCTAssertTrue(tap.takes(.otherMouseDown, try event(.otherMouseDown, at: .zero), at: 0))
        XCTAssertTrue(tap.takes(.otherMouseDragged, try event(.otherMouseDragged, at: CGPoint(x: -70, y: 0)), at: 0.1))
        XCTAssertEqual(permits.count, 1)
        XCTAssertTrue(try XCTUnwrap(permits.first)())

        tap.updateRest(true)
        tap.updateRest(false)
        XCTAssertFalse(try XCTUnwrap(permits.first)())
        XCTAssertTrue(tap.takes(.otherMouseDragged, try event(.otherMouseDragged, at: CGPoint(x: -400, y: 0)), at: 0.2))
        XCTAssertTrue(tap.takes(.otherMouseUp, try event(.otherMouseUp, at: .zero), at: 0.3))
        XCTAssertEqual(permits.count, 1)
        XCTAssertTrue(posted.isEmpty)

        XCTAssertTrue(tap.takes(.otherMouseDown, try event(.otherMouseDown, at: .zero), at: 1))
        allowed = false
        XCTAssertTrue(tap.takes(.otherMouseDragged, try event(.otherMouseDragged, at: CGPoint(x: -400, y: 0)), at: 1.1))
        allowed = true
        XCTAssertTrue(tap.takes(.otherMouseUp, try event(.otherMouseUp, at: .zero), at: 1.2))
        XCTAssertEqual(permits.count, 1)
        XCTAssertTrue(posted.isEmpty)

        XCTAssertTrue(tap.takes(.otherMouseDown, try event(.otherMouseDown, at: .zero), at: 2))
        tap.updateUses([2: .scroll])
        XCTAssertTrue(tap.takes(.otherMouseDragged, try event(.otherMouseDragged, at: CGPoint(x: 0, y: 200)), at: 2.1))
        XCTAssertTrue(tap.takes(.otherMouseUp, try event(.otherMouseUp, at: .zero), at: 2.2))
        XCTAssertTrue(posted.isEmpty)
    }
}
