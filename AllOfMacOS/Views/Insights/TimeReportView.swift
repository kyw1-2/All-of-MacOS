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

    private var days: Int {
        switch period {
        case .day: return 1
        case .week: return 7
        case .all: return 90
        }
    }

    private var question: TimeReportFigures.Question {
        .init(days: days, projects: tracker.projects, erasures: tracker.erasures, isTracking: enabled)
    }

    var body: some View {
        let sums = figures.sums
        let total = sums?.total ?? 0
        let projects = sums.map { TimeReport.byProject($0, projects: tracker.projects) } ?? []
        AOMPage {
            AOMPageHeader(!enabled ? "Time tracking is off" : sums == nil ? "Reading your days…"
                                  : total > 0 ? "\(TimeReport.duration(total)) tracked" : "Nothing tracked yet",
                          subtitle: enabled ? "\(period.rawValue) · idle after \(Int(idleMinutes)) min is left out"
                                            : "Turn it on to see which apps your time goes to. It stays on this Mac.",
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
            if let sums, total > 0 {
                let apps = TimeReport.byApp(sums)
                categoryBar(TimeReport.byCategory(sums, categories: tracker.categories), total: total)
                AOMSection("Apps", detail: "\(apps.count)") {
                    ForEach(apps.prefix(15)) { row in appRow(row, total: total) }
                }
            }
            AOMSection("Tracking") {
                AOMToggleRow("Record window titles", isOn: $titles)
                    .help("Lets projects match a document or web page title. Needs Accessibility.")
                AOMSettingRow("Ignore idle time after") {
                    Stepper("\(Int(idleMinutes)) min", value: $idleMinutes, in: 1...30)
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
                        Button { tracker.projects.removeAll { $0.id == project.id } } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless).accessibilityLabel("Remove \(project.name)")
                    }
                }
                TimeProjectAddRow { tracker.projects.append($0) }
            }
            AOMSection("Data") {
                HStack {
                    Button("Export CSV…", action: export).disabled(total <= 0)
                    Button("Show Files") { NSWorkspace.shared.open(TimeTracker.directory) }
                    Spacer()
                    Button("Erase All…", role: .destructive) { confirmingErase = true }
                }
            }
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
        .padding(AOMSpace.x4)
        .aomObjectCard()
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

    private func appRow(_ row: TimeReport.Row, total: TimeInterval) -> some View {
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
                Button("Don't Track This App") {
                    var list = UserDefaults.standard.stringArray(forKey: TimeTracker.Key.excluded) ?? []
                    if !list.contains(row.id) { list.append(row.id) }
                    UserDefaults.standard.set(list, forKey: TimeTracker.Key.excluded)
                }
            } label: {
                Text((tracker.categories[row.id] ?? .neutral).title).font(AOMFont.caption)
            }
            .menuStyle(.borderlessButton).fixedSize()
            Text(TimeReport.duration(row.seconds)).monospacedDigit().frame(minWidth: 80, alignment: .trailing)
            Text((row.seconds / max(total, 1)).formatted(.percent.precision(.fractionLength(0))))
                .monospacedDigit().foregroundStyle(AOMColor.textGuide).frame(width: 44, alignment: .trailing)
        }
    }

    private func export() {
        let segments = tracker.segments(on: TimeTracker.dayKeys(days, now: Date())).flatMap { $0 }
        let panel = AOMFilePicker.save(name: "AOM Time \(TimeTracker.dayKey(Date())).csv", types: [.commaSeparatedText])
        guard AOMOverlayActivation.runModal(panel) == .OK, let url = panel.url else { return }
        try? TimeReport.csv(segments, projects: tracker.projects).write(to: url, atomically: true, encoding: .utf8)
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
