import XCTest
@testable import AllOfMacOS

@MainActor
final class MenuBarDesignSystemTests: XCTestCase {
    func testNewIconDestinationKeepsExistingDefaultsAndAllThreeChoices() {
        XCTAssertEqual(MenuBarPrefs.newItemsDestination(nil), .shown)
        XCTAssertEqual(MenuBarPrefs.newItemsDestination("unrecognized"), .shown)
        XCTAssertEqual(MenuBarSection.allCases, [.shown, .hidden, .alwaysHidden])
        for section in MenuBarSection.allCases {
            XCTAssertEqual(MenuBarPrefs.newItemsDestination(section.rawValue), section)
        }
    }

    func testPickerAndDragUseOnePlacementGate() {
        let ready = MenuBarPlacementState(hidingOn: true, reading: false, readOnly: false)
        let disabled = MenuBarPlacementState(hidingOn: false, reading: false, readOnly: false)
        let reading = MenuBarPlacementState(hidingOn: true, reading: true, readOnly: false)
        let readOnly = MenuBarPlacementState(hidingOn: true, reading: false, readOnly: true)
        XCTAssertTrue(ready.canChangeDestination)
        XCTAssertTrue(ready.destinationHelp.contains("newly seen apps"))
        for state in [disabled, reading, readOnly] { XCTAssertFalse(state.canChangeDestination) }
        XCTAssertEqual(Set([ready, disabled, reading, readOnly].map(\.destinationHelp)).count, 4)
    }

    func testCountdownKeepsTimeVisibleAndSpeaksTheWholeTitle() {
        let now = Date(timeIntervalSinceReferenceDate: 90_000)
        let title = "Planning with the extended team"
        let reading = MenuBarMeetingCountdown(title: title, startsAt: now.addingTimeInterval(61),
                                              now: now, hasJoinLink: true)
        XCTAssertEqual(reading.minutes, 2)
        XCTAssertTrue(reading.compactTitle.hasPrefix("2m "))
        XCTAssertTrue(reading.compactTitle.hasSuffix("…"))
        XCTAssertEqual(reading.spokenTitle, "\(title), starts in 2 minutes")
        XCTAssertTrue(reading.help.hasSuffix("Click to join."))
        XCTAssertEqual(MenuBarMeetingCountdown.minutes(until: now.addingTimeInterval(0.1), now: now), 1)
    }

    func testCountdownSharesNowWithSecondaryStatusWithoutDuplicatingItsOwnItem() {
        let now = Date(timeIntervalSinceReferenceDate: 90_000)
        let reading = MenuBarMeetingCountdown(title: " \n ", startsAt: now,
                                              now: now, hasJoinLink: false)
        XCTAssertEqual(reading.compactTitle, "Now Meeting")
        XCTAssertEqual(reading.spokenTitle, "Meeting, in progress")
        XCTAssertTrue(reading.help.hasSuffix("Click to open in Calendar."))
        let input = AOMMenuBarStatus.Inputs(meetingMinutes: 0)
        XCTAssertEqual(AOMMenuBarStatus.live(input)?.text, "Now")
        XCTAssertEqual(AOMMenuBarStatus.live(input)?.spoken, "Meeting in progress")
        XCTAssertNil(AOMMenuBarStatus.live(.init(meetingMinutes: 0, meetingShownElsewhere: true)))
    }

    func testStatusItemAndCombinedPanelUseTheSameReadingsInTheSameOrder() throws {
        let memory = SystemStatus.Memory(used: 6, total: 8, pressureLevel: nil)
        let usage = try XCTUnwrap(StatsReadout.usage(.cpuAndMemory, cpu: 17.8, memory: memory))
        XCTAssertEqual(usage.text, "CPU 18% RAM 75%")
        XCTAssertEqual(usage.readings.map(\.id), [.cpu, .memory])
        XCTAssertEqual(usage.readings.map(\.value), ["18%", "75%"])
        let before: StatsReadout.Counters = ["en0": (100, 200)]
        let after: StatsReadout.Counters = ["en0": (120, 200)]
        let network = try XCTUnwrap(StatsReadout.network(from: before, to: after, elapsed: 2))
        XCTAssertEqual(network.readings.map(\.id), [.download, .upload])
        XCTAssertEqual(network.readings.map(\.value), ["10 B/s", "0 B/s"])
        XCTAssertEqual(network.text, "↓10 B/s ↑0 B/s")
    }

