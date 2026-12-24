import CoreAudio
import XCTest
@testable import AllOfMacOS

/// 9.4: a sound listener that is taken away hears nothing more. Swift hands
/// CoreAudio a new block each time it is asked to, so taking one away by its
/// closure could leave it.
final class AOM94ListenerTests: XCTestCase {
    private var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyPowerHint, mScope: kAudioObjectPropertyScopeGlobal,
                                                     mElement: kAudioObjectPropertyElementMain)
    private let system = AudioObjectID(kAudioObjectSystemObject)
    private var isSaving = false

    /// Something only this process hears about.
    private func change() {
        isSaving.toggle()
        var hint = (isSaving ? AudioHardwarePowerHint.favorSavingPower : .none).rawValue
        XCTAssertEqual(AudioObjectSetPropertyData(system, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &hint), noErr)
        let settled = expectation(description: "told")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { settled.fulfill() }
        wait(for: [settled], timeout: 5)
    }

    func testAListenerThatWasRemovedIsQuiet() throws {
        var heard = 0
        let block: AudioObjectPropertyListenerBlock = { _, _ in heard += 1 }
        XCTAssertEqual(AudioObjectAddPropertyListenerBlock(system, &address, .main, block), noErr)
        change()
        try XCTSkipIf(heard == 0, "This Mac tells nobody about the hint")
        let before = heard
        let status = AudioObjectRemovePropertyListenerBlock(system, &address, .main, block)
        change()
        print("PROBE listener heard \(before) then \(heard), removing said \(status)")
        XCTAssertEqual(heard, before, "It still hears after it was removed")
    }
}
