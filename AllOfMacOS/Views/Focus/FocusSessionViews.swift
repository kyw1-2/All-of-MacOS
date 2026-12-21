import AOMCore
import AppKit
import SwiftUI

/// The Focus page's session. 9.0 (second pass): one card with the clock as a
/// large ring — the plan at rest, the time left while a round runs — and the
/// few choices beside it as chips, as Clock's timer and Session put theirs.
/// It was a form with three pop-ups and a small button at its foot.
struct FocusSessionSection: View {
    @State private var plan = FocusSession.plan
    @State private var tick = 0
    @State private var isVisible = false
    @ObservedObject private var notes = FocusNotes.shared

    var body: some View {
        let session = FocusSession.shared
        Group {
            if let run = session.run, isVisible {
                TimelineView(.periodic(from: .now, by: 1)) { running(run, now: $0.date, awaits: session.awaitsNextRound) }
            } else if let run = session.run {
                running(run, now: Date(), awaits: session.awaitsNextRound)
            } else {
                idle
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: FocusSession.didChange)) { _ in
            plan = FocusSession.plan
            tick += 1
        }
        .onAppear { notes.load() }
        .aomOnPageVisibilityChange { isVisible = $0 }
        AOMSection("Session", help: "Messaging, social and video apps stay hidden during a focus round and come back for breaks. Nothing is quit, and nothing leaves this Mac.") {
            AOMSettingRow("Protection", detail: plan.protection.detail) {
                AOMPicker("Protection", selection: binding(\.protection), FocusSessionPlan.Protection.allCases) { Text($0.title).tag($0) }
                    .labelsHidden().fixedSize()
            }
            AOMToggleRow("Note after each round", detail: "One line, skippable, kept on this Mac", isOn: binding(\.asksForNote))
            AOMToggleRow("Start the next round by itself", isOn: binding(\.autoStartsNext))
        }
        let week = FocusWeek.summary(notes.rounds, now: Date())
        if week.sessions > 0 {
            AOMSection("This Week", detail: "\(week.sessions) round\(week.sessions == 1 ? "" : "s") · \(FocusDurationFormat.short(TimeInterval(week.minutes * 60)))") {
                ForEach(week.notes.prefix(5)) { note in
                    AOMSettingRow(note.text, detail: "\(note.ended.formatted(date: .abbreviated, time: .shortened)) · \(note.minutes) min") { EmptyView() }
                }
                if week.notes.isEmpty {
                    Text("No notes this week. A note can be written as each round ends.")
                        .aomText(AOMFont.callout, AOMColor.textGuide)
                        .aomRowInset()
                }
            }
        }
    }

    /// Pure: when a plan started now would end, breaks between rounds included.
    static func finish(_ plan: FocusSessionPlan, from now: Date) -> Date {
        now.addingTimeInterval(Double(plan.focusMinutes * plan.rounds + plan.breakMinutes * max(0, plan.rounds - 1)) * 60)
    }

    private var idle: some View {
        card(progress: 0, isBreak: false, clock: AOMIslandModel.clock(plan.focusMinutes * 60),
             under: "Done at " + Self.finish(plan, from: Date()).formatted(date: .omitted, time: .shortened)) {
            VStack(alignment: .leading, spacing: AOMSpace.x4) {
                choice("Focus", [25, 45, 50, 60, 90, 120], unit: "min", binding(\.focusMinutes))
                choice("Break", [5, 10, 15, 20], unit: "min", binding(\.breakMinutes))
                choice("Rounds", Array(1...6), unit: nil, binding(\.rounds))
                Button { FocusSession.shared.startPlan() } label: {
                    Label("Start Focus", systemImage: "play.fill")
                }
                .aomPrimaryButton()
                .controlSize(.extraLarge)
                .keyboardShortcut(.return, modifiers: [.command])
            }
        }
    }

    private func running(_ run: FocusRun, now: Date, awaits: Bool) -> some View {
        let session = FocusSession.shared
        let paused = run.isPaused(at: now)
        return card(progress: awaits ? 1 : run.progress(at: now), isBreak: run.phase.isBreak,
                    clock: awaits ? "0:00" : AOMIslandModel.clock(Int(run.remaining(at: now).rounded(.up))),
                    under: paused ? "Paused, apps open" : "Until " + run.phaseEnd.formatted(date: .omitted, time: .shortened)) {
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
                            Button("Pause \(FocusSession.pauseMinutes) Minutes") { session.pause() }
                        }
                        Button("End Session") { session.stop(announce: true) }
                    }
                }
                .controlSize(.large)
            }
        }
    }

    private func card<Side: View>(progress: Double, isBreak: Bool, clock: String, under: String,
                                  @ViewBuilder side: () -> Side) -> some View {
        HStack(alignment: .center, spacing: AOMSpace.x8) {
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
            .accessibilityElement(children: .combine)
            side()
            Spacer(minLength: 0)
        }
        .padding(AOMSpace.x6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .aomCardBackground(radius: AOMRadius.hero)
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("focus.session", ["running": FocusSession.shared.run != nil, "minutes": plan.focusMinutes, "rounds": plan.rounds])
#endif
    }

    private func choice(_ title: String, _ values: [Int], unit: String?, _ selection: Binding<Int>) -> some View {
        VStack(alignment: .leading, spacing: AOMSpace.x1 + AOMSpace.x0_5) {
            Text(unit.map { "\(title), \($0)" } ?? title).aomText(AOMFont.callout.weight(.medium), AOMColor.textGuide)
            // A length set elsewhere (45, 75) joins the list so it is never hidden.
            AOMChoiceChips(title, values: (values + [selection.wrappedValue]).reduce(into: []) { if !$0.contains($1) { $0.append($1) } }.sorted(),
                           selection: selection) { "\($0)" }
        }
    }

    private func binding<Value>(_ path: WritableKeyPath<FocusSessionPlan, Value>) -> Binding<Value> {
        Binding(get: { plan[keyPath: path] }, set: { value in
            plan[keyPath: path] = value
            FocusSession.plan = plan
        })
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
        AOMHUDWindow.present(panel, makeKey: true)
    }

    func close() {
        guard let panel else { return }
        AOMHUDWindow.dismiss(panel)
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
                .aomText(AOMFont.callout, AOMColor.textSecondary)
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