    func testTimedKeepAwakeUsesTheDeadlineAndDoesNotDisplaceHigherPriorityStateOrPin() throws {
        let now = Date(timeIntervalSinceReferenceDate: 90_000)
        XCTAssertNil(KeepAwakeService.remainingMinutes(until: nil, now: now))
        XCTAssertNil(KeepAwakeService.remainingMinutes(until: now, now: now))
        XCTAssertNil(KeepAwakeService.remainingMinutes(until: now.addingTimeInterval(-0.1), now: now))
        XCTAssertEqual(KeepAwakeService.remainingMinutes(until: now.addingTimeInterval(0.1), now: now), 1)
        let minutes = try XCTUnwrap(KeepAwakeService.remainingMinutes(until: now.addingTimeInterval(61), now: now))
        var input = AOMMenuBarStatus.Inputs(keepAwakeMinutesLeft: minutes)
        let awake = AOMMenuBarStatus.live(input)
        XCTAssertEqual(awake, .keepAwake(minutes: 2))
        XCTAssertEqual(awake?.spoken, "Keep Awake, 2 minutes remaining")
        XCTAssertEqual(AOMMenuBarStatus.title(live: awake, pinned: "CPU 12%"), " Awake 2m | CPU 12%")
        let needs = AOMMenuBarStatus.needs(live: awake, pinned: .none, countdowns: [now.addingTimeInterval(61)], now: now)
        XCTAssertEqual(needs.next?.timeIntervalSince(now) ?? 0, 1, accuracy: 0.11, "it moves when a whole minute is left")
        input.recordingSeconds = 61
        XCTAssertEqual(AOMMenuBarStatus.live(input), .recording(minutes: 1, paused: false))
        input.recordingSeconds = nil
        input.meetingMinutes = 7
        XCTAssertEqual(AOMMenuBarStatus.live(input), .meeting(minutes: 7))
        input.meetingShownElsewhere = true
        XCTAssertEqual(AOMMenuBarStatus.live(input), .keepAwake(minutes: 2))
        XCTAssertEqual(AOMMenuBarStatus.needs(live: nil, pinned: .none, countdowns: [], now: now), MenuBarStatusClock.Needs(),
                       "hide the status to use no timer")
    }

    func testPanelDraftVisibilityDoesNotReplaceWorkspaceAndRestoresOrder() {
        let original = ["capture", "clipboard", "shortcuts"]
        XCTAssertNil(AOMPanelDraftOps.including("clipboard", false, in: nil))
        let hidden = AOMPanelDraftOps.including("clipboard", false, in: original)
        XCTAssertEqual(hidden, ["capture", "shortcuts"])
        XCTAssertEqual(AOMPanelDraftOps.including("clipboard", true, in: hidden, restoring: 1), original)
        XCTAssertEqual(AOMPanelDraftOps.including("capture", true, in: original), original)
    }

    func testPanelPreviewOnlyReordersExactIdentitiesFromThisDraft() throws {
        let editor = UUID()
        let original = ["capture", "clipboard", "shortcuts"]
        let valid = AOMPanelDraftOps.dragValue("capture", editor: editor)
        let wrongEditor = AOMPanelDraftOps.dragValue("capture", editor: UUID())
        XCTAssertNil(AOMPanelDraftOps.reorder([wrongEditor], editor: editor, onto: "shortcuts", in: original))
        XCTAssertNil(AOMPanelDraftOps.reorder([valid], editor: editor, onto: "other", in: original))
        XCTAssertNil(AOMPanelDraftOps.reorder([valid], editor: editor, onto: "shortcuts", in: nil))
        XCTAssertNil(AOMPanelDraftOps.reorder([valid], editor: editor, onto: "shortcuts", in: ["capture", "shortcuts", "capture"]))
        let moved = try XCTUnwrap(AOMPanelDraftOps.reorder([valid], editor: editor, onto: "shortcuts", in: original))
        XCTAssertEqual(moved.id, "capture")
        XCTAssertEqual(moved.order, ["clipboard", "shortcuts", "capture"])
    }
}
