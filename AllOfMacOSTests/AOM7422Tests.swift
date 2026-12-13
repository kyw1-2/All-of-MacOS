import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 7.42.2: the 7.42.1 menu bar and shortcuts report — what runs beside AOM's
/// icon, a panel whose order shows (options in place, Stop and Save first,
/// two named footer actions), and keys that do what the screen shows.
@MainActor
final class AOM7422Tests: XCTestCase {
    private func source(_ path: String) throws -> String {
        try String(contentsOf: AOMSourceTree.repository.appendingPathComponent(path), encoding: .utf8)
    }

    // MARK: Decision 2 — one running state and one chosen value

    func testIdleTheIconStandsAlone() {
        XCTAssertNil(AOMMenuBarStatus.live(.init()))
        XCTAssertEqual(AOMMenuBarStatus.title(live: nil, pinned: nil), "")
    }

    func testRecordingWinsThenMicThenPauseThenMeetingThenFocus() {
        var inputs = AOMMenuBarStatus.Inputs(recordingSeconds: 272, micMuted: true, triggersPaused: true,
                                             meetingMinutes: 12, focusMinutes: 18)
        XCTAssertEqual(AOMMenuBarStatus.live(inputs), .recording(minutes: 4, paused: false))
        XCTAssertEqual(AOMMenuBarStatus.live(inputs)?.text, "REC 04m")
        inputs.recordingSeconds = nil
        XCTAssertEqual(AOMMenuBarStatus.live(inputs), .micMuted)
        inputs.micMuted = false
        XCTAssertEqual(AOMMenuBarStatus.live(inputs), .triggersPaused)
        inputs.triggersPaused = false
        XCTAssertEqual(AOMMenuBarStatus.live(inputs), .meeting(minutes: 12))
        inputs.meetingMinutes = nil
        XCTAssertEqual(AOMMenuBarStatus.live(inputs)?.text, "18m")
    }

    func testAStateWithItsOwnIconIsNotRepeated() {
        let inputs = AOMMenuBarStatus.Inputs(micMuted: true, micShownElsewhere: true,
                                             meetingMinutes: 12, meetingShownElsewhere: true,
                                             focusMinutes: 18, focusShownElsewhere: false)
        XCTAssertEqual(AOMMenuBarStatus.live(inputs), .focus(minutes: 18, paused: false),
                       "the muted-mic icon and the meeting countdown are already in the menu bar")
        var focusOwn = inputs
        focusOwn.focusShownElsewhere = true
        XCTAssertNil(AOMMenuBarStatus.live(focusOwn))
    }

    func testThePinnedValueFollowsWhatRuns() {
        XCTAssertEqual(AOMMenuBarStatus.title(live: .recording(minutes: 4, paused: false), pinned: "3°"), " REC 04m | 3°")
        XCTAssertEqual(AOMMenuBarStatus.title(live: nil, pinned: "3°"), " 3°")
        XCTAssertEqual(AOMMenuBarStatus.title(live: .focus(minutes: 18, paused: false), pinned: nil), " 18m")
        XCTAssertEqual(AOMMenuBarStatus.Live.recording(minutes: 4, paused: true).text, "REC ❚❚ 04m", "paused is a mark and a word")
    }

    func testNothingPollsWhileIdle() {
        XCTAssertFalse(AOMMenuBarStatus.needsTimer(live: nil, pinned: .none))
        XCTAssertFalse(AOMMenuBarStatus.needsTimer(live: nil, pinned: .weather), "the weather posts its own changes")
        XCTAssertFalse(AOMMenuBarStatus.needsTimer(live: .micMuted, pinned: .none))
        XCTAssertTrue(AOMMenuBarStatus.needsTimer(live: .focus(minutes: 3, paused: false), pinned: .none))
        XCTAssertTrue(AOMMenuBarStatus.needsTimer(live: nil, pinned: .battery))
        let delegate = try? source("AllOfMacOS/App/AppDelegate.swift")
        XCTAssertTrue(delegate?.contains("let title = AOMMenuBarStatus.title(live: live, pinned: pinnedText)") == true)
    }

    // MARK: Decision 1 — the panel's order

