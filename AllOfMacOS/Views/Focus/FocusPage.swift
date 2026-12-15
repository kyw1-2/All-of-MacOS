import AOMCore
import SwiftUI

/// The Focus page (design-3.4.0 b.2, settings-style): break reminders, idle
/// apps and memory, and the activity log. 7.58: the session timer is gone.
/// Removing a list item never asks; the toast and ⌘Z undo it.
struct FocusPage: View {
    @ObservedObject private var settings = FocusModule.environment.settings
    @ObservedObject private var lists = FocusModule.environment.lists
    @ObservedObject private var idle = FocusModule.environment.idleApps
    @ObservedObject private var activity = FocusModule.environment.activity
    @StateObject private var toast = AOMToastModel()
    @Environment(\.undoManager) private var undoManager

    init() {}

    var body: some View {
        // When the page is selected, unless it was in the last few seconds.
        page.aomPageLifecycle(minimumInterval: 5, onActivate: { idle.refreshPressure() })
    }

    private var page: some View {
        AOMPage {
            // 7.2.3 (audit B08): a Focus file that couldn't be read is kept, never replaced.
            ForEach([lists.problem, activity.problem].compactMap { $0 }, id: \.file) { problem in
                AOMNotice(problem.blocksSaving ? .error : .warning, problem.title, detail: problem.detail) {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([problem.file]) }
                }
            }
            FocusNextBreak(settings: settings, reminders: FocusModule.environment.reminders)
            FocusRemindersSection(settings: settings)
            FocusIdleAppsSection(idle: idle, lists: lists, settings: settings, remove: removeIdleRule)
                .id("focus.idle")
            FocusMemorySection(idle: idle, settings: settings, activity: activity)
                .id("focus.memory")
            // A section with nothing in it stays away until it has something
            // (DESIGN.md, Content).
            if !activity.items.isEmpty {
                AOMLogSection("Activity", entries: activity.items.map(\.logEntry), limit: 6, emptySymbol: "list.bullet.rectangle",
                              emptyMessage: "No Focus activity yet.",
                              clear: { activity.clear() })
            }
        }
        .aomPage("Focus")
        .aomToast(toast)
    }

    private func removeIdleRule(_ rule: FocusIdleRule) {
        guard let index = lists.lists.idleRules.firstIndex(where: { $0.id == rule.id }) else { return }
        AOMUndo.perform("Remove Rule", undoManager: undoManager, perform: {
            lists.removeIdleRule(rule.id)
        }, revert: {
            lists.insertIdleRule(rule, at: index)
        })
        toast.show("Removed \(rule.name)", action: { undoManager?.undo() })
    }
}

/// 7.68 (redesign P2): the next break, large, while a reminder is on; with
/// both off, what a reminder does and the switch to start one. Read once a
/// minute from the reminders' own schedule.
struct FocusNextBreak: View {
    @ObservedObject var settings: FocusSettingsStore
    let reminders: FocusReminderController
    @State private var isVisible = false

    var body: some View {
        Group {
            if isVisible && (settings.settings.eyeBreaksEnabled || settings.settings.standBreaksEnabled) {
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
        } else {
            HStack(spacing: AOMSpace.x3) {
                Image(systemName: "eye")
                    .font(AOMFont.title)
                    .foregroundStyle(AOMColor.textGuide)
                    .frame(width: AOMIcon.hitArea)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                    Text("No break reminders").font(AOMFont.section)
                    Text("Every 20 minutes at the screen, look 20 feet away for 20 seconds.")
                        .aomText(AOMFont.callout, AOMColor.textGuide)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: AOMSpace.x2)
                if reminders.moduleOn {
                    Button("Turn On Eye Breaks") { settings.settings.eyeBreaksEnabled = true }
                        .aomPrimaryButton()
                }
            }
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
        return minutes < 60 ? "in \(minutes) min" : "in \(minutes / 60) h \(minutes % 60) min"
    }
}

struct FocusRemindersSection: View {
    @ObservedObject var settings: FocusSettingsStore
    static let standChoices = [30, 45, 50, 60, 90]

    var body: some View {
        let options = settings.settings
        AOMSection("Break Reminders", help: "Reminders wait while AOM is paused. Time away from the Mac (five minutes without input, sleep or a locked screen) counts as a break.") {
            AOMToggleRow("Eye breaks", detail: "Every 20 minutes, look 20 feet away for 20 seconds", symbol: "eye",
                         isOn: $settings.settings.eyeBreaksEnabled)
            AOMToggleRow("Stand-up reminders", detail: "After \(options.standMinutes) min at the screen", symbol: "figure.stand",
                         isOn: $settings.settings.standBreaksEnabled)
            AOMSettingRow("Remind after", indent: true) {
                AOMPicker("Remind after", selection: $settings.settings.standMinutes, Self.standChoices, id: \.self) { Text("\($0) min").tag($0) }
            }
            .disabled(!options.standBreaksEnabled)
        }
    }
}
