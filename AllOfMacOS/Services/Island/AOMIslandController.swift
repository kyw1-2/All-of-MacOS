import AOMCore
import AppKit
import Combine
import SwiftUI

/// 9.0-b (redesign spec, "하나의 섬"): the one black island at the notch.
/// It replaces 8.18's Live Strip and the separate volume, brightness, snap,
/// copy and capture HUDs: what runs now (an agent waiting, a recording, a
/// class within ten minutes, a Focus round, a Paste Runbook) and what AOM
/// just changed. One fixed transparent panel sits at the notch; the island
/// grows and shrinks inside it, so repeated volume keys update one island
/// rather than opening windows. Beside the notch the panel lets clicks
/// through to the menu bar items unless the island is open. A second, clear
/// window lies over the part that opens it and nothing else (9.2), so macOS
/// says when the pointer comes and AOM never asks. Screenshots and
/// recordings never show either.
@MainActor
final class AOMIslandController: ObservableObject {
    static let shared = AOMIslandController()
    static let enabledKey = "AOMIsland.enabled"
    static let separateHUDKey = "AOMIsland.separateHUD"
    private static let soundID = "recording.sound"
    /// 8.18's switch, read once so a person who turned the strip off keeps it off.
    static let legacyEnabledKey = "AOMLiveStrip.enabled"

    static var isEnabled: Bool {
        get {
            let defaults = UserDefaults.standard
            return defaults.object(forKey: enabledKey) as? Bool ?? defaults.object(forKey: legacyEnabledKey) as? Bool ?? true
        }
        set {
            UserDefaults.standard.set(newValue, forKey: enabledKey)
            shared.refresh()
        }
    }

    /// "Separate HUD windows": off by default — value changes show in the island.
    static var separateHUD: Bool {
        get { UserDefaults.standard.bool(forKey: separateHUDKey) }
        set { UserDefaults.standard.set(newValue, forKey: separateHUDKey) }
    }

    @Published private(set) var activities: [AOMLiveActivity] = []
    @Published private(set) var transient: AOMIslandTransient?
    @Published private(set) var hovering = false
    @Published private(set) var geometry = AOMIslandGeometry(panel: .zero, notch: .zero, notched: false, barHeight: 0)
    /// Bumps when an activity starts waiting, to pulse the rim once.
    @Published private(set) var pulse = 0

    var mode: AOMIslandMode { AOMIslandModel.mode(activities, transient: transient, hovering: hovering) }

    private var panel: AOMIslandPanel?
    private var content: AOMIslandPointerView?
    private var sensor: AOMIslandSensor?
    /// Opened with VoiceOver, so no pointer has to be on it to keep it open.
    private var held = false
    private var observers: [AnyCancellable] = []
    private var secondTimer: Timer?
    private var transientWork: DispatchWorkItem?
    private var hideWork: DispatchWorkItem?
    private var dropWork: DispatchWorkItem?
    private var announced = Set<String>()
    private var started = false
    private var screenUse: AnyCancellable?
    private var inUse = false

    func start() {
        guard !started, !PresetManager.isRunningTests, !PresetManager.isUIPreview else { return }
        started = true
        screenUse = AOMScreenUse.shared.$isInUse.sink { [weak self] inUse in
            self?.inUse = inUse
            self?.placed = nil
            self?.refresh()
        }
    }

