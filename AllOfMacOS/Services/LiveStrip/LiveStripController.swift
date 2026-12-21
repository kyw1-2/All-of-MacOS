import AOMCore
import AppKit
import Combine
import SwiftUI

/// 8.18 (spec UI 1; NotchNook, Notch Space, Dynamic Island): one band for
/// what runs now — a Focus round, a screen recording, a Paste Runbook, the
/// next class or meeting, coding agents. It hangs from the notch on a Mac
/// that has one (its top part exactly the notch's width, so no menu bar item
/// beside the notch is covered) and is a pill under the menu bar's centre
/// elsewhere. Collapsed it says the most urgent line; with the pointer on it,
/// it opens to four. Nothing running, no band. Screen recordings and
/// screenshots never show it (`sharingType = .none`, like AOM's HUDs).
@MainActor
final class LiveStripController: ObservableObject {
    static let shared = LiveStripController()
    static let enabledKey = "AOMLiveStrip.enabled"

    /// On unless turned off in Settings › Menu Bar.
    static var isEnabled: Bool {
        get { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: enabledKey)
            shared.refresh()
        }
    }

    @Published private(set) var items: [LiveStripItem] = []
    @Published var expanded = false
    @Published private(set) var geometry = LiveStripGeometry(frame: .zero, notchHeight: 0, notchWidth: 0)

    private var panel: LiveStripPanel?
    private var observers: [AnyCancellable] = []
    private var secondTimer: Timer?
    private var collapseWork: DispatchWorkItem?
    private var started = false

    /// Called once at launch.
    func start() {
        guard !started, !PresetManager.isRunningTests, !PresetManager.isUIPreview else { return }
        started = true
        let center = NotificationCenter.default
        let names: [Notification.Name] = [FocusSession.didChange, AgentAlerts.didChange, MeetingAlerts.didUpdate,
                                          NSApplication.didChangeScreenParametersNotification]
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

    /// Reads every source again and shows, resizes or hides the band.
    func refresh() {
        guard started else { return }
        let now = Date()
        let next = Self.isEnabled ? gather(now: now) : []
        if next != items { items = next }
        updateTimer()
        layout()
    }

    // MARK: Sources

    private func gather(now: Date) -> [LiveStripItem] {
        var list: [LiveStripItem] = []
        for line in AgentAlerts.shared.board.lines {
            let kind: LiveStripItem.Kind
            switch line.signal.state {
            case .waiting: kind = .agentWaiting
            case .done: kind = .agentDone
            case .working, .clear: kind = .agentWorking
            }
            list.append(LiveStripItem(
                id: "agent." + line.id, kind: kind,
                symbol: kind == .agentWaiting ? "hand.raised.fill" : kind == .agentDone ? "checkmark.circle.fill" : "ellipsis.circle",
                title: line.signal.agentName,
                detail: [line.signal.state.words, line.place].filter { !$0.isEmpty }.joined(separator: AOMMeta.separator),
                actionTitle: "Show \(line.host ?? "the terminal")", since: line.since))
        }
        let recorder = ScreenRecordingService.shared
        if recorder.isRecording {
            list.append(LiveStripItem(id: "recording", kind: .recording, symbol: recorder.isPaused ? "pause.circle.fill" : "record.circle.fill",
                                      title: recorder.isPaused ? "REC paused" : "REC",
                                      detail: LiveStripModel.clock(recorder.elapsedSeconds),
                                      actionTitle: "Stop Recording"))
        }
        if let event = MeetingAlerts.shared.upcoming {
            let minutes = Int((event.start.timeIntervalSince(now) / 60).rounded(.up))
            if minutes <= 10 {
                list.append(LiveStripItem(id: "meeting." + MeetingAlerts.key(event), kind: minutes <= 10 ? .meetingSoon : .meeting,
                                          symbol: "calendar",
                                          title: MenuBarTokenLine.cut(event.title, to: 22),
                                          detail: minutes <= 0 ? "Now" : "In \(minutes) min",
                                          actionTitle: event.meetingLink == nil ? "Open in Calendar" : "Join"))
            }
        }
        let focus = FocusSession.shared
        if let run = focus.run {
            let awaits = focus.awaitsNextRound
            list.append(LiveStripItem(
                id: "focus", kind: run.phase.isBreak ? .focusBreak : .focus,
                symbol: run.phase.isBreak ? "cup.and.saucer.fill" : "moon.fill",
                title: awaits ? "Break over" : run.phase.title,
                detail: awaits ? "Start round \(run.round)" : [LiveStripModel.clock(Int(run.remaining(at: now).rounded(.up))),
                                                                  run.roundText, run.isPaused(at: now) ? "paused" : nil]
                    .compactMap { $0 }.joined(separator: AOMMeta.separator),
                progress: awaits ? 1 : run.progress(at: now),
                actionTitle: awaits ? "Start Round \(run.round)" : "Open Focus"))
        }
        let clipboard = ClipboardPanelController.shared.state
        if let runbook = clipboard.stackRunbook, !clipboard.stack.isEmpty {
            let total = clipboard.stackCompleted + clipboard.stack.count
            list.append(LiveStripItem(id: "runbook", kind: .runbook, symbol: "list.number",
                                      title: MenuBarTokenLine.cut(runbook.name, to: 22),
                                      detail: "\(min(clipboard.stackCompleted + 1, total)) of \(total)",
                                      progress: total > 0 ? Double(clipboard.stackCompleted) / Double(total) : nil,
                                      actionTitle: "Show Paste Stack"))
        }
        return list
    }

    /// One second while a clock is shown (focus, recording); otherwise the
    /// sources' own notifications are enough.
    private func updateTimer() {
        let needsSeconds = items.contains { [.focus, .focusBreak, .recording].contains($0.kind) }
        if needsSeconds, secondTimer == nil {
            let timer = Timer(timeInterval: 1, repeats: true) { _ in
                MainActor.assumeIsolated { LiveStripController.shared.refresh() }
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

    func activate(_ item: LiveStripItem) {
        switch item.kind {
        case .agentWaiting, .agentDone, .agentWorking:
            AgentAlerts.shared.open(String(item.id.dropFirst("agent.".count)))
        case .recording:
            Task { @MainActor in
                do { _ = try await ScreenRecordingService.shared.stopRecording() }
                catch { GestureHUD.shared.show(title: "Recording", detail: error.localizedDescription) }
            }
        case .meetingSoon, .meeting:
            if let event = MeetingAlerts.shared.upcoming { MeetingAlerts.open(event) }
        case .focus, .focusBreak:
            if FocusSession.shared.awaitsNextRound { FocusSession.shared.startNextRound() }
            else { AppDelegate.current?.showMainWindow(on: .focus) }
        case .runbook:
            ClipboardPanelController.shared.showStack(startCollecting: false)
        }
        setExpanded(false)
    }

    func dismissAgent(_ item: LiveStripItem) {
        guard item.id.hasPrefix("agent.") else { return }
        AgentAlerts.shared.dismiss(String(item.id.dropFirst("agent.".count)))
    }

    func setExpanded(_ open: Bool) {
        collapseWork?.cancel()
        if open {
            guard !expanded, items.count > 0 else { return }
            expanded = true
            layout()
        } else {
            // A short grace so a pointer passing over the edge doesn't flicker it.
            let work = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.expanded else { return }
                    self.expanded = false
                    self.layout()
                }
            }
            collapseWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
        }
    }

    // MARK: Window

    /// The display with a notch, else the one with the menu bar.
    private var screen: NSScreen? {
        NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.screens.first
    }

    static let rowHeight: CGFloat = 30
    static let collapsedHeight: CGFloat = 30
    static let pillWidth: CGFloat = 240
    static let openWidth: CGFloat = 340

    private func layout() {
        guard !items.isEmpty, let screen else {
            if let panel, panel.isVisible { AOMHUDWindow.dismiss(panel) }
            expanded = false
            return
        }
        let notched = screen.safeAreaInsets.top > 0
        let leftArea = screen.auxiliaryTopLeftArea?.width ?? 0
        let rightArea = screen.auxiliaryTopRightArea?.width ?? 0
        let notchWidth = notched ? max(0, screen.frame.width - leftArea - rightArea) : 0
        let shown = expanded ? LiveStripModel.expanded(items) : ([LiveStripModel.collapsed(items)].compactMap { $0 }, 0)
        let bodyHeight = expanded
            ? CGFloat(shown.0.count) * Self.rowHeight + (shown.1 > 0 ? Self.rowHeight * 0.7 : 0) + AOMSpace.x2
            : Self.collapsedHeight
        let bodyWidth = expanded ? Self.openWidth : (notched ? max(notchWidth, 160) : Self.pillWidth)
        let next = LiveStripGeometry.place(screen: screen.frame, visibleTop: screen.visibleFrame.maxY,
                                           safeTop: notched ? screen.safeAreaInsets.top : 0,
                                           leftArea: leftArea, rightArea: rightArea,
                                           body: CGSize(width: bodyWidth, height: bodyHeight))
        if next != geometry { geometry = next }
        let panel = self.panel ?? makePanel()
        self.panel = panel
        if panel.frame != next.frame { panel.setFrame(next.frame, display: true) }
        if !panel.isVisible { AOMHUDWindow.present(panel) }
    }

    private func makePanel() -> LiveStripPanel {
        let panel = LiveStripPanel()
        let host = LiveStripHostingView(rootView: LiveStripView(controller: self))
        host.controller = self
        host.sizingOptions = []
        panel.contentView = host
        return panel
    }
}

/// Borderless, never key, above the menu bar so it can sit in the notch;
/// left out of screenshots and recordings.
final class LiveStripPanel: NSPanel {
    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 200, height: 30), styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: true)
        AOMHUDWindow.configure(self)
        isFloatingPanel = true
        level = .statusBar
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        becomesKeyOnlyIfNeeded = true
        sharingType = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        title = "Live Strip"
        setAccessibilityRole(.group)
        setAccessibilityLabel("Live Strip")
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}
