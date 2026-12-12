import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 7.46: the mouse's Back. The UGREEN side buttons send ⌃← / ⌃→, AOM turned
/// them into ⌘[ / ⌘] every time (the statistics show every press run), yet
/// nothing went back: the keys were refused whenever any app held Secure
/// Event Input, and they went to the front app instead of the window under
/// the pointer.
@MainActor
final class AOM746MouseBackTests: XCTestCase {
    private func source(_ path: String) throws -> String {
        try String(contentsOf: AOMSourceTree.repository.appendingPathComponent(path), encoding: .utf8)
    }

    func testBackIsNotRefusedWhileAnotherAppHoldsSecureInput() throws {
        let executor = try source("AllOfMacOS/Services/ActionExecutor.swift")
        let navigation = executor.components(separatedBy: "private static func sendNavigationShortcut(")[1]
            .components(separatedBy: "@discardableResult")[0]
        XCTAssertFalse(navigation.contains("IsSecureEventInputEnabled"),
                       "Secure Input is global: a password field anywhere silenced the side button")
        XCTAssertTrue(navigation.contains("PointerNavigationTarget.resolve(at: point, expected: owner)"))
        XCTAssertTrue(navigation.contains("PointerNavigationTarget.bringForward(target)"))
    }

    func testAPointerDeviceIsTheReceiverOrAMouseThatIsNotAKeyboard() {
        XCTAssertTrue(PointerKeyOrigin.isPointerDevice(vendor: 0x2b89, product: 0x0912, hasMouse: false, hasKeyboard: true),
                      "UGREEN's receiver shows only vendor and keyboard collections")
        XCTAssertTrue(PointerKeyOrigin.isPointerDevice(vendor: 0x046d, product: 0xc08b, hasMouse: true, hasKeyboard: false))
        XCTAssertFalse(PointerKeyOrigin.isPointerDevice(vendor: 0x046d, product: 0xb342, hasMouse: false, hasKeyboard: true),
                       "a keyboard's own keys are never the mouse's")
        XCTAssertFalse(PointerKeyOrigin.isPointerDevice(vendor: 0x046d, product: 0x4024, hasMouse: true, hasKeyboard: true),
                       "a keyboard with a touchpad keeps its keys")
    }

    func testAPressCountsAsTheMouseOnlyNearItsOwnKey() {
        let origin = PointerKeyOrigin()
        var clock: TimeInterval = 100
        origin.now = { clock }
        XCTAssertFalse(origin.pressed(keyCode: 123, near: 100), "nothing seen yet")
        origin.record(usage: 0x50) // ←
        XCTAssertTrue(origin.pressed(keyCode: 123, near: 100.05))
        XCTAssertFalse(origin.pressed(keyCode: 124, near: 100.05), "→ was not pressed by the mouse")
        XCTAssertFalse(origin.pressed(keyCode: 123, near: 101), "a later keyboard ⌃← is the keyboard's")
        clock = 200
        origin.record(usage: 0x04)
        XCTAssertTrue(origin.pressed(keyCode: 0, near: 200.1), "an unmapped key matches any recent mouse key")
        XCTAssertEqual(PointerKeyOrigin.usage(forKeyCode: 124), 0x4F)
        XCTAssertEqual(PointerKeyOrigin.usage(forKeyCode: 33), 0x2F)
    }

    func testThePointerLooksThroughOverlaysAndStopsAtAOM() {
        XCTAssertEqual(PointerNavigationTarget.decide(layer: 0, isOwn: false), true)
        XCTAssertNil(PointerNavigationTarget.decide(layer: 25, isOwn: false), "menu bar, Dock and overlays are looked through")
        XCTAssertEqual(PointerNavigationTarget.decide(layer: 3, isOwn: true), false, "a pin or AOM's own window: the front app keeps it")
        XCTAssertNil(PointerNavigationTarget.decide(layer: 1000, isOwn: true))
    }

    func testMouseRunsCarryTheirOrigin() throws {
        let keyboard = try source("AllOfMacOS/Services/KeyboardMonitor.swift")
        XCTAssertTrue(keyboard.contains("PointerKeyOrigin.shared.pressed(keyCode: keyCode, near: $0)"))
        XCTAssertTrue(keyboard.contains("for trigger in singles { self.fire(trigger, keyCode: keyCode, pressedAt: pressedAt) }"),
                      "the single press held for a double press keeps its origin")
        XCTAssertTrue(keyboard.contains("PointerKeyOrigin.shared.setActive("))
        let mouse = try source("AllOfMacOS/Services/MouseButtonMonitor.swift")
        XCTAssertTrue(mouse.contains("isHeld: held, pointerOrigin: true)"))
        let assist = try source("AllOfMacOS/Services/MouseNavigationAssist.swift")
        XCTAssertFalse(assist.contains("IsSecureEventInputEnabled"))
    }
}
