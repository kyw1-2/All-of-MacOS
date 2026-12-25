import AppKit
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.5: scrolling in Click Hints, a held mouse button, a speed for each
/// device, and drags and scrolls in a recorded macro.
@MainActor
final class AOM95InputTests: XCTestCase {
    // MARK: Click Hints

    func testArrowsScrollWhileThereAreHints() {
        var hints = ClickHintsInputState(labels: ["fa", "fj"], searchTexts: ["Save", "Cancel"])
        XCTAssertEqual(hints.handle(.character("f"), modifiers: []), .updated)
        let ways: [(ClickHintsKey, ClickHintsScroll)] = [(.up, .up), (.down, .down), (.left, .left), (.right, .right),
                                                         (.pageUp, .pageUp), (.pageDown, .pageDown), (.home, .top), (.end, .bottom)]
        for (key, way) in ways { XCTAssertEqual(hints.handle(key, modifiers: []), .scroll(way)) }
        XCTAssertEqual(hints.handle(.character("j"), modifiers: []), .act(target: 1, kind: ClickHintsClickKind(modifiers: [])))
    }

    func testArrowsStillPickInASearch() {
        var hints = ClickHintsInputState(labels: ["f", "j"], searchTexts: ["Save", "Save As"])
        _ = hints.handle(.character("/"), modifiers: [])
        XCTAssertEqual(hints.handle(.down, modifiers: []), .updated)
        XCTAssertEqual(hints.handle(.pageDown, modifiers: []), .scroll(.pageDown))
        XCTAssertEqual(hints.handle(.left, modifiers: []), .unchanged)
    }

    func testHowFarAHintScrolls() {
        let size = CGSize(width: 800, height: 1_000)
        XCTAssertEqual(ClickHintsScroll.pageDown.amount(in: size).y, -800)
        XCTAssertGreaterThan(ClickHintsScroll.up.amount(in: size).y, 0)
        XCTAssertGreaterThan(ClickHintsScroll.left.amount(in: size).x, 0)
        XCTAssertEqual(ClickHintsScroll.left.amount(in: size).y, 0)
        XCTAssertLessThan(ClickHintsScroll.bottom.amount(in: size).y, -100_000)
    }

    // MARK: A held button

    func testAPressWithoutMovingIsAClick() {
        var drag = ButtonDragTracker()
        XCTAssertEqual(drag.down(2, use: .scroll, at: .zero), .take)
        XCTAssertEqual(drag.moved(2, to: CGPoint(x: 2, y: 2), time: 0.01), .take, "a hand that shook")
        XCTAssertEqual(drag.up(2, time: 0.1), .click)
        XCTAssertEqual(drag.down(3, use: .none, at: .zero), .pass)
        XCTAssertEqual(drag.up(3, time: 0.2), .pass)
    }

    func testThePageGoesWithThePointer() {
        var drag = ButtonDragTracker()
        _ = drag.down(2, use: .scroll, at: .zero)
        XCTAssertEqual(drag.moved(2, to: CGPoint(x: 0, y: 20), time: 0.01), .scroll(dx: 0, dy: 20))
        XCTAssertEqual(drag.moved(2, to: CGPoint(x: -5, y: 40), time: 0.02), .scroll(dx: -5, dy: 20))
        XCTAssertEqual(drag.moved(4, to: .zero, time: 0.02), .pass, "another button")
        guard case .glide(_, let dy) = drag.up(2, time: 0.03) else { return XCTFail("let go while it moved") }
        XCTAssertGreaterThan(dy, 0)
        _ = drag.down(2, use: .scroll, at: .zero)
        _ = drag.moved(2, to: CGPoint(x: 0, y: 20), time: 1)
        XCTAssertEqual(drag.up(2, time: 2), .take, "it had stopped")
    }