    private func watchSources() {
        let center = NotificationCenter.default
        observers.append(center.publisher(for: NSApplication.didChangeScreenParametersNotification).receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.placed = nil; self?.refresh() })
        let names: [Notification.Name] = [FocusSession.didChange, AOMTimers.didChange, AgentAlerts.didChange, AgentLimitsMonitor.didChange, MeetingAlerts.didUpdate, DownloadNotice.didChange, SoundRecorder.didChange,
                                          AOMContextStore.didChange]
        for name in names {
            observers.append(center.publisher(for: name).receive(on: DispatchQueue.main)
                .sink { [weak self] _ in self?.refresh() })
        }
        let recorder = ScreenRecordingService.shared
        observers.append(recorder.$isRecording.removeDuplicates().receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refresh() })
        observers.append(recorder.$isPaused.removeDuplicates().receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refresh() })
        let clipboard = ClipboardPanelController.shared.state
        observers.append(clipboard.$stackRunbook.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.refresh() })
        observers.append(clipboard.$stackCompleted.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.refresh() })
    }

    /// Reads every source again and shows, reshapes or hides the island.
    func refresh() {
        guard started else { return }
        let visible = inUse && Self.isEnabled
        if !visible {
            observers.removeAll()
            transientWork?.cancel(); transientWork = nil
            if transient != nil { transient = nil }
        } else if observers.isEmpty { watchSources() }
        let next = visible ? gather(now: Date()) : []
        if next != activities {
            // AgentAlerts says "waiting for approval" once; the island only
            // pulses its rim, so VoiceOver hears it a single time.
            for waiting in AOMIslandModel.newlyWaiting(next, announced: announced) {
                announced.insert(waiting.id)
                pulse += 1
            }
            announced = announced.intersection(next.map(\.id))
            activities = next
        }
        updateTimer()
        // 9.2: a figure that counts doesn't move the window.
        if placed?.mode != mode || placed?.rows != rowCount { layout() }
    }

    // MARK: Value changes (from HUDPresenter)

    /// Shows a value AOM just changed. Returns false when the island is off
    /// or the person chose separate HUD windows, so the HUD draws its own.
    @discardableResult
    func show(_ change: AOMIslandTransient) -> Bool {
        guard started, Self.isEnabled, !Self.separateHUD else { return false }
        guard inUse else { return true }
        let sameBurst = transient?.key == change.key
        transient = change
        // 9.3.1: VoiceOver hears where a held volume key ended, as from the
        // HUD's own window; it heard the first step and none after it.
        if change.value == nil, !sameBurst { announce(change.spoken, priority: .low) }
        transientWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.transient = nil
                self.layout()
                if change.value != nil { self.announce(change.spoken, priority: .low) }
            }
        }
        transientWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + change.duration, execute: work)
        layout()
        return true
    }

    /// Capture protections hide a value change at once.
    func dismissTransient() {
        transientWork?.cancel()
        guard transient != nil else { return }
        transient = nil
        layout()
    }

    // MARK: Sources

    private func gather(now: Date) -> [AOMLiveActivity] {
        var list: [AOMLiveActivity] = []
        for line in AgentAlerts.shared.board.lines {
            let kind: AOMLiveActivity.Kind
            switch line.signal.state {
            case .waiting: kind = .agentWaiting
            case .done: kind = .agentDone
            case .working, .clear: kind = .agentWorking
            }
            list.append(AOMLiveActivity(
                id: "agent." + line.id, kind: kind,
                symbol: kind == .agentWaiting ? "hand.raised.fill" : kind == .agentDone ? "checkmark.circle.fill" : "ellipsis.circle",
                leading: line.signal.agentName,
                trailing: kind == .agentWorking ? "" : line.signal.state.words,
                detail: [line.signal.state.words, line.place].filter { !$0.isEmpty }.joined(separator: AOMMeta.separator),
                tone: kind == .agentWaiting ? .attention : kind == .agentDone ? .done : .neutral,
                actions: [.init(id: "open", title: "Go"), .init(id: "dismiss", title: "Dismiss")],
                since: line.since))
        }
        for limit in AgentLimitsMonitor.shared.stopped(now: now) {
            let back = limit.resets.map { AgentLimitsMonitor.clock($0, now: now) } ?? ""
            list.append(AOMLiveActivity(id: "limit." + limit.id, kind: .agentLimit, symbol: AOMExtra.agentLimits.symbol, leading: limit.owner,
                                        trailing: back, detail: "At its \(limit.name)" + (back.isEmpty ? "" : AOMMeta.separator + "Back at \(back)"),
                                        actions: [.init(id: "dismiss", title: "Dismiss")], since: limit.seen))
        }
        let recorder = ScreenRecordingService.shared
        if recorder.isRecording {
            list.append(AOMLiveActivity(id: "recording", kind: .recording,
                                        symbol: recorder.isPaused ? "pause.circle.fill" : "record.circle.fill",
                                        leading: recorder.isPaused ? "Paused" : "Recording",
                                        trailing: AOMIslandModel.clock(recorder.elapsedSeconds),
                                        detail: AOMIslandModel.clock(recorder.elapsedSeconds),
                                        tone: .live, actions: [.init(id: "open", title: "Stop")]))
        }
        if let source = SoundRecorder.shared.source {
            let seconds = SoundRecorder.shared.seconds
            list.append(AOMLiveActivity(id: Self.soundID, kind: .recording, symbol: "waveform", leading: "Sound", trailing: AOMIslandModel.clock(seconds),
                                        detail: seconds == 0 ? "Waits for \(source.name) to play" : "Of \(source.name)",
                                        tone: .live, actions: [.init(id: "open", title: "Stop")]))
        }
        if let event = MeetingAlerts.shared.upcoming {
            let minutes = MenuBarMeetingCountdown.minutes(until: event.start, now: now)
            if minutes <= 10 {
                list.append(AOMLiveActivity(id: "class." + MeetingAlerts.key(event), kind: .classSoon, symbol: "calendar",
                                            leading: MenuBarTokenLine.cut(event.title, to: 22),
                                            trailing: minutes <= 0 ? "Now" : "\(minutes)m",
                                            detail: minutes <= 0 ? "Now" : "Starts in \(minutes) min",
                                            tone: minutes <= 0 ? .attention : .neutral,
                                            actions: [.init(id: "open", title: event.meetingLink == nil ? "Open" : "Join")]))
            }
        }
        let focus = FocusSession.shared
        if let run = focus.run {
            let awaits = focus.awaitsNextRound
            let clock = AOMIslandModel.clock(Int(run.remaining(at: now).rounded(.up)))
            list.append(AOMLiveActivity(
                id: "focus", kind: .focus, symbol: run.phase.isBreak ? "cup.and.saucer.fill" : "moon.fill",
                leading: awaits ? "Break over" : run.phase.title,
                trailing: awaits ? "Start" : clock,
                detail: awaits ? "Start round \(run.round)"
                    : [run.roundText, run.isPaused(at: now) ? "paused" : nil].compactMap { $0 }.joined(separator: AOMMeta.separator),
                tone: run.phase.isBreak ? .done : .attention,
                progress: awaits ? 1 : run.progress(at: now),
                actions: [.init(id: "open", title: awaits ? "Start" : "Open")]))
        }
        for timer in AOMTimers.shared.done {
            list.append(AOMLiveActivity(id: "timer." + timer.id.uuidString, kind: .timerDone, symbol: "bell.fill",
                                        leading: MenuBarTokenLine.cut(timer.title, to: 22), trailing: "Time's up",
                                        detail: AOMTimerQuery.words(Int(timer.length)), tone: .attention, progress: 1,
                                        actions: [.init(id: "open", title: "OK"), .init(id: "repeat", title: "Repeat")]))
        }
        for timer in AOMTimers.shared.timers {
            let clock = AOMIslandModel.clock(Int(timer.remaining(at: now).rounded(.up)))
            list.append(AOMLiveActivity(id: "timer." + timer.id.uuidString, kind: .timer, symbol: timer.isPaused ? "pause.circle.fill" : "timer",
                                        leading: MenuBarTokenLine.cut(timer.title, to: 22), trailing: clock,
                                        detail: timer.isPaused ? "Paused" : AOMTimerQuery.words(Int(timer.length)),
                                        tone: .attention, progress: timer.progress(at: now),
                                        actions: [.init(id: "open", title: timer.isPaused ? "Resume" : "Pause"), .init(id: "dismiss", title: "Cancel")]))
        }
        let clipboard = ClipboardPanelController.shared.state
        if let runbook = clipboard.stackRunbook, !clipboard.stack.isEmpty {
            let total = clipboard.stackCompleted + clipboard.stack.count
            list.append(AOMLiveActivity(id: "runbook", kind: .runbook, symbol: "list.number",
                                        leading: MenuBarTokenLine.cut(runbook.name, to: 22),
                                        trailing: "\(min(clipboard.stackCompleted + 1, total)) of \(total)",
                                        detail: "Paste Runbook",
                                        progress: total > 0 ? Double(clipboard.stackCompleted) / Double(total) : nil,
                                        actions: [.init(id: "open", title: "Show")]))
        }
        if let download = DownloadNotice.shared.activity { list.append(download) }
        return list
    }

    /// Whether a clock on the island runs. 9.2: a paused one, or a Focus round
    /// that waits to be started, had everything read again each second.
    /// 9.3.1: a paused Focus round goes on counting (its apps may open), so
    /// its clock does; it stood still for the five minutes and then jumped.
    private var clockRuns: Bool {
        let recorder = ScreenRecordingService.shared, focus = FocusSession.shared
        return activities.contains { activity in
            switch activity.kind {
            case .recording: activity.id == Self.soundID || !recorder.isPaused
            case .focus: !focus.awaitsNextRound
            case .timer: AOMTimers.shared.timers.contains { !$0.isPaused }
            default: false
            }
        }
    }

    /// One second while a clock runs; otherwise the sources' own notifications
    /// are enough.
    private func updateTimer() {
        let needsSeconds = !activities.isEmpty && clockRuns
        if needsSeconds, secondTimer == nil {
            let timer = Timer(timeInterval: 1, repeats: true) { _ in
                MainActor.assumeIsolated { AOMIslandController.shared.refresh() }
            }
            timer.tolerance = 0.2
            RunLoop.main.add(timer, forMode: .common)
            secondTimer = timer
        } else if !needsSeconds {
            secondTimer?.invalidate()
            secondTimer = nil
        }
    }

    // MARK: Actions

    func activate(_ activity: AOMLiveActivity, action: String = "open") {
        switch activity.kind {
        case .agentWaiting, .agentDone, .agentWorking:
            let id = String(activity.id.dropFirst("agent.".count))
            if action == "dismiss" { AgentAlerts.shared.dismiss(id) } else { AgentAlerts.shared.open(id) }
        case .agentLimit:
            AgentLimitsMonitor.shared.dismiss(String(activity.id.dropFirst("limit.".count)))
        case .recording where activity.id == Self.soundID:
            SoundRecorder.shared.stop()
        case .recording:
            // The service says itself what went wrong, and what it kept.
            Task { @MainActor in _ = try? await ScreenRecordingService.shared.stopRecording() }
        case .classSoon:
            // Never another meeting than the row's (9.3.1): one that ended
            // under the pointer gives way to the next.
            guard let event = MeetingAlerts.shared.upcoming, activity.id == "class." + MeetingAlerts.key(event) else { refresh(); return }
            MeetingAlerts.shared.openUpcoming(event)
        case .focus:
            if FocusSession.shared.awaitsNextRound { FocusSession.shared.startNextRound() }
            else { AppDelegate.current?.showMainWindow(on: .focus) }
        case .timer, .timerDone:
            guard let id = UUID(uuidString: String(activity.id.dropFirst("timer.".count))) else { break }
            switch (activity.kind, action) {
            case (.timerDone, "repeat"): AOMTimers.shared.repeat(id)
            case (.timer, "open"): AOMTimers.shared.toggle(id)
            default: AOMTimers.shared.cancel(id)
            }
        case .runbook:
            ClipboardPanelController.shared.showStack(startCollecting: false)
        case .transfer:
            guard activity.id == DownloadNotice.shared.done?.activityID else { refresh(); return }
            if action == "shelf" { DownloadNotice.shared.putOnShelf() }
            else if action == "source" { DownloadNotice.shared.openSource() }
            else { DownloadNotice.shared.open() }
        }
        setHovering(false)
    }

    private func setHovering(_ value: Bool) {
        if !value { held = false }
        guard value != hovering else { return }
        hovering = value
        layout()
    }

    /// The pointer came in, or a click.
    private func open() {
        guard !activities.isEmpty else { return }
        setHovering(true)
        // A pointer that only passed is gone by now, and macOS tells no exit
        // from an area it never saw the pointer in.
        closeSoonIfPointerLeft()
    }

    private func closeSoonIfPointerLeft() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            MainActor.assumeIsolated { self?.closeIfPointerLeft() }
        }
    }

    /// VoiceOver's press on the closed island, and its Escape on the open one.
    func toggleWithVoiceOver() {
        guard !hovering else { setHovering(false); return }
        guard !activities.isEmpty else { return }
        held = true
        setHovering(true)
    }

    private func closeIfPointerLeft() {
        guard hovering, !held, !openZone.contains(geometry.local(NSEvent.mouseLocation)) else { return }
        setHovering(false)
    }

    private var openZone: CGRect { geometry.hoverZone(.expanded, rows: rowCount).insetBy(dx: -2, dy: -2) }

    // MARK: Window

    /// The display with a notch, else the one with the menu bar.
    private var screen: NSScreen? {
        NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.screens.first
    }

    private var rowCount: Int { AOMIslandModel.expanded(activities).rows.count }
    /// What the window was last placed for; nil after the displays changed.
    private var placed: (mode: AOMIslandMode, rows: Int)?

    private func layout() {
        if activities.isEmpty, hovering { hovering = false; held = false }
        let current = mode
        placed = (current, rowCount)
        guard current != .hidden, let screen else {
            sensor?.orderOut(nil)
            content?.followed = nil
            // Let the island shrink into the notch before the panel goes.
            if let panel, panel.isVisible, hideWork == nil {
                let work = DispatchWorkItem { [weak self] in
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        self.hideWork = nil
                        guard self.mode == .hidden, let panel = self.panel else { return }
                        panel.orderOut(nil)
                        self.dropSoon()
                    }
                }
                hideWork = work
                DispatchQueue.main.asyncAfter(deadline: .now() + AOMMotion.islandEndSeconds, execute: work)
            }
            return
        }
        hideWork?.cancel()
        hideWork = nil
        dropWork?.cancel()
        dropWork = nil
        let next = AOMIslandGeometry.place(screen: screen.frame, visibleTop: screen.visibleFrame.maxY,
                                           safeTop: screen.safeAreaInsets.top,
                                           leftArea: screen.auxiliaryTopLeftArea?.width ?? 0,
                                           rightArea: screen.auxiliaryTopRightArea?.width ?? 0)
        if next != geometry { geometry = next }
        let panel = self.panel ?? makePanel()
        self.panel = panel
        if panel.frame != next.panel { panel.setFrame(next.panel, display: true) }
        // Clicks beside the notch reach the menu bar unless the island is open.
        panel.ignoresMouseEvents = current != .expanded
        panel.setAccessibilityLabel(current == .expanded ? "Island, \(rowCount) rows" : "Island")
        if !panel.isVisible { panel.orderFrontRegardless() }
        listen(current)
    }

    /// 9.3.1: a minute after the island went, its windows and views go too.
    /// They stayed for the rest of the day after one volume key; the next
    /// activity or value makes them again.
    private func dropSoon() {
        dropWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.mode == .hidden else { return }
                self.dropWork = nil
                self.panel?.contentView = nil
                self.panel = nil
                self.content = nil
                self.sensor = nil
            }
        }
        dropWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 60, execute: work)
    }

    /// Follows the pointer only over the part that matters now, and only as
    /// long as it matters: one tracking area, no timer and no event monitor.
    private func listen(_ current: AOMIslandMode) {
        let pointer = AOMIslandModel.pointer(current, activities: activities)
        let zone = pointer == .open ? openZone : nil
        // 9.3.1: a row that ends by itself can take the island away from under
        // the pointer, and macOS tells no exit from an area that was replaced:
        // the island stayed open over the app until the pointer came back.
        let resized = content?.followed != nil && zone != nil && content?.followed != zone
        content?.followed = zone
        if resized { closeSoonIfPointerLeft() }
        guard pointer == .click || pointer == .hover else { sensor?.orderOut(nil); return }
        let sensor = self.sensor ?? AOMIslandSensor { [weak self] in self?.open() }
        self.sensor = sensor
        let second = AOMIslandModel.detached(activities, mode: current) != nil
        sensor.listen(geometry.onScreen(geometry.hoverZone(current, rows: rowCount, second: second)), followsPointer: pointer == .hover)
    }

    private func makePanel() -> AOMIslandPanel {
        let panel = AOMIslandPanel()
        let host = AOMIslandHostingView(rootView: AOMIslandView(controller: self))
        host.sizingOptions = []
        let content = AOMIslandPointerView(frame: host.frame)
        host.frame = content.bounds
        host.autoresizingMask = [.width, .height]
        content.addSubview(host)
        content.onExit = { [weak self] in
            guard let self, !self.held else { return }
            self.setHovering(false)
        }
        // From here on it closes like any other when the pointer leaves.
        content.onEnter = { [weak self] in self?.held = false }
        self.content = content
        panel.contentView = content
        return panel
    }

    private func announce(_ text: String, priority: NSAccessibilityPriorityLevel) {
        guard !text.isEmpty, let element = NSApp?.mainWindow ?? NSApp?.windows.first else { return }
        NSAccessibility.post(element: element, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: priority.rawValue])
    }
}

