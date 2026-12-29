import XCTest
import AOMCore
@testable import AllOfMacOS

/// Value-only fixtures: do not touch hardware, AX, preferences or a live mixer.
@MainActor
final class LiveControlWorkbenchTests: XCTestCase {
    private func app(_ pid: Int32, _ bundle: String, playing: Bool = false) -> AppAudioState {
        AppAudioState(pid: pid, name: bundle, bundleID: bundle, gain: 1,
                      muted: false, tapped: false, isPlaying: playing)
    }

    func testMixerPartitionsOnceAndPreservesFavoritesAndPlayingOrder() {
        let apps = [app(1, "Z"), app(2, "Live", playing: true), app(3, "Secret", playing: true),
                    app(4, "B"), app(5, "A"), app(6, "Favorite"), app(7, "Favorite")]
        var classified: [Int32] = []
        let grouped = AudioMixerListing(apps: apps, favorites: ["Favorite", "Z", "Z", "Absent"],
                                        hidden: ["Secret"], showAll: true, query: "") { entry in
            classified.append(entry.pid)
            return entry.isPlaying || entry.name == "A"
        }
        XCTAssertEqual(classified, [2, 4, 5, 7], "Do not re-evaluate activity for each UI surface")
        XCTAssertEqual(grouped.favorites.map(\.pid), [6, 1])
        XCTAssertEqual(grouped.active.map(\.pid), [2, 5])
        XCTAssertEqual(grouped.other.map(\.pid), [4, 7])
        XCTAssertEqual(grouped.hidden.map(\.pid), [3])
        XCTAssertEqual(grouped.all.map(\.pid), [6, 1, 2, 5, 4, 7, 3])
        XCTAssertEqual(grouped.count, apps.count)
    }

    func testSearchIncludesHiddenAndSilentAppsExactlyOnce() {
        let apps = [app(1, "Quiet"), app(2, "Quiet Music"), app(3, "Music", playing: true)]
        for showAll in [false, true] {
            let match = AudioMixerListing(apps: apps, favorites: [], hidden: ["Quiet"],
                                          showAll: showAll, query: "  QUIET\n", isActive: { $0.isPlaying })
            XCTAssertEqual(match.all.map(\.pid), [1, 2])
            XCTAssertTrue(match.hidden.isEmpty)
        }
        let unfiltered = AudioMixerListing(apps: apps, favorites: [], hidden: ["Quiet"],
                                           showAll: false, query: " \n", isActive: { $0.isPlaying })
        XCTAssertEqual(unfiltered.all.map(\.pid), [3])
    }

    func testActiveProcessIsNotOfferedAgainAsSilent() {
        let apps = [app(1, "Quiet"), app(1, "Quiet", playing: true)]
        let listing = AudioMixerListing(apps: apps, favorites: [], hidden: [], showAll: true,
                                        query: "", isActive: { $0.isPlaying })
        XCTAssertEqual(listing.count, 1)
        XCTAssertTrue(listing.other.isEmpty)
        XCTAssertEqual(listing.active.first?.isPlaying, true)
    }

    func testEffectsSearchUsesEveryTermInOneDeviceGroup() {
        XCTAssertEqual(AudioDeviceGroup.matching(" \n "), AudioDeviceGroup.allCases)
        XCTAssertEqual(AudioDeviceGroup.matching("mic MUTE"), [.mic])
        XCTAssertEqual(AudioDeviceGroup.matching("마이크 음소거"), [.mic])
        XCTAssertEqual(AudioDeviceGroup.matching("헤드폰 이퀄라이저"), [.headphones])
        XCTAssertEqual(AudioDeviceGroup.matching("EQ"), [.output, .headphones])
        XCTAssertEqual(AudioDeviceGroup.matching("audio unit"), [.effects])
        XCTAssertTrue(AudioDeviceGroup.matching("airplay microphone").isEmpty)
        XCTAssertTrue(AudioDeviceGroup.matching("play key").isEmpty)
        XCTAssertTrue(AudioDeviceGroup.matching("재생 키").isEmpty)
        XCTAssertTrue(AudioDeviceGroup.matching("itunes").isEmpty)
        XCTAssertEqual(AudioDeviceGroup.matching("volume limit"), [.quiet])
        XCTAssertEqual(AudioDeviceGroup.matching("음악 줄이기"), [.quiet])
    }

    func testOutputLabelsKeepUIDOrderWithoutRenamingDisconnectedDevices() {
        let devices = ["z", "a", "e", "m"].enumerated().map { index, uid in
            AudioOutputDevice(id: UInt32(index + 1), uid: uid, name: "Display")
        }
        let directory = AudioWorkspaceDirectory(devices: devices)
        XCTAssertEqual(devices.map(directory.name), ["4. Display", "1. Display", "2. Display", "3. Display"])
        XCTAssertEqual(directory.name(AudioOutputDevice(id: 55, uid: "gone", name: "Display")), "Display")
    }

    private func icon(_ ordinal: Int, _ section: MenuBarSection) -> MenuBarLayoutItem {
        let item = AOMMenuShelfItem(pid: 8000, ownerBundleID: "test.aom.live", ownerName: "Player",
                                    title: "Output", axIdentifier: "test-\(ordinal)", ordinal: ordinal)
        return MenuBarLayoutItem(item: item, section: section)
    }

    func testMenuSearchScopesDoNotReorderOrRetarget() {
        let hits = [icon(3, .hidden), icon(4, .shown), icon(2, .hidden)]
        let all = MenuBarIconResults(matches: hits, section: nil)
        XCTAssertEqual(all.visible, hits)
        let filtered = MenuBarIconResults(matches: hits, section: .hidden)
        XCTAssertEqual(filtered.visible, [hits[0], hits[2]])
        XCTAssertEqual(filtered.scopes.map { $0.count ?? -1 }, [3, 1, 2, 0])
        let missing = MenuBarIconResults(matches: hits, section: .alwaysHidden)
        XCTAssertNil(missing.visible.first, "Return cannot select the first matching icon from a different section")
        XCTAssertEqual(missing.count, 3)
    }

    func testOneIndexPreservesEveryIconPositionAndLockDescription() {
        var locked = icon(0, .shown)
        locked.lockedReason = "Test"
        let lanes: [MenuBarSection: [MenuBarLayoutItem]] = [
            .shown: [locked, icon(1, .shown)], .hidden: [icon(2, .hidden)], .alwaysHidden: []
        ]
        let index = MenuBarMap.accessibilityIndex(lanes, review: nil)
        XCTAssertEqual(index.count, 3)
        for entry in lanes.values.flatMap({ $0 }) {
            XCTAssertEqual(index[entry.id], MenuBarMap.accessibilityName(entry, in: lanes))
        }
        XCTAssertTrue(index[locked.id]?.contains("1 of 2, locked") == true)
    }
}