    func testDesktopsGoOneAfterAnother() {
        var drag = ButtonDragTracker()
        _ = drag.down(3, use: .desktops, at: .zero)
        XCTAssertEqual(drag.moved(3, to: CGPoint(x: -40, y: 0), time: 0), .take)
        XCTAssertEqual(drag.moved(3, to: CGPoint(x: -70, y: 5), time: 0), .go(.nextDesktop))
        XCTAssertEqual(drag.moved(3, to: CGPoint(x: -200, y: 5), time: 0), .take)
        XCTAssertEqual(drag.moved(3, to: CGPoint(x: -340, y: 5), time: 0), .go(.nextDesktop))
        XCTAssertEqual(drag.moved(3, to: CGPoint(x: -340, y: 400), time: 0), .take, "not Mission Control in the same go")
        XCTAssertEqual(drag.up(3, time: 1), .take)
        _ = drag.down(3, use: .desktops, at: .zero)
        XCTAssertEqual(drag.moved(3, to: CGPoint(x: 0, y: -80), time: 0), .go(.missionControl))
        _ = drag.up(3, time: 1)
        _ = drag.down(3, use: .desktops, at: .zero)
        XCTAssertEqual(drag.moved(3, to: CGPoint(x: 0, y: 80), time: 0), .go(.appWindows))
    }

    func testAGlideComesToRest() {
        var glide = ScrollGlide(dx: 0, dy: 2_000)
        var way = 0.0, steps = 0, last = Double.infinity
        while let step = glide.step(1.0 / 60) {
            XCTAssertLessThan(step.dy, last)
            (way, steps, last) = (way + step.dy, steps + 1, step.dy)
            if steps > 1_000 { return XCTFail("never rests") }
        }
        XCTAssertEqual(way, 2_000 * 0.32, accuracy: 20)
    }

