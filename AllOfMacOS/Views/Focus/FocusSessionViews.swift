import AOMCore
import AppKit
import SwiftUI

/// The Focus page's session. 9.0 (second pass): one card with the clock as a
/// large ring while a round runs. 9.4: at rest it is the length on a ruler that
/// is pulled, and the plan as a sentence whose words are the choices; it was
/// sixteen buttons beside an empty ring.
struct FocusSessionSection: View {
    @State private var plan = FocusSession.plan
    @State private var tick = 0
    @State private var isVisible = false
    @State private var showPlanOptions = false

    var body: some View {
        let session = FocusSession.shared
        // The session isn't observed: a change is told and counted here.
        let _ = tick
        Group {
            if let run = session.run { running(run, awaits: session.awaitsNextRound) } else { idle }
        }
        .onReceive(NotificationCenter.default.publisher(for: FocusSession.didChange)) { _ in
            plan = FocusSession.plan
            tick += 1
        }
        .aomOnPageVisibilityChange { isVisible = $0 }
        // This edits the saved plan, not a running one. Its protection and
        // planned intervals are always visible above before the Start button.
        AOMSection(session.run == nil ? "Session Options" : "Options for the Next Session") {
            AOMDisclosureRows("Next-round and break settings",
                              detail: Self.optionsSummary(plan), isExpanded: $showPlanOptions) {
                if session.run != nil {
                    AOMChoiceRow("Protection", detail: plan.protection.detail, symbol: "shield", selection: binding(\.protection),
                                 FocusSessionPlan.Protection.allCases.map { ($0, $0.title) })
                }
                AOMToggleRow("Note after each round", detail: "One line, kept on this Mac", symbol: "square.and.pencil",
                             isOn: binding(\.asksForNote))
                AOMToggleRow("Start the next round by itself", detail: "Off: start each next round yourself after its break.",
                             symbol: "forward.end", isOn: binding(\.autoStartsNext))
                if plan.rounds > 1 {
                    AOMToggleRow("Long break after the last round", detail: "Apps stay available during the final break.",
                                 symbol: "cup.and.saucer", isOn: binding(\.longBreaksEnabled))
                    if plan.longBreaksEnabled {
                        AOMChoiceRow("Long break", symbol: "cup.and.saucer", selection: binding(\.longBreakMinutes),
                                     Array(Set([5, 10, 15, 20, 30, plan.longBreakMinutes])).sorted().map { ($0, "\($0) min") })
                    }
                }
            }
        }
    }

    /// The minimum durations reflect FocusRun.next, including its final long
    /// break. A manual next-round wait can take arbitrarily longer.
    static func focusMinutes(_ plan: FocusSessionPlan) -> Int { plan.focusMinutes * plan.rounds }
    static func breakMinutes(_ plan: FocusSessionPlan) -> Int {
        plan.breakMinutes * max(0, plan.rounds - 1) + (plan.rounds > 1 && plan.longBreaksEnabled ? plan.longBreakMinutes : 0)
    }
    static func finish(_ plan: FocusSessionPlan, from now: Date) -> Date {
        now.addingTimeInterval(Double(focusMinutes(plan) + breakMinutes(plan)) * 60)
    }
    static func finishCaption(_ plan: FocusSessionPlan) -> String {
        plan.rounds > 1 && !plan.autoStartsNext ? "Earliest finish" : "Estimated finish"
    }
    static func optionsSummary(_ plan: FocusSessionPlan) -> String {
        let rounds = plan.rounds > 1 ? (plan.autoStartsNext ? "Next rounds start automatically" : "Start next rounds manually") : "Single round"
        let note = plan.asksForNote ? "notes on" : "notes off"
        let longBreak = plan.rounds > 1 && plan.longBreaksEnabled ? " · \(plan.longBreakMinutes) min final break" : ""
        return rounds + " · " + note + longBreak
    }

    /// Pure: the clock in a sentence. VoiceOver read "42:10" as a number.
    static func spoken(_ run: FocusRun, now: Date, awaits: Bool) -> String {
        if awaits { return "Break over. Round \(run.round) waits for its start" }
        let left = FocusDurationFormat.spoken(run.remaining(at: now)) + " left"
        return run.phase.title + (run.isPaused(at: now) ? ", paused, " : ", ") + left
    }

