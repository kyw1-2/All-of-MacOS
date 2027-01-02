import AOMCore
import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The sums the report shows. 9.2 (re-review 13-5): the page went through all
/// of its days three times with every drawing, which each look at the app in
/// front and each letter typed into its fields caused.
@MainActor
final class TimeReportFigures: ObservableObject {
    struct Question: Equatable {
        let days: Int
        let projects: [TimeProject]
        let erasures: Int
        let isTracking: Bool
    }

    /// nil until the days are read and added up.
    @Published private(set) var sums: TimeReport.Sums?
    private var answered: Question?

    /// Adds up the days in the background, then today again every half minute
    /// (sooner while there is little to show) until it is cancelled.
    func follow(_ question: Question, in tracker: TimeTracker) async {
        if answered?.days != question.days || answered?.erasures != question.erasures { sums = nil }
        var earlier: (days: [String], sums: TimeReport.Sums)?
        while !Task.isCancelled {
            await tracker.readPastDays(question.days)
            guard !Task.isCancelled else { return }
            let keys = TimeTracker.dayKeys(question.days, now: Date()), days = Array(keys.dropFirst())
            let today = tracker.segments(on: Array(keys.prefix(1))), projects = question.projects
            // Finished days don't change: they are added up once.
            let finished = earlier?.days == days ? nil : tracker.segments(on: days)
            let added = await Task.detached(priority: .userInitiated) {
                (today: TimeReport.Sums(today.joined(), projects: projects),
                 finished: finished.map { TimeReport.Sums($0.joined(), projects: projects) })
            }.value
            guard !Task.isCancelled else { return }
            if let finished = added.finished { earlier = (days, finished) }
            let next = earlier.map { added.today.adding($0.sums) } ?? added.today
            if next != sums { sums = next }
            answered = question
            do { try await Task.sleep(for: .seconds(next.total < 600 ? 10 : 30), tolerance: .seconds(3)) } catch { return }
        }
    }
}

/// 7.25: Statistics › Time — where the time went (Qbserve). The figures
/// follow the page's period: Last 24 Hours = today, Last 7 Days, All Time =
/// the 90 days kept.
struct TimeReportView: View {
    let period: StatisticsView.Period
    @ObservedObject private var tracker = TimeTracker.shared
    @StateObject private var figures = TimeReportFigures()
    @AppStorage(TimeTracker.Key.enabled) private var enabled = false
    @AppStorage(TimeTracker.Key.titles) private var titles = true
    @AppStorage(TimeTracker.Key.idleMinutes) private var idleMinutes = 5.0
    @State private var confirmingErase = false
    @State private var showsAllApps = false
    @State private var showsDataManagement = false
    static let topApps = 15
    @Environment(\.undoManager) private var undoManager

    private var days: Int {
        switch period {
        case .day: return 1
        case .week: return 7
        case .all: return 90
        }
    }

    /// What the figures cover. 9.3.1: "Last 24 Hours" stood over today's alone,
    /// one hour's worth at one in the morning, and "All Time" over 90 days.
    private var span: String {
        switch period {
        case .day: return "Today"
        case .week: return "Last 7 days"
        case .all: return "Last 90 days"
        }
    }

    private var question: TimeReportFigures.Question {
        .init(days: days, projects: tracker.projects, erasures: tracker.erasures, isTracking: enabled)
    }

