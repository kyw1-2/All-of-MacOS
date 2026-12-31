import AppKit
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.3.1 (line reading, part 13): touch frames, mouse clicks, what the triggers
/// are called and how they are kept.
@MainActor
final class AOM931Read13Tests: XCTestCase {
    // MARK: Keeping the automations

    func testAStepThatCannotRunDoesNotStopTheRestFromBeingKept() throws {
        var step = TriggerAction(actionType: .setVariable)
        step.parameters.variableName = "점수"
        XCTAssertNotNil(ActionTree.problem([step]))
        var trigger = Trigger(name: "Score", input: .trackpadGesture(.fourFingerTap))
        trigger.actions = [step]
        var preset = Preset(name: "Mine")
        preset.triggers = [trigger, Trigger(name: "Other", input: .namedTrigger("other"))]

        let data = try PresetCodec.encode(preset)
        XCTAssertThrowsError(try PresetCodec.decode(data), "someone else's file")
        XCTAssertEqual(try PresetCodec.decode(data, isOwn: true).triggers, preset.triggers)

        let store = try TrackpadPresetStore(url: nil, inMemory: true)
        try store.save(preset)
        XCTAssertEqual(try store.load()?.triggers, preset.triggers)
    }

    /// 9.4: the file, the backups and the next launch as well, not only the
    /// trackpad's database.
    func testAStepThatCannotRunIsThereAfterTheNextLaunch() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("aom-own-preset-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        var step = TriggerAction(actionType: .setVariable)
        step.parameters.variableName = "점수"
        var trigger = Trigger(name: "Score", input: .trackpadGesture(.fourFingerTap))
        trigger.actions = [step]
        var preset = Preset(name: "Mine")
        preset.triggers = [trigger, Trigger(name: "Other", input: .namedTrigger("other"))]

        let manager = PresetManager(directory: folder)
        manager.save(preset, createBackup: false)
        manager.flushPendingWrites()
        XCTAssertNil(manager.lastPersistError)
        XCTAssertEqual(PresetManager(directory: folder).loadPreset()?.triggers, preset.triggers)

        let file = folder.appendingPathComponent("someone-elses.json")
        try PresetCodec.encode(preset).write(to: file)
        XCTAssertThrowsError(try manager.importPreset(from: file), "what comes from elsewhere is still looked at step by step")
        XCTAssertEqual(try PresetManager.prepareRestore(of: file, readSidecar: false).preset.triggers, preset.triggers)
    }

    // MARK: Quitting

    private final class Editor: NSObject, NSWindowDelegate, AOMUnsavedWork {
        var name: String?
        func unsavedWork(in window: NSWindow) -> String? { name }
    }