    /// How long a round of the plan is, and when all of it would be done.
    private func planLine(now: Date) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: AOMSpace.x2) {
            Text("\(plan.focusMinutes)").aomText(AOMFont.ringClock, AOMColor.text).contentTransition(.numericText())
            VStack(alignment: .leading, spacing: AOMSpace.x1) {
                Text(plan.rounds == 1 ? "minutes" : "min per round")
                    .aomText(AOMFont.headline, AOMColor.text)
                Text(Self.finishCaption(plan) + " " + Self.finish(plan, from: now).aomTime)
                    .aomText(AOMFont.body.monospacedDigit(), AOMColor.textGuide)
            }
            Spacer(minLength: 0)
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }

    private var idle: some View {
        let start = { FocusSession.shared.startPlan() }
        return card {
            VStack(alignment: .leading, spacing: AOMSpace.x3) {
                if isVisible {
                    TimelineView(.everyMinute) { planLine(now: $0.date) }
                } else {
                    planLine(now: Date())
                }
                Text("\(Self.focusMinutes(plan)) min focus · \(Self.breakMinutes(plan)) min breaks")
                    .aomText(AOMFont.headline, AOMColor.text)
                    .fixedSize(horizontal: false, vertical: true)
                AOMTimeRuler(title: "Focus minutes per round", minutes: binding(\.focusMinutes), range: FocusSessionPlan.focusRange, submit: start)
                Text("Drag the ruler, use arrow keys or type the minutes.")
                    .aomText(AOMFont.callout, AOMColor.textGuide)
                // Labels are visible; choices no longer look like plain
                // prose. The saved value is included in every preset list.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: AOMSpace.x3) { planChoices }.fixedSize(horizontal: true, vertical: false)
                    VStack(alignment: .leading, spacing: AOMSpace.x2) { planChoices }
                }
                Divider()
                AOMChoiceRow("Protection", detail: plan.protection.detail, symbol: "shield", selection: binding(\.protection),
                             FocusSessionPlan.Protection.allCases.map { ($0, $0.title) })
                Text(Self.optionsSummary(plan))
                    .aomText(AOMFont.body, AOMColor.textGuide)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Spacer(minLength: 0)
                    Button(action: start) { Label("Start Focus", systemImage: "play.fill") }
                        .aomPrimaryButton()
                        .controlSize(.large)
                        .keyboardShortcut(.return, modifiers: [.command])
                        .accessibilityHint("Starts the selected focus plan now, with the shown protection.")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } side: { EmptyView() }
    }

    @ViewBuilder private var planChoices: some View {
        Picker("Rounds", selection: binding(\.rounds)) {
            ForEach(Array(FocusSessionPlan.roundsRange), id: \.self) { Text($0 == 1 ? "1 round" : "\($0) rounds").tag($0) }
        }.pickerStyle(.menu)
        Picker("Focus per round", selection: binding(\.focusMinutes)) {
            ForEach(Array(Set([25, 45, 50, 60, 90, 120, plan.focusMinutes])).sorted(), id: \.self) { Text("\($0) min").tag($0) }
        }.pickerStyle(.menu)
        if plan.rounds > 1 {
            Picker("Break between rounds", selection: binding(\.breakMinutes)) {
                ForEach(Array(Set([5, 10, 15, 20, plan.breakMinutes])).sorted(), id: \.self) { Text("\($0) min").tag($0) }
            }.pickerStyle(.menu)
        }
    }

    /// The clock of a round as it stands at `now`.
    private func face(_ run: FocusRun, now: Date, awaits: Bool) -> some View {
        face(progress: awaits ? 1 : run.progress(at: now), isBreak: run.phase.isBreak,
             clock: awaits ? "0:00" : AOMIslandModel.clock(Int(run.remaining(at: now).rounded(.up))),
             under: run.isPaused(at: now) ? Self.openWords(run) : "Until " + run.phaseEnd.aomTime,
             spoken: Self.spoken(run, now: now, awaits: awaits) +
                (run.isPaused(at: now) && !awaits ? ". Apps open temporarily; the timer keeps running." : ""))
    }

    static func openWords(_ run: FocusRun) -> String {
        run.pausedUntil.map { "Apps open until " + $0.aomTime } ?? "Apps open"
    }

    private func running(_ run: FocusRun, awaits: Bool) -> some View {
        let paused = run.isPaused(at: Date())
        return card {
            // The clock alone goes with the seconds. 9.2 (re-review 12-16): the
            // buttons and the week's chart were made again with each of them.
            if isVisible, !awaits {
                TimelineView(.periodic(from: .now, by: 1)) { face(run, now: $0.date, awaits: false) }
            } else {
                face(run, now: Date(), awaits: awaits)
            }
        } side: {
            VStack(alignment: .leading, spacing: AOMSpace.x4) {
                VStack(alignment: .leading, spacing: AOMSpace.x2) {
                    Text(awaits ? "Break over" : run.phase.title).aomText(AOMFont.focus, AOMColor.text)
                    if run.plan.rounds > 1 {
                        HStack(spacing: AOMSpace.x1 + AOMSpace.x0_5) {
                            ForEach(1...run.plan.rounds, id: \.self) { round in
                                Capsule().fill(round < run.round ? AnyShapeStyle(AOMTint.indigo.tile)
                                               : round == run.round ? AnyShapeStyle(AOMTint.indigo.bottomColor.opacity(0.5))
                                               : AnyShapeStyle(AOMColor.sunken))
                                    .frame(width: AOMSpace.x6, height: AOMSpace.x2)
                            }
                            Text("Round \(run.round) of \(run.plan.rounds)").aomText(AOMFont.callout, AOMColor.textGuide)
                                .padding(.leading, AOMSpace.x1)
                        }
                        .accessibilityElement(children: .combine)
                    }
                    let status = awaits ? "Waiting for you to start the next round."
                        : run.phase.isBreak ? "Apps are available during this break."
                        : paused ? "Apps are temporarily available. The timer keeps running."
                        : "Focus protection is active for distracting apps. Nothing is quit."
                    Text(status).aomText(AOMFont.body, AOMColor.textGuide).fixedSize(horizontal: false, vertical: true)
                    if run.plan.protection == .untilEnd {
                        Text("Runs until it ends. Quitting AOM or turning Focus off still stops it.")
                            .aomText(AOMFont.callout, AOMColor.textGuide).fixedSize(horizontal: false, vertical: true)
                    }
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: AOMSpace.x2) { runningControls(run, awaits: awaits, paused: paused) }
                        .fixedSize(horizontal: true, vertical: false)
                    VStack(alignment: .leading, spacing: AOMSpace.x2) { runningControls(run, awaits: awaits, paused: paused) }
                }
                .controlSize(.large)
            }
        }
    }

    @ViewBuilder private func runningControls(_ run: FocusRun, awaits: Bool, paused: Bool) -> some View {
        let session = FocusSession.shared
        if awaits {
            Button("Start Round \(run.round)") { session.startNextRound() }.aomPrimaryButton()
        }
        if session.canInterrupt {
            if run.phase == .focus, !awaits, !paused {
                Button("Open Apps for \(FocusSession.pauseMinutes) Min") { session.pause() }
                    .help("Blocked apps open for \(FocusSession.pauseMinutes) minutes. The timer goes on.")
            } else if paused, !awaits {
                Button("Block Apps Again") { session.resumeBlocking() }
            }
            Button("End Session") { session.stop(announce: true) }
        }
    }

    /// The ring with its clock.
    private func face(progress: Double, isBreak: Bool, clock: String, under: String, spoken: String) -> some View {
        ZStack {
            FocusRing(progress: progress, lineWidth: 16, isBreak: isBreak)
            VStack(spacing: AOMSpace.x0_5) {
                Text(clock).aomText(AOMFont.ringClock, AOMColor.text).lineLimit(1).minimumScaleFactor(0.6)
                    .contentTransition(.numericText(countsDown: true))
                Text(under).aomText(AOMFont.body, AOMColor.textGuide)
            }
            .padding(.horizontal, AOMSpace.x6)
        }
        .frame(width: AOMSize.focusRing, height: AOMSize.focusRing)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
        .accessibilityAddTraits(.updatesFrequently)
    }

    private func card<Face: View, Side: View>(@ViewBuilder face: () -> Face, @ViewBuilder side: () -> Side) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: AOMSpace.x6) {
                face()
                side()
            }
            VStack(alignment: .leading, spacing: AOMSpace.x4) {
                face()
                side()
            }
        }
        .padding(.horizontal, AOMSpace.x5)
        .padding(.vertical, AOMSpace.x4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .aomCardBackground()
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("focus.session", ["running": FocusSession.shared.run != nil, "minutes": plan.focusMinutes, "rounds": plan.rounds])
#endif
    }

    private func binding<Value>(_ path: WritableKeyPath<FocusSessionPlan, Value>) -> Binding<Value> {
        Binding(get: { plan[keyPath: path] }, set: { value in
            plan[keyPath: path] = value
            FocusSession.plan = plan
        })
    }
}

