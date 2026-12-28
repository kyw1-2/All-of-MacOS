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
    @ObservedObject private var notes = FocusNotes.shared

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
        .onAppear { notes.load() }
        .aomOnPageVisibilityChange { isVisible = $0 }
        AOMModuleSection("Session", help: "Messaging, social and video apps stay hidden during a focus round and come back for breaks. Nothing is quit, and nothing leaves this Mac.") {
            AOMSettingRow("Protection", detail: plan.protection.detail, symbol: "shield") {
                AOMPopUp("Protection", selection: binding(\.protection), FocusSessionPlan.Protection.allCases) { Text($0.title).tag($0) }
                    .labelsHidden().fixedSize()
            }
            AOMToggleRow("Note after each round", detail: "One line, skippable, kept on this Mac", symbol: "square.and.pencil", isOn: binding(\.asksForNote))
            AOMToggleRow("Start the next round by itself", symbol: "forward.end", isOn: binding(\.autoStartsNext))
        }
        let week = FocusWeek.summary(notes.rounds, now: Date())
        if !week.notes.isEmpty {
            AOMSection("Notes This Week") {
                ForEach(week.notes.prefix(5)) { note in
                    AOMSettingRow(note.text, detail: "\(note.ended.formatted(date: .abbreviated, time: .shortened)) · \(note.minutes) min") { EmptyView() }
                }
            }
        }
    }

    /// Pure: when a plan started now would end, breaks between rounds included.
    static func finish(_ plan: FocusSessionPlan, from now: Date) -> Date {
        now.addingTimeInterval(Double(plan.focusMinutes * plan.rounds + plan.breakMinutes * max(0, plan.rounds - 1)) * 60)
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
                Text("Plan ends " + Self.finish(plan, from: now).formatted(date: .omitted, time: .shortened))
                    .aomText(AOMFont.body.monospacedDigit(), AOMColor.textGuide)
            }
            Spacer(minLength: 0)
        }
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }

    private var idle: some View {
        let start = { FocusSession.shared.startPlan() }
        return card {
            VStack(alignment: .leading, spacing: AOMSpace.x3) {
                HStack(spacing: AOMSpace.x3) {
                    if isVisible {
                        TimelineView(.everyMinute) { planLine(now: $0.date) }
                    } else {
                        planLine(now: Date())
                    }
                    Button(action: start) { Label("Start Focus", systemImage: "play.fill") }
                        .aomPrimaryButton()
                        .controlSize(.extraLarge)
                        .fixedSize()
                        .keyboardShortcut(.return, modifiers: [.command])
                }
                AOMTimeRuler(title: "Focus", minutes: binding(\.focusMinutes), range: FocusSessionPlan.focusRange, submit: start)
                sentence
            }
            .frame(minWidth: AOMSize.focusPlan, maxWidth: .infinity)
        } side: { EmptyView() }
    }

    /// "4 rounds of 25 min with 5 min breaks": a word that can be changed is a
    /// menu with the choices there have always been.
    private var sentence: some View {
        HStack(spacing: AOMSpace.x1 + AOMSpace.x0_5) {
            word("Rounds", plan.rounds == 1 ? "1 round" : "\(plan.rounds) rounds", Array(1...6), binding(\.rounds)) { $0 == 1 ? "1 round" : "\($0) rounds" }
            Text("of")
            word("Focus", "\(plan.focusMinutes) min", [25, 45, 50, 60, 90, 120], binding(\.focusMinutes)) { "\($0) min" }
            if plan.rounds > 1 {
                Text("with")
                word("Break", "\(plan.breakMinutes) min breaks", [5, 10, 15, 20], binding(\.breakMinutes)) { "\($0) min" }
            }
        }
        .aomText(AOMFont.body, AOMColor.textGuide)
        .lineLimit(1)
        .fixedSize()
    }

    private func word(_ title: String, _ words: String, _ values: [Int], _ selection: Binding<Int>, name: @escaping (Int) -> String) -> some View {
        Menu(words) {
            Picker(title, selection: selection) {
                // A length set elsewhere (37, 75) joins the list so it is never hidden.
                ForEach(Array(Set(values + [selection.wrappedValue])).sorted(), id: \.self) { Text(name($0)).tag($0) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        }
        .menuStyle(AOMSoftMenuStyle())
        .accessibilityLabel(title)
        .accessibilityValue(words)
    }

    /// The clock of a round as it stands at `now`.
    private func face(_ run: FocusRun, now: Date, awaits: Bool) -> some View {
        face(progress: awaits ? 1 : run.progress(at: now), isBreak: run.phase.isBreak,
             clock: awaits ? "0:00" : AOMIslandModel.clock(Int(run.remaining(at: now).rounded(.up))),
             under: run.isPaused(at: now) ? Self.openWords(run) : "Until " + run.phaseEnd.formatted(date: .omitted, time: .shortened),
             spoken: Self.spoken(run, now: now, awaits: awaits))
    }

    static func openWords(_ run: FocusRun) -> String {
        run.pausedUntil.map { "Apps open until " + $0.formatted(date: .omitted, time: .shortened) } ?? "Apps open"
    }

    private func running(_ run: FocusRun, awaits: Bool) -> some View {
        let session = FocusSession.shared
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
                    if run.plan.protection == .untilEnd {
                        Text("Runs until it ends").aomText(AOMFont.callout, AOMColor.textGuide)
                    }
                }
                HStack(spacing: AOMSpace.x2) {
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
                .controlSize(.large)
            }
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
        let clockAndChoices = HStack(alignment: .center, spacing: AOMSpace.x8) {
            face()
            side()
        }
        // The week stands beside the clock where there is room for it.
        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: AOMSpace.x6) {
                clockAndChoices
                Spacer(minLength: 0)
                // A line sets the week apart; a card in the card did (F14).
                Divider().frame(height: AOMSize.focusRing)
                FocusWeekChart(days: FocusWeek.days(notes.rounds, now: Date()))
            }
            HStack(spacing: 0) {
                clockAndChoices
                Spacer(minLength: 0)
            }
        }
        // On the same line as the section titles and rows under it.
        .padding(.horizontal, AOMSpace.rowInset)
        .padding(.vertical, AOMSpace.x3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) { Divider() }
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
        }
        .padding(AOMSpace.x4)
        .frame(width: 360)
        .aomFloatingSurface(.panel)
        .onAppear { focused = true }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Focus round done. What did you get done?")
    }
}
