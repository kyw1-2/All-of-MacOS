import AOMCore
import SwiftUI

/// Each kind of Focus work has a visible destination, rather than placing
/// a session, independent timers, automatic app actions and history in one
/// long settings wall. The session and running timers remain reachable when
/// another area is selected. Underlying Focus settings and actions are unchanged.
enum FocusWorkspaceArea: String, CaseIterable, Hashable {
    case session = "Session", timers = "Timers", reminders = "Break Reminders", apps = "Apps & Memory", activity = "Activity"
    var title: String {
        switch self {
        case .session: "Focus session"
        case .timers: "Quick timers"
        case .reminders: "Break reminders"
        case .apps: "Apps, memory & privacy"
        case .activity: "Focus activity"
        }
    }
    var description: String {
        switch self {
        case .session: "Plan focused rounds and breaks. During focus, distracting apps are hidden, not quit."
        case .timers: "Start an independent timer that rings without hiding apps or interrupting a focus session."
        case .reminders: "Schedule eye breaks and stand-up reminders. They do not start a focus session."
        case .apps: "Choose when apps may hide or quit, manage memory, and configure camera and microphone alerts."
        case .activity: "Review completed rounds and recorded Focus actions."
        }
    }
    /// Existing isolated preview routes still open the section they name.
    static func initial(previewSection: String?, scrollsToBottom: Bool) -> Self {
        if previewSection == "focus.idle" || previewSection == "focus.memory" { return .apps }
        if scrollsToBottom { return .activity }
        return .session
    }
}
struct FocusPage: View {
    private let settings = FocusModule.environment.settings
    @ObservedObject private var lists = FocusModule.environment.lists
    private let idle = FocusModule.environment.idleApps
    @ObservedObject private var activity = FocusModule.environment.activity
    @ObservedObject private var notes = FocusNotes.shared
    @StateObject private var toast = AOMToastModel()
    @ObservedObject private var timers = AOMTimers.shared
    @State private var sessionRevision = 0
    @State private var area: FocusWorkspaceArea = {
#if DEBUG || AOM_INTERNAL_PREVIEWS
        FocusWorkspaceArea.initial(previewSection: AOMPreviewHooks.section, scrollsToBottom: AOMPreviewHooks.scrollAnchor == .bottom)
#else
        .session
#endif
    }()
    @Environment(\.undoManager) private var undoManager

    init() {}

    var body: some View {
        let _ = sessionRevision
        VStack(spacing: 0) {
            navigation
            AOMPage {
                // A damaged Focus file stays visible regardless of the area.
                ForEach([lists.problem, activity.problem, notes.problem].compactMap { $0 }, id: \.file) { problem in
                    AOMNotice(problem.blocksSaving ? .error : .warning, problem.title, detail: problem.detail) {
                        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([problem.file]) }
                    }
                }
                Text(area.title)
                    .aomText(AOMFont.toolTitle, AOMColor.text)
                    .accessibilityAddTraits(.isHeader)
                switch area {
                case .session:
                    FocusSessionSection()
                case .timers:
                    AOMTimersSection()
                case .reminders:
                    FocusNextBreak(settings: settings, reminders: FocusModule.environment.reminders)
                    FocusRemindersSection(settings: settings)
                case .apps:
                    FocusIdleAppsSection(idle: idle, lists: lists, settings: settings, remove: removeIdleRule)
                        .id("focus.idle")
                    FocusMemorySection(idle: idle, settings: settings, activity: activity)
                        .id("focus.memory")
                    FocusInUseSection()
                case .activity:
                    FocusActivitySummary(notes: notes)
                    AOMLogSection("App & Memory Activity", entries: activity.items.map(\.logEntry), limit: 6,
                                  emptySymbol: "list.bullet.rectangle", emptyMessage: "No Focus activity yet.",
                                  clear: { activity.clear() })
                }
            }
            .id(area)
        }
        // The page's own observation is needed only while its app/memory
        // rows are visible. This does not turn off any configured rules.
        .aomVisibleTask(id: AreaDemand(area: area, rules: lists.lists.idleRules.map(\.bundleID))) {
            guard area == .apps else { return }
            while !Task.isCancelled {
                idle.lookForPage()
                do { try await Task.sleep(for: .seconds(10)) } catch { return }
            }
        }
        .onAppear { notes.load() }
        .onReceive(NotificationCenter.default.publisher(for: FocusSession.didChange)) { _ in sessionRevision += 1 }
        .aomPage("Focus")
        .aomToast(toast)
    }

    private struct AreaDemand: Hashable {
        let area: FocusWorkspaceArea
        let rules: [String]
    }

    private var navigation: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            ViewThatFits(in: .horizontal) {
                Picker("Focus area", selection: $area) {
                    ForEach(FocusWorkspaceArea.allCases, id: \.self) { section in Text(section.rawValue).tag(section) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize(horizontal: true, vertical: false)
                .accessibilityLabel("Focus area")
                // macOS's capsule segmented control, with the same name
                // and selection in a narrow window.
                Picker("Focus area", selection: $area) {
                    ForEach(FocusWorkspaceArea.allCases, id: \.self) { section in Text(section.rawValue).tag(section) }
                }.pickerStyle(.menu)
            }
            Text(area.description)
                .aomText(AOMFont.body, AOMColor.textGuide)
                .fixedSize(horizontal: false, vertical: true)
            if area != .session, let run = FocusSession.shared.run {
                Button { area = .session } label: {
                    Label(FocusSession.shared.awaitsNextRound ? "Focus: next round is waiting" : "Focus: \(run.phase.title) in progress",
                          systemImage: "timer")
                }.buttonStyle(AOMSoftButtonStyle())
                .accessibilityHint("Go to the running focus session")
            }
            if area != .timers, !timers.timers.isEmpty {
                Button("\(timers.timers.count) running or paused timer\(timers.timers.count == 1 ? "" : "s")", systemImage: "clock") { area = .timers }
                    .buttonStyle(AOMSoftButtonStyle())
                    .accessibilityHint("Go to quick timers")
            }
        }
        .padding(.horizontal, AOMSpace.pageMargin)
        .padding(.vertical, AOMSpace.x3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) { AOMDivider() }
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("focus.workspace", ["area": area.rawValue])
#endif
    }

    private func removeIdleRule(_ rule: FocusIdleRule) {
        guard let edit = FocusRuleRemoval(rule, store: lists) else {
            toast.show("The rule changed. Review it again.")
            return
        }
        let manager = undoManager
        AOMUndo.perform("Remove Rule", undoManager: manager, perform: edit.remove, revert: edit.restore)
        toast.show("Removed \(rule.name)", actionTitle: "Restore Rule", undoRegistered: true) { [weak toast, weak manager] in
            guard edit.canRestoreFromToast else {
                toast?.show("This rule changed or was already restored.")
                return
            }
            // Restore this rule, not whichever text field or other editor
            // happens to own the latest item on the window's undo stack.
            AOMUndo.perform("Restore Rule", undoManager: manager, perform: edit.restore, revert: edit.remove)
        }
    }
}

