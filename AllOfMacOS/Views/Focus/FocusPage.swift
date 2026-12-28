import AOMCore
import SwiftUI

/// The Focus page (design-3.4.0 b.2, settings-style): break reminders, idle
/// apps and memory, and the activity log. 7.58: the session timer is gone;
/// 8.18 brings back a session with a plan, a ring and a note per round.
/// Removing a list item never asks; the toast and ⌘Z undo it.
struct FocusPage: View {
    private let settings = FocusModule.environment.settings
    @ObservedObject private var lists = FocusModule.environment.lists
    private let idle = FocusModule.environment.idleApps
    @ObservedObject private var activity = FocusModule.environment.activity
    @ObservedObject private var notes = FocusNotes.shared
    @StateObject private var toast = AOMToastModel()
    @Environment(\.undoManager) private var undoManager

    init() {}

    var body: some View {
        AOMPage {
            // 7.2.3 (audit B08): a Focus file that couldn't be read is kept, never replaced.
            ForEach([lists.problem, activity.problem, notes.problem].compactMap { $0 }, id: \.file) { problem in
                AOMNotice(problem.blocksSaving ? .error : .warning, problem.title, detail: problem.detail) {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([problem.file]) }
                }
            }
            // 8.18 (spec UI 3): the session and its plan first, as the
            // page's object; the reminders and idle rules follow.
            FocusSessionSection()
            AOMTimersSection()
            FocusNextBreak(settings: settings, reminders: FocusModule.environment.reminders)
            FocusRemindersSection(settings: settings)
            FocusIdleAppsSection(idle: idle, lists: lists, settings: settings, remove: removeIdleRule)
                .id("focus.idle")
            FocusMemorySection(idle: idle, settings: settings, activity: activity)
                .id("focus.memory")
            FocusInUseSection()
            // A section with nothing in it stays away until it has something
            // (DESIGN.md, Content).
            if !activity.items.isEmpty {
                AOMLogSection("Activity", entries: activity.items.map(\.logEntry), limit: 6, emptySymbol: "list.bullet.rectangle",
                              emptyMessage: "No Focus activity yet.",
                              clear: { activity.clear() })
            }
        }
        // The idle apps and the memory section show what is read here; a rule
        // added is looked at right away.
        .aomVisibleTask(id: lists.lists.idleRules.map(\.bundleID)) {
            while !Task.isCancelled {
                idle.lookForPage()
                do { try await Task.sleep(for: .seconds(10)) } catch { return }
            }
        }
        .aomPage("Focus")
        .aomToast(toast)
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
            AOMSettingRow("Stand-up interval", symbol: "timer", indent: true) {
                AOMPopUp("Stand-up interval", selection: $settings.settings.standMinutes,
                          FocusIntervalChoices.including(options.standMinutes, in: Self.standChoices), id: \.self) {
                    Text("\($0) min").tag($0)
                }
            }
            .disabled(!options.standBreaksEnabled)
        }
    }
}
