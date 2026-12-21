import AOMCore
import SwiftUI

/// 8.18 (spec UI 8; Any Distance's share cards, Pulse's weekly report): the
/// last seven days on one card — what ran most, the time in Focus, and how
/// many automations didn't run at all, with a way to review them.
struct WeeklyRecapCard: View {
    @State private var recap: WeeklyRecap?

    var body: some View {
        Group {
            if let recap, recap.hasAnything {
                AOMSection("This Week", detail: recap.range) {
                    VStack(alignment: .leading, spacing: AOMSpace.x3) {
                        if !recap.top.isEmpty {
                            line("Ran most", recap.top.map { "\($0.name) \($0.count)×" }.joined(separator: ", "), symbol: "chart.bar")
                        }
                        line("Focus", recap.focusRounds == 0 ? "No rounds" :
                                "\(recap.focusRounds) round\(recap.focusRounds == 1 ? "" : "s") · \(FocusDurationFormat.short(TimeInterval(recap.focusMinutes * 60)))",
                             symbol: "moon")
                        HStack(alignment: .firstTextBaseline, spacing: AOMSpace.x2) {
                            line("Didn't run", "\(recap.idleTriggers) of \(recap.enabledTriggers) automations", symbol: "zzz")
                            Spacer(minLength: AOMSpace.x2)
                            if recap.idleTriggers > 0 {
                                Button("Review") { AppDelegate.current?.showMainWindow(on: .gestures) }
                                    .controlSize(.small)
                                    .help("Open Automation to turn off, move or reassign what you don't use")
                            }
                        }
                    }
                    .padding(AOMSpace.cardPadding)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .aomObjectCard()
                }
            }
        }
        .onAppear { recap = WeeklyRecap.make(now: Date()) }
    }

    private func line(_ title: String, _ value: String, symbol: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: AOMSpace.x2) {
            Image(systemName: symbol)
                .foregroundStyle(AOMColor.textSecondary)
                .frame(width: AOMSpace.x5)
                .accessibilityHidden(true)
            Text(title).aomText(AOMFont.callout, AOMColor.textGuide)
                .frame(minWidth: 84, alignment: .leading)
            Text(value).aomText(AOMFont.body, AOMColor.text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

struct WeeklyRecap: Equatable {
    struct Item: Equatable { var name: String; var count: Int }

    var range: String
    var top: [Item]
    var focusRounds: Int
    var focusMinutes: Int
    var idleTriggers: Int
    var enabledTriggers: Int

    var hasAnything: Bool { !top.isEmpty || focusRounds > 0 || enabledTriggers > 0 }

    @MainActor static func make(now: Date) -> WeeklyRecap {
        let start = now.addingTimeInterval(-7 * 86_400)
        let runs = GestureStatistics.shared.events.filter { $0.fired && $0.timestamp > start && $0.timestamp <= now }
        let triggers = (AppState.current?.currentPreset.triggers ?? []).filter(\.isEnabled)
        let names = Dictionary(triggers.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        return summarize(runs: runs, enabled: triggers.map(\.id), names: names,
                         focus: FocusNotes.shared.week, start: start, now: now)
    }

    /// Pure, for the tests.
    static func summarize(runs: [GestureEvent], enabled: [UUID], names: [UUID: String], focus: FocusWeek,
                          start: Date, now: Date) -> WeeklyRecap {
        var counts: [String: Int] = [:]
        for run in runs {
            let name = run.triggerID.flatMap { names[$0] } ?? run.triggerName ?? run.gesture
            counts[name, default: 0] += 1
        }
        let top = counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .prefix(3).map { Item(name: $0.key, count: $0.value) }
        let ran = Set(runs.compactMap(\.triggerID))
        let style = Date.FormatStyle(date: .abbreviated, time: .omitted)
        return WeeklyRecap(range: "\(start.formatted(style)) to \(now.formatted(style))", top: Array(top),
                           focusRounds: focus.sessions, focusMinutes: focus.minutes,
                           idleTriggers: enabled.filter { !ran.contains($0) }.count, enabledTriggers: enabled.count)
    }
}
