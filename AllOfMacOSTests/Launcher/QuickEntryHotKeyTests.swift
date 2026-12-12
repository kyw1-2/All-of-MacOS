import AppKit
import Carbon.HIToolbox
import XCTest
@testable import AOMCore

/// A fake registrar, not a system-wide key or the owner's preferences.
final class QuickEntryHotKeyTests: XCTestCase {
    func testRefusalAndRetryPreserveThePreviousBindingUntilCommit() {
        var binding = QuickEntryHotKeyBinding<String>()
        var events: [String] = []
        let taken = OSStatus(eventHotKeyExistsErr)
        func apply(_ key: QuickEntryShortcut, fail: Bool = false) -> GlobalHotKeyManager.Status {
            binding.apply(key, register: { code, flags in
                XCTAssertEqual(code, key.keyCode)
                XCTAssertEqual(flags, key.carbonModifiers)
                events.append("register \(key.rawValue)")
                return fail ? (taken, nil) : (noErr, key.rawValue)
            }, unregister: { events.append("release \($0)") }, remember: { events.append("save \($0.rawValue)") })
        }
        XCTAssertEqual(apply(.controlOptionN), .active)
        XCTAssertEqual(binding.registeredShortcut, .controlOptionN)
        XCTAssertEqual(events, ["register controlOptionN", "save controlOptionN"])
        events.removeAll()
        XCTAssertEqual(apply(.controlOptionJ, fail: true), .failed(taken))
        XCTAssertEqual(apply(.controlOptionN), .active)
        XCTAssertEqual(events, ["register controlOptionJ"])
        XCTAssertEqual(binding.registeredShortcut, .controlOptionN)
        events.removeAll()
        XCTAssertEqual(apply(.controlOptionJ), .active)
        XCTAssertEqual(events, ["register controlOptionJ", "release controlOptionN", "save controlOptionJ"])
        XCTAssertEqual(binding.registeredShortcut, .controlOptionJ)
        events.removeAll()
        XCTAssertEqual(apply(.off), .off)
        XCTAssertEqual(events, ["release controlOptionJ", "save off"])
        XCTAssertNil(binding.registeredShortcut)
    }

    func testStartupFailureOrMissingTokenNeverAdvertisesAKey() {
        var binding = QuickEntryHotKeyBinding<Int>()
        let taken = OSStatus(eventHotKeyExistsErr)
        for result in [taken, noErr] {
            let status = binding.apply(.optionShiftSpace, register: { _, _ in (result, nil) },
                                       unregister: { _ in XCTFail("There is no token to remove") },
                                       remember: { _ in XCTFail("Failed attempts must not change defaults") })
            XCTAssertEqual(status, .failed(result == noErr ? OSStatus(paramErr) : result))
            XCTAssertNil(binding.registeredShortcut)
        }
    }
}