/// The last seven days of rounds: the time in all, and a bar for each day,
/// today's in the full colour.
struct FocusWeekChart: View {
    let days: [FocusWeek.Day]

    var body: some View {
        let minutes = days.reduce(0) { $0 + $1.minutes }, rounds = days.reduce(0) { $0 + $1.rounds }
        let most = days.map(\.minutes).max() ?? 0
        VStack(alignment: .leading, spacing: AOMSpace.x4) {
            VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                Text("Last 7 days").aomText(AOMFont.callout.weight(.medium), AOMColor.textGuide)
                Text(minutes > 0 ? FocusDurationFormat.short(TimeInterval(minutes * 60)) : "No rounds yet").aomText(AOMFont.focus, AOMColor.text)
                Text(rounds > 0 ? "\(rounds) round\(rounds == 1 ? "" : "s") finished" : "Each round you finish adds here")
                    .aomText(AOMFont.callout, AOMColor.textGuide)
            }
            HStack(alignment: .bottom, spacing: 0) {
                ForEach(days) { day in
                    if day.id != days.first?.id { Spacer(minLength: 0) }
                    bar(day, most: most, isToday: day.id == days.last?.id)
                }
            }
        }
        .frame(width: AOMSize.focusWeek.width, alignment: .leading)
        .padding(.trailing, AOMSpace.x2)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Focus in the last seven days")
    }

    private func bar(_ day: FocusWeek.Day, most: Int, isToday: Bool) -> some View {
        let size = AOMSize.focusWeek, width = AOMSize.focusWeekBar
        let height = most > 0 ? size.height * CGFloat(day.minutes) / CGFloat(most) : 0
        return VStack(spacing: AOMSpace.x2) {
            ZStack(alignment: .bottom) {
                Capsule().fill(AOMColor.chromeSelection)
                if day.minutes > 0 {
                    Capsule().fill(isToday ? AOMColor.accent : AOMColor.textGuide)
                        .frame(height: height)
                }
            }
            .frame(width: width, height: size.height)
            ViewThatFits(in: .horizontal) {
                Text(day.start.formatted(.dateTime.weekday(.abbreviated))).fixedSize()
                Text(day.start.formatted(.dateTime.weekday(.narrow)))
            }
            .frame(width: size.width / 7)
            .aomText(AOMFont.caption.weight(isToday ? .bold : .regular), isToday ? AOMColor.text : AOMColor.textGuide)
        }
        .help("\(day.start.formatted(.dateTime.weekday(.wide))): \(day.minutes) min")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(isToday ? "Today" : day.start.formatted(.dateTime.weekday(.wide))), \(day.minutes) minutes")
    }
}