    private func mouse(_ type: CGEventType, _ button: Int, at point: CGPoint) throws -> CGEvent {
        let event = try XCTUnwrap(CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .center))
        event.setIntegerValueField(.mouseEventButtonNumber, value: Int64(button))
        event.flags = []
        return event
    }

    func testTheTapGivesAClickBackAndKeepsADrag() async throws {
        let tap = ButtonDragTap()
        var posted: [CGEvent] = []
        tap.isAllowed = { true }
        tap.post = { posted.append($0) }
        tap.follow([2: .scroll])
        let followed = expectation(description: "on the input thread")
        AOMInputThread.shared.perform { followed.fulfill() }
        await fulfillment(of: [followed], timeout: 10)

        XCTAssertTrue(tap.takes(.otherMouseDown, try mouse(.otherMouseDown, 2, at: .zero), at: 0))
        XCTAssertTrue(tap.takes(.otherMouseUp, try mouse(.otherMouseUp, 2, at: .zero), at: 0.1))
        XCTAssertEqual(posted.map(\.type), [.otherMouseDown, .otherMouseUp])
        for event in posted { XCTAssertFalse(tap.takes(event.type, event, at: 0.2), "its own click goes through") }

        posted = []
        XCTAssertTrue(tap.takes(.otherMouseDown, try mouse(.otherMouseDown, 2, at: .zero), at: 1))
        XCTAssertTrue(tap.takes(.otherMouseDragged, try mouse(.otherMouseDragged, 2, at: CGPoint(x: 0, y: 30)), at: 1.01))
        XCTAssertTrue(tap.takes(.otherMouseUp, try mouse(.otherMouseUp, 2, at: CGPoint(x: 0, y: 30)), at: 2))
        XCTAssertEqual(posted.map(\.type), [.scrollWheel])
        XCTAssertEqual(posted.first?.getIntegerValueField(.scrollWheelEventPointDeltaAxis1), 30)

        XCTAssertFalse(tap.takes(.otherMouseDown, try mouse(.otherMouseDown, 3, at: .zero), at: 3), "a button without a use")
        let withCommand = try mouse(.otherMouseDown, 2, at: .zero)
        withCommand.flags = .maskCommand
        XCTAssertFalse(tap.takes(.otherMouseDown, withCommand, at: 4))
        tap.isAllowed = { false }
        XCTAssertFalse(tap.takes(.otherMouseDown, try mouse(.otherMouseDown, 2, at: .zero), at: 5), "automations are paused")
    }

    // MARK: A speed for each device

    func testWhatEachDeviceIsToHave() {
        func wanted(_ id: String, trackpad: Bool = false, builtIn: Bool = false, linear: Bool = false, _ speeds: [String: Double] = [:]) -> Int64? {
            PointerAcceleration.wanted(id, isTrackpad: trackpad, isBuiltIn: builtIn, linear: linear, speeds: speeds)
        }
        XCTAssertNil(wanted("1:2"), "macOS's own")
        XCTAssertEqual(wanted("1:2", ["1:2": 1.5]), 98_304)
        XCTAssertNil(wanted("1:3", ["1:2": 1.5]), "another mouse")
        XCTAssertEqual(wanted("1:2", ["1:2": 9]), 196_608)
        XCTAssertEqual(wanted("1:2", linear: true, ["1:2": 1.5]), -65_536)
        XCTAssertEqual(wanted("1:2:trackpad", trackpad: true, linear: true, ["1:2:trackpad": 1]), 65_536)
        XCTAssertNil(wanted("1:2:trackpad", trackpad: true, builtIn: true, linear: true))
    }

    // MARK: Recorded macros

    private func event(_ time: TimeInterval, _ kind: MacroRecordedEvent.Kind) -> MacroRecordedEvent { .init(time: time, kind: kind) }

    func testADragTakesThePlaceOfItsClick() {
        let from = CGPoint(x: 0.2, y: 0.2), to = CGPoint(x: 0.6, y: 0.4), target = ClickTarget(display: 1)
        var builder = MacroRecording.Builder()
        builder.add(event(0, .click(button: 0, count: 1, normalized: from, modifiers: 0, target: target)))
        builder.add(event(0.5, .drag(from: from, start: target, to: to, end: target, modifiers: 0)))
        let steps = builder.steps
        XCTAssertFalse(steps.contains { $0.actionType == .leftClick })
        let moves = steps.filter { $0.actionType == .moveMouseToPosition }
        XCTAssertEqual(moves.first?.parameters.mouseX, 0.2)
        XCTAssertEqual(moves.last?.parameters.mouseX, 0.6)
        XCTAssertEqual(moves.count, 3, "by way of the middle")
        XCTAssertEqual(steps.first?.actionType, .moveMouseToPosition)
        XCTAssertEqual(steps.last?.actionType, .stopDrag)
        XCTAssertEqual(steps.filter { $0.actionType == .startDrag }.count, 1)
        XCTAssertEqual(builder.tally, MacroRecording.Tally(drags: 1))
        XCTAssertEqual(builder.tally.line, MacroRecording.summary(steps))
    }

    func testADragHoldsItsKeys() {
        let steps = MacroRecording.dragSteps(from: .zero, start: ClickTarget(), to: CGPoint(x: 1, y: 1), end: ClickTarget(),
                                             modifiers: NSEvent.ModifierFlags([.option, .shift]).rawValue)
        XCTAssertEqual(steps.filter { $0.actionType == .modifierKeyDown }.map(\.parameters.modifierKey), ["option", "shift"])
        XCTAssertEqual(steps.suffix(2).map(\.actionType), [.modifierKeyUp, .modifierKeyUp], "let go after the button")
    }

    func testOneTurnOfTheWheelIsOneStep() {
        let place = CGPoint(x: 0.5, y: 0.5)
        var builder = MacroRecording.Builder()
        for index in 0..<5 { builder.add(event(Double(index) * 0.1, .scroll(dx: 0, dy: -20, normalized: place))) }
        builder.add(event(0.5, .scroll(dx: 0, dy: 30, normalized: place)))
        let scrolls = builder.steps.filter { $0.actionType == .scrollCustom }
        XCTAssertEqual(scrolls.map(\.parameters.scrollDirection), ["down", "up"])
        XCTAssertEqual(scrolls.map(\.parameters.scrollAmount), [100, 30])
        XCTAssertEqual(scrolls.first?.parameters.scrollDurationMs, 400)
        XCTAssertEqual(builder.steps.filter { $0.actionType == .moveMouseToPosition }.count, 1)
        XCTAssertEqual(builder.tally.line, MacroRecording.summary(builder.steps))
    }

    func testSettingsOfTheMouseAreFound() {
        for key in ["buttonDrag", "pointerEngine"] { XCTAssertNotNil(SettingKeys.special[key], key) }
    }
}
