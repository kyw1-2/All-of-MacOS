import AOMCore
import AppKit
import Combine
import Foundation

/// What Today shows of the rest of AOM, made from what each part publishes.
/// 9.2 (re-review 15-10, 15-18): the page observed all of AOM's state, so each
/// letter typed into an automation drew it again, also behind another page,
/// and every four seconds it asked for the pauses, the microphone, the
/// modules and a clipboard manager's shortcut.
@MainActor
final class AOMTodayState: ObservableObject {
    /// Of the automations: the ones pinned to Today, and whether there are any.
    struct Automations: Equatable {
        let pinned: [Trigger]
        let isEmpty: Bool

        init(_ preset: Preset) {
            pinned = preset.triggers.filter(\.isFavorite)
            isEmpty = preset.triggers.isEmpty
        }
    }

    /// What the offer to turn on Drag to Snap is made from.
    struct Snapping: Equatable {
        let isOn: Bool
        let draft: SnapProfileDraft

        init(_ preset: Preset, displays: [String]) {
            isOn = preset.snappingEnabled
            draft = SnapProfileDraft(preset: preset, displays: displays)
        }
    }

    @Published private(set) var engineOn: Bool
    @Published private(set) var automations: Automations
    @Published private(set) var snapping: Snapping
    @Published private(set) var pause: TriggerSuppression.GlobalPause?
    @Published private(set) var micMuted: Bool
    /// What a module needs; none for one that works.
    @Published private(set) var attention: [AOMModule: String] = [:]
    /// Whether any automation has run on this Mac.
    @Published private(set) var hasFired: Bool
    /// The clipboard manager that takes Clipboard History's shortcut.
    @Published private(set) var conflict: ShortcutConflicts.Conflict?

    private var subscriptions: [AnyCancellable] = []
    private var looking: Task<Void, Never>?

    init(of appState: AppState) {
        engineOn = appState.globalEnabled
        automations = Automations(appState.currentPreset)
        snapping = Snapping(appState.currentPreset, displays: appState.displayIDs)
        pause = TriggerSuppression.shared.globalPause
        micMuted = MicMuteController.shared.isMuted
        hasFired = GestureStatistics.shared.totalFired > 0
        appState.$globalEnabled.removeDuplicates().assign(to: &$engineOn)
        appState.$currentPreset.map(Automations.init).removeDuplicates().assign(to: &$automations)
        appState.$currentPreset.combineLatest(appState.$displayIDs).map { Snapping($0, displays: $1) }
            .removeDuplicates().assign(to: &$snapping)
        MicMuteController.shared.$isMuted.removeDuplicates().assign(to: &$micMuted)
        GestureStatistics.shared.hasFiredPublisher.assign(to: &$hasFired)
        TriggerSuppression.shared.globalPauses
            .sink { [weak self] now in MainActor.assumeIsolated { if let self, self.pause != now { self.pause = now } } }
            .store(in: &subscriptions)
        for status in AOMModuleStatusBoard.all {
            let module = status.module
            status.$attention.removeDuplicates()
                .sink { [weak self] text in MainActor.assumeIsolated { self?.note(text, for: module) } }
                .store(in: &subscriptions)
        }
        let apps = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            apps.publisher(for: name)
                .filter { ShortcutConflicts.involves(($0.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier) }
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in MainActor.assumeIsolated { self?.lookForConflict() } }
                .store(in: &subscriptions)
        }
        NotificationCenter.default.publisher(for: ClipboardShortcuts.didChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.lookForConflict() } }
            .store(in: &subscriptions)
    }

    private func note(_ text: String?, for module: AOMModule) {
        let next = text.flatMap { $0.isEmpty ? nil : $0 }
        if attention[module] != next { attention[module] = next }
    }

    /// Asked for by the page when it is shown and when AOM comes forward (the
    /// other app's shortcut may have been changed meanwhile), and here when
    /// such an app starts or quits and when AOM's shortcut changes.
    func lookForConflict() {
        let shortcut = ClipboardShortcuts.shared.shortcut(for: .history)
        looking?.cancel()
        looking = Task { [weak self] in
            let found = await Task.detached(priority: .utility) {
                ShortcutConflicts.clipboardHistoryConflict(shortcut: shortcut)
            }.value
            guard !Task.isCancelled, let self, self.conflict != found else { return }
            self.conflict = found
        }
    }
}