private struct FocusActivitySummary: View {
    @ObservedObject var notes: FocusNotes

    var body: some View {
        let week = FocusWeek.summary(notes.rounds, now: Date())
        AOMSection("Last 7 Days", detail: FocusDurationFormat.short(TimeInterval(week.minutes * 60))) {
            FocusWeekChart(days: FocusWeek.days(notes.rounds, now: Date()))
                .padding(AOMSpace.x4)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        AOMSection("Notes This Week", detail: week.notes.isEmpty ? nil : "\(week.notes.count)") {
            if week.notes.isEmpty {
                AOMInlineEmpty(symbol: "note.text", message: "Notes you choose to save after focus rounds appear here.")
            } else {
                ForEach(week.notes.prefix(5)) { note in
                    AOMSettingRow(note.text, detail: "\(note.ended.aomStamp) · \(note.minutes) min") { EmptyView() }
                }
            }
        }
    }
}

/// A toast and keyboard Undo may outlive the displayed rule. Preserve changes
/// to other rows, but do not remove an edited rule or restore a second rule for
/// the same app. A refused edit also retires its inverse.
@MainActor
final class FocusRuleRemoval {
    private let rule: FocusIdleRule
    private let index: Int
    private weak var store: FocusListsStore?
    private var removed = false
    private var restored = false

    init?(_ rule: FocusIdleRule, store: FocusListsStore) {
        let rules = store.lists.idleRules
        guard let index = rules.firstIndex(of: rule), rules.lazy.filter({ $0.id == rule.id }).count == 1 else { return nil }
        self.rule = rule
        self.index = index
        self.store = store
    }

    private var slotIsFree: Bool {
        guard let store else { return false }
        return !store.lists.idleRules.contains { $0.id == rule.id || $0.bundleID == rule.bundleID }
    }

    var canRestoreFromToast: Bool { removed && !restored && slotIsFree }

    func remove() {
        guard let store, !removed, store.lists.idleRules.filter({ $0.id == rule.id }) == [rule] else {
            self.store = nil
            return
        }
        removed = true
        store.removeIdleRule(rule.id)
    }

    func restore() {
        guard let store, removed, slotIsFree else {
            self.store = nil
            return
        }
        removed = false
        restored = true
        store.insertIdleRule(rule, at: index)
    }
}

/// A single schedule readout for enabled reminders. When neither is on,
/// the switches themselves are the invitation, not a duplicate primary CTA.
struct FocusNextBreak: View {
    @ObservedObject var settings: FocusSettingsStore
    let reminders: FocusReminderController
    @State private var isVisible = false

