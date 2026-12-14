import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 7.46: the mouse's Back. The UGREEN side buttons send ⌃← / ⌃→, AOM turned
/// them into ⌘[ / ⌘] every time (the statistics show every press run), yet
/// nothing went back: the keys were refused whenever any app held Secure
/// Event Input, and they went to the front app instead of the window under
/// the pointer.
@MainActor
final class AOM746MouseBackTests: XCTestCase, AOMSourceReading {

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

}
