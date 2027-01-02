@testable import AOMCore
import Carbon.HIToolbox
import XCTest

final class BackendHotKeyEventIdentityTests: XCTestCase {
    func testFailedReplacementKeepsOldCallbackButSuccessfulOneRetiresIt() throws {
        var issuer = HotKeyEventIdentity()
        var launcher = LauncherHotKeyBinding<UInt32>()
        var quickEntry = QuickEntryHotKeyBinding<UInt32>()
        func changeLauncher(_ key: AOMLauncherShortcut, refused: Bool = false) throws {
            let candidate = try XCTUnwrap(issuer.issue())
            _ = launcher.apply(key, checkCommandSpace: { noErr }, register: { _, _, _ in
                refused ? (OSStatus(eventHotKeyExistsErr), nil) : (noErr, candidate)
            }, unregister: { _ in }, remember: { _ in })
        }
        func route(_ event: UInt32) -> HotKeyEventIdentity.Route? {
            HotKeyEventIdentity.route(event, launcher: launcher.registeredToken, quickEntry: quickEntry.registeredToken)
        }
        try changeLauncher(.optionSpace)
        let old = try XCTUnwrap(launcher.registeredToken)
        let quick = try XCTUnwrap(issuer.issue())
        _ = quickEntry.apply(.controlOptionN, register: { _, _ in (noErr, quick) },
                             unregister: { _ in }, remember: { _ in })
        XCTAssertEqual(route(old), .launcher)
        XCTAssertEqual(route(quick), .quickEntry)
        try changeLauncher(.commandShiftSpace, refused: true)
        XCTAssertEqual(route(old), .launcher, "failed replacement preserves active callback")
        try changeLauncher(.commandShiftSpace)
        let replacement = try XCTUnwrap(launcher.registeredToken)
        XCTAssertNotEqual(old, replacement)
        XCTAssertNil(route(old))
        XCTAssertEqual(route(replacement), .launcher)
        XCTAssertEqual(route(quick), .quickEntry)
        try changeLauncher(.off)
        XCTAssertNil(route(replacement))
    }

    func testStopAndRestartDoNotReuseAQueuedEventNumber() throws {
        var issuer = HotKeyEventIdentity()
        var binding = QuickEntryHotKeyBinding<UInt32>()
        let old = try XCTUnwrap(issuer.issue())
        _ = binding.apply(.controlOptionJ, register: { _, _ in (noErr, old) },
                          unregister: { _ in }, remember: { _ in })
        binding.stop(unregister: { _ in })
        XCTAssertNil(HotKeyEventIdentity.route(old, launcher: nil, quickEntry: binding.registeredToken))
        let next = try XCTUnwrap(issuer.issue())
        _ = binding.apply(.controlOptionJ, register: { _, _ in (noErr, next) },
                          unregister: { _ in }, remember: { _ in })
        XCTAssertNil(HotKeyEventIdentity.route(old, launcher: nil, quickEntry: binding.registeredToken))
        XCTAssertEqual(HotKeyEventIdentity.route(next, launcher: nil, quickEntry: binding.registeredToken), .quickEntry)
    }
}