    var body: some View {
        if settings.settings.eyeBreaksEnabled || settings.settings.standBreaksEnabled {
            Group {
                if !reminders.moduleOn {
                    AOMNotice(.info, "Focus is off", detail: "Break reminders are saved until you turn Focus back on.") {
                        Button("Turn On") { _ = AOMModuleSwitches.shared.set(.focus, on: true) }
                    }
                } else if isVisible {
                    TimelineView(.everyMinute) { content(now: $0.date) }
                } else {
                    content(now: .now)
                }
            }
            .padding(.vertical, AOMSpace.x3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .bottom) { AOMDivider() }
            .aomOnPageVisibilityChange { isVisible = $0 }
        }
    }

    @ViewBuilder private func content(now: Date) -> some View {
        let due = Self.due(settings.settings, moduleOn: reminders.moduleOn, now: now) { reminders.nextDue($0) }
        if let next = due.first {
            HStack(alignment: .center, spacing: AOMSpace.x3) {
                Image(systemName: next.kind.symbol)
                    .font(AOMFont.title)
                    .foregroundStyle(AOMColor.textSecondary)
                    .frame(width: AOMIcon.hitArea)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                    Text(next.kind == .eyes ? "Next eye break" : "Next stand-up")
                        .aomText(AOMFont.callout, AOMColor.textGuide)
                    if let later = due.dropFirst().first, !reminders.isPaused {
                        Text("\(later.kind == .eyes ? "Eye break" : "Stand-up") \(Self.remaining(later.date, now: now))")
                            .aomText(AOMFont.callout.monospacedDigit(), AOMColor.textGuide)
                    }
                }
                Spacer(minLength: AOMSpace.x3)
                Text(reminders.isPaused ? "Paused with AOM" : Self.remaining(next.date, now: now))
                    .font(reminders.isPaused ? AOMFont.section : AOMFont.focusNumber)
                    .monospacedDigit()
                    .multilineTextAlignment(.trailing)
            }
            .accessibilityElement(children: .combine)
        }
    }

    /// The reminders that are on, soonest first. One whose schedule hasn't
    /// been read yet counts from now. Pure.
    static func due(_ options: FocusSettings, moduleOn: Bool, now: Date,
                    next: (FocusReminderKind) -> Date?) -> [(kind: FocusReminderKind, date: Date)] {
        guard moduleOn else { return [] }
        return FocusReminderKind.allCases.compactMap { kind -> (kind: FocusReminderKind, date: Date)? in
            let on = kind == .eyes ? options.eyeBreaksEnabled : options.standBreaksEnabled
            guard on else { return nil }
            let interval = kind == .eyes ? FocusReminderController.eyeInterval : TimeInterval(options.standMinutes) * 60
            return (kind, next(kind) ?? now.addingTimeInterval(interval))
        }
        .sorted { $0.date < $1.date }
    }

    /// "in 12 min", "in 1 h 5 min", "now".
    static func remaining(_ date: Date, now: Date) -> String {
        let minutes = Int((date.timeIntervalSince(now) / 60).rounded(.up))
        guard minutes > 0 else { return "now" }
        return "in \(FocusDurationFormat.short(TimeInterval(minutes * 60)))"
    }
}

/// Older settings can contain valid values between the listed presets.
/// Keep the current selection visible without changing the stored interval.
enum FocusIntervalChoices {
    static func including(_ current: Int?, in presets: [Int]) -> [Int] {
        guard let current, FocusIdleRule.minuteRange.contains(current), !presets.contains(current) else { return presets }
        return (presets + [current]).sorted()
    }
}

struct FocusRemindersSection: View {
    @ObservedObject var settings: FocusSettingsStore
    static let standChoices = [30, 45, 50, 60, 90]

    var body: some View {
        let options = settings.settings
        AOMModuleSection("Break Reminders", detail: options.eyeBreaksEnabled || options.standBreaksEnabled ? nil : "Off",
                   help: "Reminders wait while AOM is paused, and during a call, a presentation or a full-screen app. Time away from the Mac (five minutes without input, sleep or a locked screen) counts as a break.") {
            AOMToggleRow("Eye breaks", detail: "Every 20 minutes, look 20 feet away for 20 seconds", symbol: "eye",
                         isOn: $settings.settings.eyeBreaksEnabled)
            AOMToggleRow("Stand-up reminders", detail: "Take a moment to stand up and stretch", symbol: "figure.stand",
                         isOn: $settings.settings.standBreaksEnabled)
            AOMChoiceRow("Stand-up interval", symbol: "timer", indent: true, selection: $settings.settings.standMinutes,
                         FocusIntervalChoices.including(options.standMinutes, in: Self.standChoices).map { ($0, "\($0) min") })
            .disabled(!options.standBreaksEnabled)
        }
    }
}