/// Borderless, never key, above the menu bar so it can sit at the notch;
/// left out of screenshots and recordings.
final class AOMIslandPanel: NSPanel {
    static let identifier = NSUserInterfaceItemIdentifier("aom.island")

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 480, height: 200), styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: true)
        AOMHUDWindow.configure(self)
        identifier = Self.identifier
        isFloatingPanel = true
        level = .statusBar
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        becomesKeyOnlyIfNeeded = true
        sharingType = .none
        ignoresMouseEvents = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        title = "Island"
        setAccessibilityRole(.group)
        setAccessibilityLabel("Island")
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Takes the first click: the island is never the key window.
final class AOMIslandHostingView: NSHostingView<AOMIslandView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Hears the pointer come into one part of it and leave, and nothing in
/// between: macOS watches the area, so a resting or distant pointer costs
/// no work.
final class AOMIslandPointerView: NSView {
    var onEnter: () -> Void = {}
    var onExit: () -> Void = {}
    var onPress: () -> Void = {}
    /// The part to follow, from the top left; nil follows nothing.
    var followed: CGRect? {
        didSet { if followed != oldValue { updateTrackingAreas() } }
    }
    private var area: NSTrackingArea?

    override var isFlipped: Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area { removeTrackingArea(area) }
        area = followed.map { NSTrackingArea(rect: $0, options: [.mouseEnteredAndExited, .activeAlways], owner: self) }
        if let area { addTrackingArea(area) }
    }

    override func mouseEntered(with event: NSEvent) { if event.trackingArea === area { onEnter() } }
    override func mouseExited(with event: NSEvent) { if event.trackingArea === area { onExit() } }
    override func mouseDown(with event: NSEvent) { onPress() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// The part of a closed island that opens it, as a clear window of its own:
/// the island's panel lets clicks through to the menu bar, and a window that
/// lets clicks through hears no pointer either.
final class AOMIslandSensor: NSPanel {
    let zone = AOMIslandPointerView()

    init(open: @escaping () -> Void) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 184, height: 37), styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: true)
        AOMHUDWindow.configure(self)
        isFloatingPanel = true
        level = .statusBar
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        becomesKeyOnlyIfNeeded = true
        sharingType = .none
        animationBehavior = .none
        // Said out loud: a clear window passes clicks on until this is set.
        ignoresMouseEvents = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        setAccessibilityElement(false)
        setAccessibilityHidden(true)
        zone.onEnter = open
        zone.onPress = open
        contentView = zone
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// Lies over `frame`, and hears the pointer come in only when asked to.
    func listen(_ frame: CGRect, followsPointer: Bool) {
        if self.frame != frame { setFrame(frame, display: false) }
        zone.followed = followsPointer ? CGRect(origin: .zero, size: frame.size) : nil
        if !isVisible { orderFrontRegardless() }
    }
}