    func testThePanelsOptionsOpenInPlaceAtTheBodysHeight() throws {
        let panel = try source("AllOfMacOS/Views/MenuBar/AOMMenuBarCraftPanel.swift")
        XCTAssertTrue(panel.contains("optionsDetail(tile, commands).frame(height: bodyHeight, alignment: .top)"))
        XCTAssertFalse(panel.contains("tileMenu(tile, commands)"), "the choices no longer slide in under the rows")
        XCTAssertTrue(panel.contains("Text(\"↑ ↓ Select    ↩ Run    ← Back\")"))
    }

    func testTheFooterNamesTwoThings() throws {
        let panel = try source("AllOfMacOS/Views/MenuBar/AOMMenuBarCraftPanel.swift")
        let footer = panel.components(separatedBy: "private var footer: some View {")[1]
            .components(separatedBy: "// MARK: Tiles")[0]
        XCTAssertTrue(footer.contains("Label(\"Open All of MacOS\""))
        XCTAssertTrue(footer.contains("Text(\"All Commands\")"))
        XCTAssertFalse(footer.contains("Menu(\"More\")"), "the pinned actions past the row open from the row")
        XCTAssertFalse(footer.contains("Customize This Panel"), "in the header's …")
        XCTAssertTrue(panel.contains("Button(\"Customize This Panel…\", action: onEditMenu)"))
        XCTAssertTrue(panel.contains(".accessibilityLabel(quickExpanded ? \"Show fewer actions\" : \"More actions\")"))
    }

    func testRecordingLeadsWithStopAndSave() throws {
        let host = try source("AllOfMacOS/Views/AOMMenuBarPanel.swift")
        let sessions = host.components(separatedBy: "private var liveSessions")[1].components(separatedBy: "private var tiles")[0]
        let rec = try XCTUnwrap(sessions.range(of: "id: \"rec\""))
        let mic = try XCTUnwrap(sessions.range(of: "id: \"mic\""))
        let focus = try XCTUnwrap(sessions.range(of: "id: \"focus\""))
        XCTAssertLessThan(rec.lowerBound, mic.lowerBound)
        XCTAssertLessThan(mic.lowerBound, focus.lowerBound, "the menu bar's order")
        XCTAssertTrue(sessions.contains("stopLabel: \"Stop and Save\""))
        let panel = try source("AllOfMacOS/Views/MenuBar/AOMMenuBarCraftPanel.swift")
        let squashed = panel.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        XCTAssertTrue(squashed.contains("if index == 0 { Button(session.stopLabel, action: session.onStop) .buttonStyle(.borderedProminent)"))
    }

    func testTheHeaderSaysWhenGesturesArePaused() {
        XCTAssertEqual(AOMMenuBarCraftPanel.stateText(engineOn: true, triggersPaused: false), "Running")
        XCTAssertEqual(AOMMenuBarCraftPanel.stateText(engineOn: true, triggersPaused: true), "Running · gestures paused")
        XCTAssertEqual(AOMMenuBarCraftPanel.stateText(engineOn: false, triggersPaused: true), "Paused")
    }

    func testAnActionTileIsNotDrawnAsAnOffSwitch() throws {
        let panel = try source("AllOfMacOS/Views/MenuBar/AOMMenuBarCraftPanel.swift")
        // 7.54: an action (Capture) has no on or off, so its badge is never filled.
        XCTAssertTrue(panel.contains("let on = tile.onToggle != nil && tile.isOn"))
        XCTAssertEqual(AOMMenuBarCraftPanel.shelfText(0), "Empty")
        XCTAssertEqual(AOMMenuBarCraftPanel.shelfText(3), "3 items")
    }

    // MARK: Decision 3 — keys that do what the screen shows

    func testReturnWithNothingFoundSearchesTheLauncher() throws {
        let panel = try source("AllOfMacOS/Views/MenuBar/AOMMenuBarCraftPanel.swift")
        XCTAssertTrue(panel.contains("guard !list.isEmpty else { onOpenLauncher(trimmedQuery); return }"), "N01")
        XCTAssertTrue(panel.contains("Button { onOpenLauncher(trimmedQuery) } label: {\n                HStack(spacing: 4) {"),
                      "N03: the Launcher button carries what is typed")
        XCTAssertTrue(panel.contains("AOMCraftKeycap(text: \"⌘K\")"), "N03: the key that works here")
        XCTAssertFalse(panel.contains("if let launcherShortcutText { AOMCraftKeycap(text: launcherShortcutText) }"))
        XCTAssertEqual(AOMMenuBarCraftPanel.launcherHelp(global: "⌥Space"),
                       "Open the full launcher with this search (⌘K). From any app: ⌥Space")
    }

