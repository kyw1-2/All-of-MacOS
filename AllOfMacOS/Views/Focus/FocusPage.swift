import AOMCore
import SwiftUI

/// The Focus page (design-3.4.0 b.2: status header + settings-style): the
/// session control with its ring and quick lengths, today's stats, what a
/// focus does, breaks and reminders, idle apps and memory, and the
/// activity log. Removing a list item never asks; the
/// toast and ⌘Z undo it.
struct FocusPage: View {
    @ObservedObject private var session = FocusModule.environment.session
    @ObservedObject private var settings = FocusModule.environment.settings
    @ObservedObject private var lists = FocusModule.environment.lists
    @ObservedObject private var idle = FocusModule.environment.idleApps
    @ObservedObject private var activity = FocusModule.environment.activity
    @StateObject private var toast = AOMToastModel()
    @Environment(\.undoManager) private var undoManager
    /// 7.36 (spec §12): breaks, focus rules, reminders and app lists fold here.
    @AppStorage("AOMFocusShowsSessionSettings") private var showsSettings = false

    init() {}

    var body: some View {
        // When the page is selected, unless it was in the last few seconds.
        page.aomPageLifecycle(minimumInterval: 5, onActivate: {
            session.tick()
            session.refreshStats()
            idle.refreshPressure()
        })
    }

    private var page: some View {
        AOMPage {
            // 7.36 (docs/AOM-7.33-Redesign-Spec-KO.md §12, UX-07): the session
            // is the page — the time left in the middle, today's sessions on
            // a band under it; what configures a session folds below.
            FocusStage(session: session, ticker: session.ticker, settings: settings)
            // One empty message: the band says "No sessions yet" and the stage
            // offers Start Focus, so no first-run sentence repeats them.
            FocusTodayBand(log: session.log)
            // 7.2.3 (audit B08): a Focus file that couldn't be read is kept, never replaced.
            ForEach([session.log.problem, lists.problem, activity.problem].compactMap { $0 }, id: \.file) { problem in
                AOMNotice(problem.blocksSaving ? .error : .warning, problem.title, detail: problem.detail) {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([problem.file]) }
                }
            }
            if FocusTodaySection.shows(session.stats) {
                FocusTodaySection(stats: session.stats)
            }
            DisclosureGroup(isExpanded: $showsSettings) {
                VStack(alignment: .leading, spacing: AOMSpace.sectionGap) {
                    FocusColumns {
                        FocusBreaksSection(settings: settings)
                    } trailing: {
                        FocusRemindersSection(settings: settings)
                    }
                    FocusDuringSection(settings: settings, lists: lists, session: session, removeDistraction: removeDistraction)
                        .id("focus.during")
                    FocusIdleAppsSection(idle: idle, lists: lists, settings: settings, remove: removeIdleRule)
                        .id("focus.idle")
                    FocusMemorySection(idle: idle, settings: settings, activity: activity)
                        .id("focus.memory")
                }
                .padding(.top, AOMSpace.x2)
            } label: {
                Text("Session Settings").font(AOMFont.section).foregroundStyle(AOMColor.text)
            }
            // A section with nothing in it stays away until it has something
            // (DESIGN.md, Content): no second "nothing yet" under the band.
            if !activity.items.isEmpty {
                AOMLogSection("Activity", entries: activity.items.map(\.logEntry), limit: 6, emptySymbol: "list.bullet.rectangle",
                              emptyMessage: "No Focus activity yet.",
                              clear: { activity.clear() })
            }
        }
        .aomPage("Focus")
        .aomToast(toast)
    }

    // MARK: Undoable removals

    private func removeDistraction(_ app: FocusAppRef) {
        guard let index = lists.lists.distractingApps.firstIndex(of: app) else { return }
        AOMUndo.perform("Remove \(app.name)", undoManager: undoManager, perform: {
            lists.removeDistraction(app.bundleID)
        }, revert: {
            if !lists.lists.distractingApps.contains(app) {
                lists.lists.distractingApps.insert(app, at: min(index, lists.lists.distractingApps.count))
            }
        })
        toast.show("Removed \(app.name)", action: { undoManager?.undo() })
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