    func testQuittingNamesWhatIsNotSaved() {
        let editors = ["Budget", nil, "Map"].map { name -> Editor in let editor = Editor(); editor.name = name; return editor }
        let windows = editors.map { editor -> NSWindow in
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 80, height: 60), styleMask: .titled, backing: .buffered, defer: true)
            window.isReleasedWhenClosed = false
            window.delegate = editor
            return window
        }
        let works = AOMQuitQuestion.unsaved(in: windows + [NSWindow(contentRect: .zero, styleMask: .titled, backing: .buffered, defer: true)])
        XCTAssertEqual(works.map(\.name), ["Budget", "Map"])
        XCTAssertTrue(works.first?.window === windows[0], "the one that Review brings up")
        XCTAssertEqual(AOMQuitQuestion.question(["Budget"]), "“Budget” has changes that aren't saved.")
        XCTAssertEqual(AOMQuitQuestion.question(["Budget", "Map"]), "2 windows have changes that aren't saved.")
        XCTAssertEqual(AOMQuitQuestion.reply(), .terminateNow, "no question in the tests")
    }

    /// A script that installs the next version would wait for good.
    func testOnlyAPersonIsAsked() {
        XCTAssertTrue(AOMQuitQuestion.isAPersons("com.apple.dock"))
        XCTAssertTrue(AOMQuitQuestion.isAPersons("com.apple.loginwindow"), "a log out")
        XCTAssertFalse(AOMQuitQuestion.isAPersons(nil), "osascript")
        XCTAssertFalse(AOMQuitQuestion.isAPersons("com.apple.Terminal"))
    }

    // MARK: Touch frames

    func testEdgeSwipeFollowsTravelAtCornersAndIgnoresMotionAcrossASide() {
        let side = TouchPoint(id: 1, x: 0.01, y: 0.5, size: 1)
        let corner = TouchPoint(id: 1, x: 0.99, y: 0.99, size: 1)
        XCTAssertNil(ContactGestureSession.edgeSwipe(origin: side, dx: 0.13, dy: 0))
        XCTAssertNil(ContactGestureSession.edgeSwipe(origin: side, dx: 0.13, dy: -0.01))
        XCTAssertEqual(ContactGestureSession.edgeSwipe(origin: corner, dx: -0.2, dy: 0), .oneFingerSwipeLeftOnTopEdge)
        XCTAssertEqual(ContactGestureSession.edgeSwipe(origin: corner, dx: 0, dy: -0.2), .oneFingerSwipeDownOnRightEdge)
    }

    private func fingers(_ count: Int, y: Float = 0.5) -> [TouchPoint] {
        (0..<count).map { TouchPoint(id: $0 + 1, x: 0.4 + Float($0) * 0.1, y: y, size: 1) }
    }

    func testPressureBelongsOnlyToTheActivePadAndRegistration() {
        let monitor = TrackpadMonitor(systemMonitoringEnabled: false, frontmostBundleID: { nil })
        monitor.modifierFlagsProvider = { 0 }
        let finger = TouchPoint(id: 1, x: 0.5, y: 0.5, size: 1, pressure: 0.5)
        let force = TouchPoint(id: 2, x: 0.5, y: 0.5, size: 1, pressure: 1)
        monitor.processTouchFrame([finger], count: 1, timestamp: 1, pressedButtons: 0, deviceID: 1)
        monitor.processTouchFrame([force], count: 1, timestamp: 1.01, pressedButtons: 0, deviceID: 2)
        XCTAssertEqual(monitor.diagnosticSnapshot()["peakPressure"] as? Double, 0.5)
        monitor.processTouchFrame([], count: 0, timestamp: 1.02, pressedButtons: 0, deviceID: 2)
        XCTAssertEqual(monitor.diagnosticSnapshot()["livePressure"] as? Double, 0.5)
        XCTAssertGreaterThanOrEqual(monitor.diagnosticSnapshot()["frameAgeSeconds"] as? Double ?? -1, 0)
        monitor.registerTriggers([])
        XCTAssertEqual(monitor.diagnosticSnapshot()["peakPressure"] as? Double, 0)
        XCTAssertEqual(monitor.diagnosticSnapshot()["livePressure"] as? Double, 0)
        XCTAssertEqual(monitor.diagnosticSnapshot()["frameAgeSeconds"] as? Double, -1)
    }

    /// The touch of each pad is followed by itself.
    func testATapIsToldWhileAFingerRestsOnAnotherPad() {
        let monitor = TrackpadMonitor(systemMonitoringEnabled: false, frontmostBundleID: { nil })
        monitor.modifierFlagsProvider = { 0 }
        func frame(_ points: [TouchPoint], _ time: Double, pad: UInt64) {
            monitor.processTouchFrame(points, count: points.count, timestamp: time, pressedButtons: 0, deviceID: pad)
        }
        frame(fingers(1), 1, pad: 8)
        frame(fingers(2), 1.02, pad: 7)
        frame(fingers(1, y: 0.8), 1.04, pad: 8)
        frame(fingers(2), 1.06, pad: 7)
        frame([], 1.1, pad: 7)
        frame(fingers(1, y: 0.2), 1.12, pad: 8)
        frame([], 1.14, pad: 8)
        // A gesture is handed on with the main queue's next turn.
        let turn = expectation(description: "the main queue's next turn")
        DispatchQueue.main.async { turn.fulfill() }
        wait(for: [turn], timeout: 5)
        XCTAssertEqual(monitor.diagnosticSnapshot()["lastDetections"] as? [String], [TrackpadGesture.twoFingerTap.rawValue])
        monitor.unregisterAll()
    }

    func testTheGesturesOfANumberOfFingers() {
        for (name, gesture) in [("start", TrackpadGesture.touchStart(fingers:)), ("hold", TrackpadGesture.longTouch(fingers:))] {
            for count in 1...5 { XCTAssertEqual(gesture(count)?.touchHoldFingerCount, count, "\(name) \(count)") }
            XCTAssertNil(gesture(0))
            XCTAssertNil(gesture(6))
        }
        XCTAssertEqual((0...6).map { TrackpadGesture.releaseLast(after: $0) },
                       [nil, .releaseLastFingerAfter1, .releaseLastFingerAfter2, .releaseLastFingerAfter3,
                        .releaseLastFingerAfter4, .releaseLastFingerAfter5, nil])
    }

    func testAChangedSwipeSpeedCountsAtOnce() {
        let defaults = UserDefaults.standard, gesture = TrackpadGesture.fiveFingerSwipeUp
        let key = "AOMSwipeMinVelocity_\(gesture.rawValue)", before = defaults.object(forKey: key)
        defer { defaults.set(before, forKey: key) }
        for speed in [900.0, 300, 1_250] {
            defaults.set(speed, forKey: key)
            XCTAssertEqual(GestureSensitivity.velocity(for: gesture), speed)
            XCTAssertEqual(GestureSensitivity.velocity(for: gesture), speed)
        }
        defaults.removeObject(forKey: key)
        XCTAssertEqual(GestureSensitivity.velocity(for: gesture), GestureSensitivity.velocity(for: gesture, defaults: defaults))
    }

    // MARK: Mouse

    func testATripleClickOnItsWayHoldsTheSingleClickBack() {
        func recognizer() -> MouseGestureRecognizer {
            MouseGestureRecognizer(config: .init(multiClickInterval: 0.5),
                                   wanted: [MouseTriggerSpec(button: 2, kind: .click), MouseTriggerSpec(button: 2, kind: .tripleClick)])
        }
        func press(_ mouse: inout MouseGestureRecognizer, at time: Double) -> [MouseTriggerKind] {
            let out = mouse.buttonDown(2, x: 0, y: 0, time: time, modifiers: 0) + mouse.buttonUp(2, time: time + 0.05)
            return out.map(\.spec.kind)
        }
        var three = recognizer()
        XCTAssertEqual(press(&three, at: 0), [])
        XCTAssertEqual(press(&three, at: 0.4), [])
        XCTAssertEqual(three.poll(now: 0.6), [], "the third press can still come")
        XCTAssertEqual(press(&three, at: 0.8), [.tripleClick])
        XCTAssertEqual(three.poll(now: 9), [])

        var two = recognizer()
        XCTAssertEqual(press(&two, at: 0), [])
        XCTAssertEqual(press(&two, at: 0.4), [])
        XCTAssertEqual(two.poll(now: 1).map(\.spec.kind), [.click], "it didn't")
        XCTAssertNil(two.nextDeadline)
    }

    func testAScrollThatTurnsRoundCountsAnew() {
        var stepper = ScrollStepper(step: 30, minInterval: 0)
        let vertical: Set<MouseTriggerKind> = [.scrollUp, .scrollDown]
        XCTAssertNil(stepper.feed(dx: 0, dy: 20, time: 1, wanted: vertical))
        XCTAssertNil(stepper.feed(dx: 0, dy: -5, time: 2, wanted: vertical))
        XCTAssertNil(stepper.feed(dx: 0, dy: 20, time: 3, wanted: vertical))
        XCTAssertEqual(stepper.feed(dx: 0, dy: 10, time: 4, wanted: vertical), .scrollUp)
        let sideways: Set<MouseTriggerKind> = [.scrollLeft, .scrollRight]
        XCTAssertNil(stepper.feed(dx: 20, dy: 0, time: 5, wanted: sideways))
        XCTAssertNil(stepper.feed(dx: -20, dy: 0, time: 6, wanted: sideways))
        XCTAssertNil(stepper.feed(dx: 20, dy: 0, time: 7, wanted: sideways))
        XCTAssertNil(MouseGestureRecognizer(config: .init(), wanted: [MouseTriggerSpec(button: 3, kind: .click)]).nextDeadline)
    }

    // MARK: Names

    func testEveryKeyOfAKeyboardHasAName() {
        XCTAssertEqual(KeyboardShortcut(keyCode: 50, modifiers: .command).displayString, "⌘`")
        for key in KeyboardShortcut.functionKeys { XCTAssertTrue(keyCodeToString(key).hasPrefix("F"), "\(key)") }
        XCTAssertEqual(Set(KeyboardShortcut.functionKeys.map(keyCodeToString)), Set((1...20).map { "F\($0)" }))
        XCTAssertEqual(keyCodeToString(82), "Keypad 0")
        XCTAssertEqual(keyCodeToString(200), "Key200")
    }

    func testTheMenuListsTheGroupTheAppIsIn() throws {
        let app = AppState(navigation: AOMNavigation(history: nil, persistsLastPage: false))
        let bundleID = "com.example.read13"
        var group = ActivationGroup(name: "Read 13")
        group.includedBundleIDs = [bundleID]
        app.currentPreset.activationGroups.append(group)
        var trigger = Trigger(name: "Only in the group", input: .namedTrigger("read13"))
        trigger.activationGroupID = group.id
        app.currentPreset.triggers.append(trigger)
        func titles(_ front: String) -> [String] {
            TriggerMenu.build(from: app, frontBundleID: front, appName: "App")?.submenu?.items.map(\.title) ?? []
        }
        XCTAssertTrue(titles(bundleID).contains { $0.hasPrefix("Only in the group") })
        XCTAssertFalse(titles("com.example.other").contains { $0.hasPrefix("Only in the group") })
    }

    func testMarkdownLinkKeepsLiteralLabelAndDestination() throws {
        let url = try XCTUnwrap(URL(string: "https://example.org/a)b"))
        let text = #" 자료 [한글] \끝 "#
        XCTAssertEqual(TextActionTransforms.apply(.markdown(.link), to: text, clipboardURL: url),
                       #" [자료 \[한글\] \\끝](<https://example.org/a)b>) "#)
    }

    func testACodeFenceIsLongerThanWhatItHolds() {
        func code(_ text: String) -> String { TextActionTransforms.markdown(.code, text, clipboardURL: nil) }
        XCTAssertEqual(code("ab"), "`ab`")
        XCTAssertEqual(code("a`b"), "``a`b``")
        XCTAssertEqual(code("a``b"), "```a``b```")
        XCTAssertEqual(code("a\nb"), "```\na\nb\n```")
        XCTAssertEqual(code("````\na\n````"), "`````\n````\na\n````\n`````")
    }

    // MARK: Gestures on windows

    func testPinchCloseNeverSelectsBulkTabActions() {
        func button(_ text: String) -> Bool {
            SwishTabs.isCloseButton(role: "AXButton", subrole: nil, labels: [text], closeTitles: ["Close", "Close Tab"])
        }
        XCTAssertFalse(button("Close Other Tabs"))
        XCTAssertTrue(button("Close (⌘W)"))
        let single = "Name:close tab\nTarget:1"
        let actions = ["Close Tabs to the Right", "Reopen Close Tab", single]
        XCTAssertEqual(SwishTabs.closeMethod(hasCloseButton: false, actions: actions, selected: false,
                                             windowFocused: true, appFrontmost: true), .action(single))
        XCTAssertEqual(SwishTabs.closeMethod(hasCloseButton: false, actions: [], selected: false,
                                             windowFocused: true, appFrontmost: true), .none)
    }

    func testStreamInterruptionReleasesCommandWithoutChoosingAnApp() {
        let defaults = UserDefaults.standard
        let menu = TrackpadUtilityGestures.menuBarGesturesKey, mode = TrackpadUtilityGestures.menuBarSwitcherKey
        let wasOn = defaults.object(forKey: menu), wasMode = defaults.object(forKey: mode)
        defer { defaults.set(wasOn, forKey: menu); defaults.set(wasMode, forKey: mode) }
        defaults.set(true, forKey: menu)
        defaults.set("apps", forKey: mode)
        let layer = TrackpadUtilityGestures(), desktop = StubbornDesktop()
        layer.desktop = desktop
        layer.holdCancelSeconds = { 2 }
        layer.isScreenLocked = { false }
        layer.isAllowed = { true }
        layer.cursorLocation = { .zero }
        layer.cursorInTopBand = { _ in true }
        layer.windowUnderPointer = { _ in nil }
        layer.menuBarSpot = { _ in .empty }
        layer.prefetchMenuBarSpot = { _ in }
        layer.modifierFlags = { [] }
        layer.haptic = {}
        layer.schedule = { _, _ in }
        layer.observe(points: fingers(2), timestamp: 1)
        layer.observe(points: fingers(2), timestamp: 1.5)
        layer.observe(points: fingers(2, y: 0.3), timestamp: 1.6)
        XCTAssertTrue(desktop.switcherEnds.isEmpty)
        layer.streamInterrupted()
        XCTAssertEqual(desktop.switcherEnds, [false])
        layer.observe(points: [], timestamp: 1.7)
        XCTAssertEqual(desktop.switcherEnds, [false])
    }

    func testOptionSwipeThenPinchCannotBecomeAForceQuit() {
        func repeated(_ first: Bool, _ next: Bool, pid: pid_t = 42) -> SwishSnap.WindowAction? {
            SwishSnap.repeatingAction(pending: .close, pendingPid: 42, capturePid: pid,
                                      pendingPinch: first, currentPinch: next)
        }
        XCTAssertNil(repeated(false, true))
        XCTAssertNil(repeated(true, false))
        XCTAssertNil(repeated(true, true, pid: 43))
        XCTAssertEqual(repeated(false, false), .close)
        for first in [false, true] {
            let decision = SwishSnap.pinchAction(.in, second: repeated(first, true) == .close, held: false,
                                                modifiers: [], displays: 1, mayForceQuit: true)
            XCTAssertEqual(decision.action, first ? .forceQuitApp : .close)
        }
    }

    func testDockQuitNeverGuessesBetweenNamesOrOverridesBundleIdentity() {
        let a = DockItemMatcher.Candidate(pid: 1, name: "Editor", bundleID: "example.a", bundleURL: nil, isRegular: true)
        let b = DockItemMatcher.Candidate(pid: 2, name: "Editor", bundleID: "example.b", bundleURL: nil, isRegular: true)
        var item = DockItemMatcher.Item(title: "Editor", url: nil, subrole: "AXApplicationDockItem")
        XCTAssertEqual(DockItemMatcher.match(item, in: [a]) { nil }, 1)
        XCTAssertNil(DockItemMatcher.match(item, in: [a, b]) { nil })
        item.url = URL(fileURLWithPath: "/Applications/Editor.app")
        XCTAssertNil(DockItemMatcher.match(item, in: [a]) { "example.b" })
        XCTAssertEqual(DockItemMatcher.match(item, in: [a, b]) { "example.b" }, 2)
    }

    func testAWindowThatRefusesToBeMinimizedIsSaid() {
        let defaults = UserDefaults.standard, key = TrackpadUtilityGestures.missionControlGesturesKey
        let before = defaults.object(forKey: key)
        defer { defaults.set(before, forKey: key) }
        defaults.set(true, forKey: key)

        let layer = TrackpadUtilityGestures(), desktop = StubbornDesktop()
        var said: [String] = []
        layer.isScreenLocked = { false }
        layer.isAllowed = { true }
        layer.isAppPaused = { _ in false }
        layer.holdCancelSeconds = { 0 }
        layer.cursorLocation = { .zero }
        layer.cursorInTopBand = { _ in false }
        layer.windowUnderPointer = { _ in nil }
        layer.dockApp = { nil }
        layer.prefetchMenuBarSpot = { _ in }
        layer.missionControlWindow = { _ in GestureWindow(id: "window", pid: 999_999) }
        layer.modifierFlags = { [] }
        layer.haptic = { XCTFail("nothing happened to feel") }
        layer.schedule = { _, _ in }
        layer.desktop = desktop
        layer.announce = { title, _, _ in said.append(title) }
        for frame in 0..<15 {
            layer.observe(points: fingers(2, y: 0.7 - Float(frame) * 0.01), timestamp: 100 + Double(frame) * 0.008)
        }
        layer.observe(points: [], timestamp: 100.2)
        XCTAssertEqual(desktop.asked, 1)
        XCTAssertEqual(said, ["Could Not Minimize the Window"])
    }
}

