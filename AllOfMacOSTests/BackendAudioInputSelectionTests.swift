import AudioToolbox
import CoreAudio
@testable import AllOfMacOS
import XCTest

final class BackendAudioInputSelectionTests: XCTestCase {
    func testInputDiscoveryCannotDisplaceANewerDefaultChoice() {
        let old = AudioOutputTarget(id: 1, uid: "old")!, user = AudioOutputTarget(id: 2, uid: "user")!
        let wanted = AudioOutputDevice(id: 3, uid: "wanted", name: "Wanted")
        var origin = AudioOutputOrigin.selected(old), writes = [AudioDeviceID]()
        let result = AudioOutputService.applyInputSelection(uid: wanted.uid, current: { origin }, discover: {
            origin = .selected(user)
            return [wanted]
        }, lookup: { _ in wanted.uid }, write: { writes.append($0); return true })
        XCTAssertFalse(result)
        XCTAssertTrue(writes.isEmpty)
    }

    func testInputWithNoDefaultIsDifferentFromUnknownOrReusedHandle() {
        let wanted = AudioOutputDevice(id: 3, uid: "wanted", name: "Wanted")
        var writes = [AudioDeviceID]()
        func attempt(origin: AudioOutputOrigin?, uid: String?) -> Bool {
            AudioOutputService.applyInputSelection(uid: wanted.uid, current: { origin },
                discover: { [wanted] }, lookup: { _ in uid }, write: { writes.append($0); return true })
        }
        XCTAssertFalse(attempt(origin: nil, uid: wanted.uid))
        XCTAssertFalse(attempt(origin: .noneSelected, uid: "recycled"))
        XCTAssertTrue(attempt(origin: .noneSelected, uid: wanted.uid))
        XCTAssertEqual(writes, [wanted.id])
    }

    @MainActor
    func testOutputObserverCoversVirtualMasterReadbackButInputDoesNotUseIt() {
        let output = AudioLevelListener.levelProperties(.output)
        let input = AudioLevelListener.levelProperties(.input)
        XCTAssertTrue(output.contains {
            $0.mSelector == kAudioHardwareServiceDeviceProperty_VirtualMainVolume &&
                $0.mScope == kAudioDevicePropertyScopeOutput && $0.mElement == kAudioObjectPropertyElementMain
        })
        XCTAssertFalse(input.contains { $0.mSelector == kAudioHardwareServiceDeviceProperty_VirtualMainVolume })
        XCTAssertTrue(input.allSatisfy { $0.mScope == kAudioDevicePropertyScopeInput })
    }
}