    func testBlankIsBlankForTheScreenAndTheKeys() throws {
        for text in ["", " ", "\t", " \n "] { XCTAssertTrue(AOMMenuBarCraftPanel.isBlank(text), text.debugDescription) }
        XCTAssertFalse(AOMMenuBarCraftPanel.isBlank(" 회의 "))
        let panel = try source("AllOfMacOS/Views/MenuBar/AOMMenuBarCraftPanel.swift")
        XCTAssertFalse(panel.contains("query.isEmpty, let index = selectedModule"), "the keys read the same blank test")
        XCTAssertTrue(panel.contains("proxy.scrollTo(list[next].id)"), "the selected result stays in view")
    }

    func testEscTakesOneStepAtATime() throws {
        typealias Step = AOMMenuBarCraftPanel.EscapeStep
        XCTAssertEqual(AOMMenuBarCraftPanel.escapeStep(query: "abc", choicesOpen: true, rowSelected: true), Step.clearSearch)
        XCTAssertEqual(AOMMenuBarCraftPanel.escapeStep(query: "", choicesOpen: true, rowSelected: true), Step.closeChoices)
        XCTAssertEqual(AOMMenuBarCraftPanel.escapeStep(query: "", choicesOpen: false, rowSelected: true), Step.clearSelection)
        XCTAssertEqual(AOMMenuBarCraftPanel.escapeStep(query: "", choicesOpen: false, rowSelected: false), Step.closePanel)
        let controller = try source("AllOfMacOS/Views/AOMStatusPanelController.swift")
        XCTAssertTrue(controller.contains("if let editor = self.panel?.firstResponder as? NSTextView, editor.hasMarkedText() { return event }"),
                      "an input method's composition is cancelled first")
        XCTAssertTrue(controller.contains("if self.escapeStep?() == true { return nil }"), "N02: one owner")
        let panel = try source("AllOfMacOS/Views/MenuBar/AOMMenuBarCraftPanel.swift")
        XCTAssertFalse(panel.contains(".onKeyPress(.escape)"), "the field no longer handles Esc beside the window")
        XCTAssertTrue(panel.contains("AOMStatusPanelController.maxHeight(visible: AOMStatusPanelController.shared.screenVisibleFrame)"),
                      "N08: the icon's screen")
    }

    // MARK: Welcome shortcuts

    func testAKeyAnotherShortcutHoldsMovesWithoutTwoOwners() {
        let capture = WelcomeShortcutTarget.capture(.captureArea)
        let history = WelcomeShortcutTarget.clipboard(.history)
        let savedCapture = capture.current, savedHistory = history.current
        defer { capture.set(savedCapture); history.set(savedHistory) }
        let key = KeyboardShortcut(keyCode: 9, modifiers: [.command, .shift, .option])
        history.set(key)
        capture.set(nil)
        XCTAssertEqual(WelcomeShortcutTarget.owner(of: key, except: capture), history)
        XCTAssertNil(WelcomeShortcutTarget.owner(of: key, except: history), "a row doesn't conflict with itself")
        XCTAssertTrue(WelcomeShortcutTarget.move(key, to: capture, from: history))
        XCTAssertEqual(capture.current, key)
        XCTAssertNil(history.current, "the old holder let go")
        XCTAssertNil(WelcomeShortcutTarget.owner(of: key, except: capture))
    }

    func testASetShortcutChangesInTheWelcome() throws {
        let tutorial = try source("AllOfMacOS/Views/TutorialView.swift")
        XCTAssertTrue(tutorial.contains("Button { startRecording(title, record) } label: { AOMKeycap(text: keys) }"), "N04")
        XCTAssertTrue(tutorial.contains("primaryButton: .default(Text(\"Move\"))"))
        XCTAssertTrue(tutorial.contains("record: recorder(.capture(.captureArea))"))
    }
}