/// "What did you get done?" after a focus round: one line, Save or Skip.
@MainActor
final class FocusNotePrompt {
    static let shared = FocusNotePrompt()
    private var panel: FolderRulesFloatingPanel?

    func ask(minutes: Int) {
        guard NSApp != nil, !PresetManager.isRunningTests, !PresetManager.isUIPreview else { return }
        let card = FocusNoteCard(minutes: minutes) { [weak self] text in
            if let text { FocusNotes.shared.note(text) }
            self?.close()
        }
        let hosting = NSHostingView(rootView: card)
        let size = hosting.fittingSize
        let panel = self.panel ?? FolderRulesFloatingPanel(size: size)
        panel.title = "Focus"
        self.panel = panel
        panel.contentView = hosting
        panel.setContentSize(size)
        if let frame = NSScreen.underPointer?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: frame.maxX - size.width - AOMSpace.x4, y: frame.maxY - size.height - AOMSpace.x4))
        }
        // 9.3.1: not from someone in the middle of a sentence: the rest of it
        // went into the note, and Return saved it. A click on the line takes them.
        let isTyping = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown) < 3
        AOMHUDWindow.present(panel, makeKey: !isTyping)
    }

    func close() {
        guard let panel else { return }
        // 9.3.1: the card goes with it. It was kept until the next round's note.
        AOMHUDWindow.dismiss(panel) { [weak panel] in panel?.contentView = nil }
    }
}

struct FocusNoteCard: View {
    let minutes: Int
    let done: (String?) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            HStack(spacing: AOMSpace.x2) {
                FocusRing(progress: 1, lineWidth: 3)
                    .frame(width: AOMSpace.x5, height: AOMSpace.x5)
                Text("Round done · \(minutes) min").font(AOMFont.headline).foregroundStyle(AOMColor.text)
                Spacer(minLength: AOMSpace.x2)
                AOMIconButton("xmark", label: "Skip") { done(nil) }
            }
            Text("What did you get done?")
                .aomText(AOMFont.callout, AOMColor.textGuide)
            TextField("One line", text: $text)
                .textFieldStyle(.roundedBorder)
                .focused($focused)
                .onSubmit { done(text) }
            HStack(spacing: AOMSpace.x2) {
                Text("Kept on this Mac only")
                    .aomText(AOMFont.caption, AOMColor.textGuide)
                Spacer(minLength: AOMSpace.x2)
                Button("Skip") { done(nil) }
                    .keyboardShortcut(.cancelAction)
                Button("Save") { done(text) }
                    .aomPrimaryButton()
                    .keyboardShortcut(.defaultAction)
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .aomButtonDefaults()
        }
        .padding(AOMSpace.x4)
        .frame(width: 360)
        .aomFloatingSurface(.panel)
        .onAppear { focused = true }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Focus round done. What did you get done?")
    }
}