/// A desktop whose windows do nothing they are asked to.
@MainActor
private final class StubbornDesktop: GestureDesktop {
    var asked = 0
    var switcherEnds: [Bool] = []
    func beginAppSwitcher() -> Bool { true }
    func endAppSwitcher(commit: Bool) { switcherEnds.append(commit) }
    func isFrontmost(_ pid: pid_t) -> Bool { false }
    func appName(_ pid: pid_t) -> String? { nil }
    func activate(_ pid: pid_t) -> Bool { false }
    func hide(_ pid: pid_t) -> Bool { false }
    func hideOthers(keeping pid: pid_t) -> Bool { false }
    func postNewWindow(to pid: pid_t) -> Bool { false }
    func appCycle() -> AppCycle { AppCycle(frontmost: nil, recent: [], running: []) }
    var switcherIsShowing: Bool { false }
    func showSwitcher() {}
    func scrollSwitcher(by offset: Int) -> Bool { false }
    func confirmSwitcher() {}
    func windows(of pid: pid_t) -> [GestureWindow] { [] }
    func focusedWindow(of pid: pid_t) -> GestureWindow? { nil }
    func visibleWindows() -> [(window: GestureWindow, frame: CGRect)] { [] }
    func isMinimized(_ window: GestureWindow) -> Bool { false }
    func setMinimized(_ window: GestureWindow, _ minimized: Bool) -> Bool { asked += 1; return false }
    func raise(_ window: GestureWindow) -> Bool { false }
    func screens() -> [(frame: CGRect, visible: CGRect)] { [] }
    func screenIndex(containing point: CGPoint) -> Int? { nil }
    func move(_ window: GestureWindow, to frame: CGRect, anchorIn visible: CGRect?, completion: @escaping (CGRect?) -> Void) { completion(nil) }
    func unsnapFrame(for window: GestureWindow, current: CGRect) -> CGRect? { nil }
    func snappedCell(for window: GestureWindow, current: CGRect) -> CustomSnapZone.Layout? { nil }
    func recordDisplayMove(of window: GestureWindow, from start: CGRect, to actual: CGRect, layout: CustomSnapZone.Layout) {}
    var snapMargin: CGFloat { 0 }
    var snapThirds: Bool { false }
}
