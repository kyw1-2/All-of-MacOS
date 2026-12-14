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
                Picker("Remind after", selection: $settings.settings.standMinutes) {
                    ForEach(Self.standChoices, id: \.self) { Text("\($0) min").tag($0) }
                }
            }
            .disabled(!options.standBreaksEnabled)
        }
    }
}
