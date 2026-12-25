import CoreAudio
import XCTest
@testable import AllOfMacOS

/// 9.4: a sound listener that is taken away hears nothing more. Taking away a
/// closure by `AudioObjectRemovePropertyListenerBlock` left it: this check, with
/// a closure, heard twice.
final class AOM94ListenerTests: XCTestCase {
    private let address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyPowerHint, mScope: kAudioObjectPropertyScopeGlobal,
                                                     mElement: kAudioObjectPropertyElementMain)
    private let system = AudioObjectID(kAudioObjectSystemObject)
    private var isSaving = false

    /// Something only this process hears about.
    private func change() {
        isSaving.toggle()
        var hint = (isSaving ? AudioHardwarePowerHint.favorSavingPower : .none).rawValue
        var address = address
        XCTAssertEqual(AudioObjectSetPropertyData(system, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &hint), noErr)
        let settled = expectation(description: "told")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { settled.fulfill() }
        wait(for: [settled], timeout: 5)
    }

    func testAListenerThatWasRemovedIsQuiet() throws {
        var heard = 0
        let listener = try XCTUnwrap(AOMPropertyListener(system, address) { heard += 1 })
        change()
        try XCTSkipIf(heard == 0, "This Mac tells nobody about the hint")
        let before = heard
        listener.remove()
        change()
        XCTAssertEqual(heard, before, "It still hears after it was removed")
    }

    func testLettingGoIsEnough() throws {
        var heard = 0
        var listener = AOMPropertyListener(system, address) { heard += 1 }
        XCTAssertNotNil(listener)
        listener = nil
        change()
        XCTAssertEqual(heard, 0)
        XCTAssertNil(AOMPropertyListener(AudioObjectID(kAudioObjectUnknown), address) {}, "Nothing to listen to")
    }

    /// Nobody goes back to the call that takes nothing away.
    func testNoListenerGoesByItsClosure() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("AllOfMacOS")
        let files = try XCTUnwrap(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil))
        var found: [String] = []
        for case let file as URL in files where file.pathExtension == "swift" {
            if try String(contentsOf: file, encoding: .utf8).contains(#/PropertyListenerBlock\(/#) { found.append(file.lastPathComponent) }
        }
        XCTAssertEqual(found, [])
    }
}
