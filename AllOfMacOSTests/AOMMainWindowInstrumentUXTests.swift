import AOMCore
import XCTest
@testable import AllOfMacOS

/// Pure presentation decisions only. CI runs these without changing audio,
/// system settings, permissions, hardware or any stored choices.
@MainActor
final class AOMMainWindowInstrumentUXTests: XCTestCase {
    func testFreshAudioDeskUsesListAndEveryStoredLayoutWins() {
        XCTAssertEqual(AudioMixerLayout.initial(saved: "", prefersChannels: false), .rows)
        for layout in AudioMixerLayout.allCases {
            XCTAssertEqual(AudioMixerLayout.initial(saved: layout.rawValue, prefersChannels: false), layout)
            XCTAssertEqual(AudioMixerLayout.initial(saved: layout.rawValue, prefersChannels: true), layout)
        }
        XCTAssertEqual(AudioMixerLayout.initial(saved: "", prefersChannels: true), .channels)
    }

    func testEveryDeviceSettingBelongsToOneVisibleTaskAndSearchCrossesTasks() {
        let groups = AudioDeviceArea.allCases.flatMap(\.groups)
        XCTAssertEqual(groups.count, Set(groups).count)
        XCTAssertEqual(Set(groups), Set(AudioDeviceGroup.allCases))
        XCTAssertEqual(AudioDeviceArea.system.visibleGroups(matching: " \n  "), [.input, .alerts])
        XCTAssertEqual(AudioDeviceArea.system.visibleGroups(matching: "audio unit"), [.effects])
        XCTAssertEqual(AudioDeviceArea.advanced.visibleGroups(matching: "마이크 음소거"), [.mic])
        XCTAssertEqual(AudioDeviceArea.microphone.visibleGroups(matching: "EQ"), [.output, .headphones])
        XCTAssertTrue(AudioDeviceArea.sound.visibleGroups(matching: "not a device setting 222").isEmpty)
    }

    func testHeadphoneCurveUsesConfirmedPlayingRouteNotDefaultPicker() {
        func app(_ pid: Int32, _ state: AppAudioState.Processing, playing: Bool = true, muted: Bool = false) -> AppAudioState {
            AppAudioState(pid: pid, name: "Sample", bundleID: "sample.\(pid)", gain: 1, muted: muted,
                          tapped: true, isPlaying: playing, processing: state)
        }
        let uid = "headphones"
        func status(_ apps: [AppAudioState], mixing: Bool = true) -> String {
            HeadphoneEQCard.confirmedStatus(curve: "Curve", output: "Headphones", uid: uid, mixing: mixing, apps: apps)
        }
        XCTAssertTrue(status([]).contains("waiting"))
        XCTAssertTrue(status([app(1, .applied("speakers"))]).contains("waiting"))
        XCTAssertTrue(status([app(1, .applied(uid), playing: false)]).contains("waiting"))
        XCTAssertTrue(status([app(1, .applied(uid), muted: true)]).contains("waiting"))
        XCTAssertTrue(status([app(1, .native)]).contains("waiting"))
        XCTAssertTrue(status([app(1, .overloaded(uid))]).contains("may crackle"))
        XCTAssertTrue(status([app(1, .applied(uid))]).contains("one playing app"))
        XCTAssertTrue(status([app(1, .applied(uid)), app(2, .applied(uid))]).contains("2 playing apps"))
        XCTAssertTrue(status([app(1, .applied(uid))], mixing: false).contains("mixing is off"))
    }

    func testSystemToolsLandingModeKeepsGlobalSearchAndExplicitDestinations() {
        XCTAssertEqual(SystemToolsLandingMode.resolve(searching: false, category: nil, part: nil, fullCatalog: false), .overview)
        XCTAssertEqual(SystemToolsLandingMode.resolve(searching: false, category: nil, part: nil, fullCatalog: true), .catalog)
        XCTAssertEqual(SystemToolsLandingMode.resolve(searching: false, category: .power, part: nil, fullCatalog: false), .category)
        XCTAssertEqual(SystemToolsLandingMode.resolve(searching: false, category: nil, part: .disk, fullCatalog: true), .part)
        for catalog in [false, true] {
            XCTAssertEqual(SystemToolsLandingMode.resolve(searching: true, category: .network, part: .disk, fullCatalog: catalog), .search)
        }
    }
}
