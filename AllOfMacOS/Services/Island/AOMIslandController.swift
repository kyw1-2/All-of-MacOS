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
/// through to the menu bar items unless the island is open. Screenshots
/// and recordings never show it.
@MainActor
final class AOMIslandController: ObservableObject {
    static let shared = AOMIslandController()
    static let enabledKey = "AOMIsland.enabled"
    static let separateHUDKey = "AOMIsland.separateHUD"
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
    private var observers: [AnyCancellable] = []
    private var secondTimer: Timer?
    private var hoverTimer: Timer?
    private var transientWork: DispatchWorkItem?
    private var hideWork: DispatchWorkItem?
    private var announced = Set<String>()
    private var started = false

    func start() {
        guard !started, !PresetManager.isRunningTests, !PresetManager.isUIPreview else { return }
        started = true
        let center = NotificationCenter.default
        let names: [Notification.Name] = [FocusSession.didChange, AOMTimers.didChange, AgentAlerts.didChange, MeetingAlerts.didUpdate,
                                          AOMContextStore.didChange, NSApplication.didChangeScreenParametersNotification]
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
        refresh()
    }

    /// Reads every source again and shows, reshapes or hides the island.
    func refresh() {
        guard started else { return }
        let next = Self.isEnabled ? gather(now: Date()) : []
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
        layout()
    }

    // MARK: Value changes (from HUDPresenter)

    /// Shows a value AOM just changed. Returns false when the island is off
    /// or the person chose separate HUD windows, so the HUD draws its own.
    @discardableResult
    func show(_ change: AOMIslandTransient) -> Bool {
        guard started, Self.isEnabled, !Self.separateHUD else { return false }
        let sameBurst = transient?.key == change.key
        transient = change
        if !sameBurst { announce(change.spoken, priority: change.failure ? .high : .low) }
        transientWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.transient = nil
                self.layout()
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
        let recorder = ScreenRecordingService.shared
        if recorder.isRecording {
            list.append(AOMLiveActivity(id: "recording", kind: .recording,
                                        symbol: recorder.isPaused ? "pause.circle.fill" : "record.circle.fill",
                                        leading: recorder.isPaused ? "Paused" : "Recording",
                                        trailing: AOMIslandModel.clock(recorder.elapsedSeconds),
                                        detail: AOMIslandModel.clock(recorder.elapsedSeconds),
                                        tone: .live, actions: [.init(id: "open", title: "Stop")]))
        }
        if let event = MeetingAlerts.shared.upcoming {
            let minutes = Int((event.start.timeIntervalSince(now) / 60).rounded(.up))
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
        return list
    }

    /// One second while a clock is shown; otherwise the sources' own
    /// notifications are enough.
    private func updateTimer() {
        let needsSeconds = activities.contains { $0.kind == .focus || $0.kind == .recording || $0.kind == .timer }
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
        case .recording:
            Task { @MainActor in
                do { _ = try await ScreenRecordingService.shared.stopRecording() }
                catch { GestureHUD.shared.show(title: "Recording", detail: error.localizedDescription) }
            }
        case .classSoon:
            if let event = MeetingAlerts.shared.upcoming { MeetingAlerts.open(event) }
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
            break
        }
        setHovering(false)
    }

    private func setHovering(_ value: Bool) {
        guard value != hovering else { return }
        hovering = value
        layout()
    }

    // MARK: Window

    /// The display with a notch, else the one with the menu bar.
    private var screen: NSScreen? {
        NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.screens.first
    }

    private var rowCount: Int { AOMIslandModel.expanded(activities).rows.count }

    private func layout() {
        let current = mode
        guard current != .hidden, let screen else {
            stopHoverTracking()
            hovering = false
            // Let the island shrink into the notch before the panel goes.
            if let panel, panel.isVisible, hideWork == nil {
                let work = DispatchWorkItem { [weak self] in
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        self.hideWork = nil
                        if self.mode == .hidden, let panel = self.panel { panel.orderOut(nil) }
                    }
                }
                hideWork = work
                DispatchQueue.main.asyncAfter(deadline: .now() + AOMMotion.islandEndSeconds, execute: work)
            }
            return
        }
        hideWork?.cancel()
        hideWork = nil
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
        startHoverTracking()
    }

    /// The pointer is read ten times a second while the island shows, since
    /// the panel lets clicks through and so gets no hover of its own.
    private func startHoverTracking() {
        guard hoverTimer == nil else { return }
        let timer = Timer(timeInterval: 0.1, repeats: true) { _ in
            MainActor.assumeIsolated { AOMIslandController.shared.trackPointer() }
        }
        RunLoop.main.add(timer, forMode: .common)
        hoverTimer = timer
    }

    private func stopHoverTracking() {
        hoverTimer?.invalidate()
        hoverTimer = nil
    }

    private func trackPointer() {
        guard !activities.isEmpty else {
            if hovering { setHovering(false) }
            return
        }
        let point = geometry.local(NSEvent.mouseLocation)
        let zone = geometry.hoverZone(hovering ? .expanded : mode, rows: rowCount).insetBy(dx: -2, dy: -2)
        let inside = zone.contains(point)
        if inside != hovering { setHovering(inside) }
    }

    private func makePanel() -> AOMIslandPanel {
        let panel = AOMIslandPanel()
        let host = AOMIslandHostingView(rootView: AOMIslandView(controller: self))
        host.sizingOptions = []
        panel.contentView = host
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
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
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
