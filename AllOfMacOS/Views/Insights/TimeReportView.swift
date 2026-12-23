import AOMCore
import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// 7.25: Statistics › Time — where the time went (Qbserve). The figures
/// follow the page's period: Last 24 Hours = today, Last 7 Days, All Time =
/// the 90 days kept.
struct TimeReportView: View {
    let period: StatisticsView.Period
    @ObservedObject private var tracker = TimeTracker.shared
    @AppStorage(TimeTracker.Key.enabled) private var enabled = false
    @AppStorage(TimeTracker.Key.titles) private var titles = true
    @AppStorage(TimeTracker.Key.idleMinutes) private var idleMinutes = 5.0
    @State private var confirmingErase = false
    @State private var newProject = TimeProject(name: "", match: "")

    private var days: Int {
        switch period {
        case .day: return 1
        case .week: return 7
        case .all: return 90
        }
    }

    var body: some View {
        // Observed: today's ledger republishes every sample; the days before
        // it are read once, when the page or the period asks for them.
        let segments = tracker.segments(days: days)
        let total = TimeReport.total(segments)
        let apps = TimeReport.byApp(segments)
        let categories = TimeReport.byCategory(segments, categories: tracker.categories)
        let projects = TimeReport.byProject(segments, projects: tracker.projects)
        let unread = tracker.unreadDays(days)
        AOMPage {
            AOMPageHeader(!enabled ? "Time tracking is off" : unread > 0 ? "Reading \(unread) day\(unread == 1 ? "" : "s")"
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
            // A sum with days missing would be a wrong one.
            if total > 0, unread == 0 {
                categoryBar(categories, total: total)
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
            AOMSection("Projects", detail: projects.isEmpty || unread > 0 ? nil : amountText(projects.reduce(0) { $0 + $1.amount })) {
                ForEach(tracker.projects) { project in
                    let figure = unread > 0 ? nil : projects.first { $0.project.id == project.id }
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
                HStack {
                    TextField("Project", text: $newProject.name).frame(maxWidth: 160)
                    TextField("App or title contains", text: $newProject.match)
                    TextField("Rate/h", value: $newProject.rate, format: .number).frame(width: 70)
                    Button("Add") {
                        tracker.projects.append(newProject)
                        newProject = TimeProject(name: "", match: "")
                    }
                    .disabled(newProject.name.trimmingCharacters(in: .whitespaces).isEmpty
                              || newProject.match.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            AOMSection("Data") {
                HStack {
                    Button("Export CSV…") { export(segments) }.disabled(segments.isEmpty || unread > 0)
                    Button("Show Files") { NSWorkspace.shared.open(TimeTracker.directory) }
                    Spacer()
                    Button("Erase All…", role: .destructive) { confirmingErase = true }
                }
            }
        }
        .aomVisibleTask(id: days) { await tracker.readPastDays(days) }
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
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: row.id) {
                Image(nsImage: AOMIconCache.file(url.path)).resizable().frame(width: 18, height: 18)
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

    private func export(_ segments: [TimeSegment]) {
        let panel = AOMFilePicker.save(name: "AOM Time \(TimeTracker.dayKey(Date())).csv", types: [.commaSeparatedText])
        guard AOMOverlayActivation.runModal(panel) == .OK, let url = panel.url else { return }
        try? TimeReport.csv(segments, projects: tracker.projects).write(to: url, atomically: true, encoding: .utf8)
    }
}