    var body: some View {
        let sums = figures.sums
        let total = sums?.total ?? 0
        let projects = sums.map { TimeReport.byProject($0, projects: tracker.projects) } ?? []
        let excluded = tracker.excluded
        AOMPage {
            AOMPageHeader(!enabled ? "Time tracking is off" : sums == nil ? "Reading your days…"
                                  : total > 0 ? "\(TimeReport.duration(total)) tracked" : "Nothing tracked yet",
                          subtitle: enabled ? "\(span) · idle after \(Int(idleMinutes)) min is left out"
                                            : "Turn it on to see which apps your time goes to. It stays on this Mac.",
                          status: enabled && tracker.isPaused ? AOMStatus("Paused", tone: .neutral) : nil,
                          help: "AOM notes which app is in front (and its window title every 10 seconds, if you allow it). Idle time, the lock screen and apps you exclude are left out. Files live in Application Support › All of MacOS › TimeTracking; 90 days are kept.") {
                if enabled {
                    Button { tracker.isPaused.toggle() } label: {
                        Label(tracker.isPaused ? "Resume" : "Pause",
                              systemImage: tracker.isPaused ? "play.fill" : "pause.fill")
                    }
                    .help(tracker.isPaused ? "Resume time tracking" : "Pause time tracking")
                }
                Toggle("Track the app in front", isOn: Binding(get: { enabled }, set: { tracker.setEnabled($0); enabled = $0 }))
                    .toggleStyle(.switch)
            }
            if !enabled {
                Text(titles ? "Tracking saves app names and window titles on this Mac for up to 90 days."
                            : "Tracking saves app names on this Mac for up to 90 days.")
                    .aomText(AOMFont.body, AOMColor.textGuide)
            }
            if enabled && tracker.isPaused {
                AOMNotice(.info, "Tracking is paused", detail: "Previously recorded app time remains visible. Resume to record new activity.")
            }
            if let sums, total > 0 {
                let apps = TimeReport.byApp(sums)
                AOMSectionTitle("Time by Category", detail: span)
                categoryBar(TimeReport.byCategory(sums, categories: tracker.categories), total: total)
                AOMSection("Apps", detail: "\(apps.count)", accessory: {
                    // 9.5.9: the sixteenth and on were counted, and out of reach.
                    if apps.count > Self.topApps {
                        Button(showsAllApps ? "Show Top \(Self.topApps)" : "Show All") { showsAllApps.toggle() }
                            .controlSize(.small)
                            .accessibilityLabel(showsAllApps ? "Show the top \(Self.topApps) apps" : "Show all \(apps.count) apps")
                    }
                }) {
                    ForEach(showsAllApps ? apps[...] : apps.prefix(Self.topApps)) { row in appRow(row, total: total, isExcluded: excluded.contains(row.id)) }
                }
            }
            AOMModuleSection("Tracking") {
                AOMToggleRow("Record window titles", symbol: "macwindow", isOn: $titles)
                    .help("Lets projects match a document or web page title. Needs Accessibility.")
                AOMSettingRow("Ignore idle time after", symbol: "moon.zzz") {
                    Stepper("\(Int(idleMinutes)) min", value: $idleMinutes, in: 1...30)
                }
                if !excluded.isEmpty {
                    let left = excluded.map { (id: $0, name: AOMAppDisplayName.name($0)) }
                        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                    AOMSettingRow("Apps not tracked", detail: ListFormatter.localizedString(byJoining: left.map(\.name)), symbol: "eye.slash") {
                        Menu("Track Again") {
                            ForEach(left, id: \.id) { app in Button(app.name) { tracker.setExcluded(app.id, false) } }
                        }
                        .fixedSize()
                    }
                }
            }
            AOMSection("Projects", detail: projects.isEmpty ? nil : amountText(projects.reduce(0) { $0 + $1.amount })) {
                ForEach(tracker.projects) { project in
                    let figure = projects.first { $0.project.id == project.id }
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(project.name).font(AOMFont.body.weight(.medium))
                            Text("App or title contains “\(project.match)”" + (project.rate > 0 ? " · \(amountText(project.rate))/h" : ""))
                                .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                        }
                        Spacer()
                        Text(figure.map { TimeReport.duration($0.seconds) } ?? "—").monospacedDigit()
                        if let figure, figure.amount > 0 { Text(amountText(figure.amount)).monospacedDigit().foregroundStyle(AOMColor.textGuide) }
                        AOMIconButton("minus.circle", label: "Remove \(project.name)") { remove(project) }
                    }
                }
                TimeProjectAddRow { tracker.projects.append($0) }
            }
            AOMSection("Export Report", detail: span) {
                Menu("Export CSV") {
                    ForEach(TimeReport.Export.allCases, id: \.self) { kind in Button(kind.title) { export(kind) } }
                }
                .menuStyle(.aomSoft).fixedSize().disabled(total <= 0)
                .help(total > 0 ? "Saves what the figures above cover" : "Nothing is tracked in this period")
            } content: {
                Text("Exports use the chosen period. Tracking data stays on this Mac until you export it.")
                    .aomText(AOMFont.callout, AOMColor.textGuide)
                    .fixedSize(horizontal: false, vertical: true)
            }
            DisclosureGroup(isExpanded: $showsDataManagement) {
                AOMSection("Stored Tracking Data") {
                    AOMFlowLayout(spacing: AOMSpace.x2) {
                        Button("Show Files") {
                            // Gone after Erase All, and before the first day.
                            try? AOMAtomicFileStore.prepare(TimeTracker.directory)
                            NSWorkspace.shared.open(TimeTracker.directory)
                        }
                        Button("Erase All…", role: .destructive) { confirmingErase = true }
                    }
                }
            } label: {
                Text("Manage Tracking Data")
            }
            .disclosureGroupStyle(AOMDisclosureCardStyle(detail: "Open the records folder or erase recorded time"))
        }
        .aomVisibleTask(id: question) { await figures.follow(question, in: tracker) }
        .aomOnPageVisibilityChange { tracker.reportShows($0) }
        .onDisappear { tracker.reportShows(false) }
        .confirmationDialog("Erase all tracked time?", isPresented: $confirmingErase) {
            Button("Erase", role: .destructive) { tracker.eraseAll() }
        } message: { Text("Every recorded day is deleted. Projects and ratings stay.") }
    }

    private func amountText(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(2))) }

    private func categoryBar(_ totals: [TimeCategory: TimeInterval], total: TimeInterval) -> some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            GeometryReader { geometry in
                HStack(spacing: 2) {
                    ForEach(TimeCategory.allCases) { category in
                        let share = (totals[category] ?? 0) / max(total, 1)
                        if share > 0 {
                            RoundedRectangle(cornerRadius: 3, style: .continuous).fill(color(category))
                                .frame(width: max(2, geometry.size.width * share - 2))
                        }
                    }
                }
            }
            .frame(height: 24)
            HStack(spacing: AOMSpace.x4) {
                ForEach(TimeCategory.allCases) { category in
                    VStack(alignment: .leading, spacing: AOMSpace.x1) {
                        Label(category.title, systemImage: "circle.fill")
                            .aomText(AOMFont.callout.weight(.medium), color(category))
                        Text(TimeReport.duration(totals[category] ?? 0))
                            .font(AOMFont.metricLarge)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .padding(.vertical, AOMSpace.x2)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Time by category")
    }

    private func color(_ category: TimeCategory) -> Color {
        switch category {
        case .productive: return AOMColor.successText
        case .neutral: return AOMColor.textGuide
        case .distracting: return AOMColor.warningText
        }
    }

    /// ⌘Z brings it back with its rate, where it was.
    private func remove(_ project: TimeProject) {
        let tracker = self.tracker
        guard let index = tracker.projects.firstIndex(where: { $0.id == project.id }) else { return }
        AOMUndo.perform("Remove Project", undoManager: undoManager, perform: {
            tracker.projects.removeAll { $0.id == project.id }
        }, revert: {
            guard !tracker.projects.contains(where: { $0.id == project.id }) else { return }
            tracker.projects.insert(project, at: min(index, tracker.projects.count))
        })
    }

    private func appRow(_ row: TimeReport.Row, total: TimeInterval, isExcluded: Bool) -> some View {
        HStack(spacing: AOMSpace.x2) {
            if let icon = AOMIconCache.app(row.id) {
                Image(nsImage: icon).resizable().frame(width: 18, height: 18)
                    .accessibilityHidden(true)
            }
            Text(row.name).lineLimit(1)
            Spacer()
            Menu {
                ForEach(TimeCategory.allCases) { category in
                    Button(category.title) { tracker.categories[row.id] = category }
                }
                Divider()
                Button(isExcluded ? "Track This App Again" : "Don't Track This App") { tracker.setExcluded(row.id, !isExcluded) }
            } label: {
                Text(isExcluded ? "Not tracked" : (tracker.categories[row.id] ?? .neutral).title)
            }
            .menuStyle(.aomSoft).controlSize(.small).fixedSize()
            .help(isExcluded ? "\(row.name) isn't tracked any more; its earlier time stays" : "Rate \(row.name), or leave it out")
            Text(TimeReport.duration(row.seconds)).monospacedDigit().frame(minWidth: 80, alignment: .trailing)
            Text((row.seconds / max(total, 1)).formatted(.percent.precision(.fractionLength(0))))
                .monospacedDigit().foregroundStyle(AOMColor.textGuide).frame(width: 44, alignment: .trailing)
        }
    }

    private func export(_ kind: TimeReport.Export) {
        let days = self.days, tracker = self.tracker
        let panel = AOMFilePicker.save(name: "AOM Time \(TimeTracker.dayKey(Date())).csv", types: [.commaSeparatedText], message: kind.contents(span))
        guard AOMOverlayActivation.runModal(panel) == .OK, let url = panel.url else { return }
        Task {
            // 9.3.1: finished days are let go while nobody looks, and were
            // missing from a file saved before they had been read again.
            await tracker.readPastDays(days)
            let segments = tracker.segments(on: TimeTracker.dayKeys(days, now: Date())), projects = tracker.projects
            let failure = await Task.detached(priority: .userInitiated) { () -> String? in
                do {
                    let all = segments.flatMap { $0 }
                    let text = kind == .summary ? TimeReport.csv(TimeReport.Sums(all, projects: projects))
                        : TimeReport.csv(all, projects: projects, titles: kind == .sessionsWithTitles)
                    try text.write(to: url, atomically: true, encoding: .utf8)
                    return nil
                } catch { return error.localizedDescription }
            }.value
            if let failure {
                GestureHUD.shared.show(title: "Time Not Exported", detail: "\(url.lastPathComponent) could not be saved: \(failure)", kind: .failure)
            }
        }
    }
}

/// The row that adds a project. What is typed is its own until Add.
private struct TimeProjectAddRow: View {
    let add: (TimeProject) -> Void
    @State private var project = TimeProject(name: "", match: "")

    var body: some View {
        HStack {
            TextField("Project", text: $project.name).frame(maxWidth: 160)
            TextField("App or title contains", text: $project.match)
            TextField("Rate/h", value: $project.rate, format: .number).frame(width: 70)
            Button("Add") {
                add(project)
                project = TimeProject(name: "", match: "")
            }
            .disabled(project.name.trimmingCharacters(in: .whitespaces).isEmpty
                      || project.match.trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }
}
