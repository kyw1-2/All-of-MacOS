import AOMCore
import AppKit
import SwiftUI

/// 8.18 (spec UI 3; Session, Focused Work): how much of the phase has gone,
/// as a ring that fills clockwise. The words beside it carry the state; the
/// ring only adds how far along it is.
struct FocusRing: View {
    let progress: Double
    var lineWidth: CGFloat = 4
    var isBreak = false

    var body: some View {
        ZStack {
            Circle().stroke(AOMColor.textGuide.opacity(0.25), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: max(0.001, min(1, progress)))
                .stroke(isBreak ? AOMColor.success : AOMModule.focus.hue,
                        style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .accessibilityHidden(true)
    }
}

/// The Focus page's session: the ring and the time left while one runs, the
/// plan and its Start button while none does, then this week's rounds and
/// their notes.
struct FocusSessionSection: View {
    @State private var plan = FocusSession.plan
    @State private var tick = 0
    @ObservedObject private var notes = FocusNotes.shared

    var body: some View {
        let session = FocusSession.shared
        AOMSection("Focus Session", detail: session.run == nil ? plan.summary : nil,
                   help: "Messaging, social and video apps stay hidden during a focus round and come back for breaks. Nothing is quit, and nothing leaves this Mac.") {
            if let run = session.run {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    running(run, now: context.date, awaits: session.awaitsNextRound)
                }
                .aomRowInset()
            } else {
                planRows
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: FocusSession.didChange)) { _ in
            plan = FocusSession.plan
            tick += 1
        }
        .onAppear { notes.load() }
        let week = FocusWeek.summary(notes.rounds, now: Date())
        if week.sessions > 0 {
            AOMSection("This Week", detail: "\(week.sessions) round\(week.sessions == 1 ? "" : "s") · \(FocusDurationFormat.short(TimeInterval(week.minutes * 60)))") {
                ForEach(week.notes.prefix(5)) { note in
                    AOMSettingRow(note.text, detail: "\(note.ended.formatted(date: .abbreviated, time: .shortened)) · \(note.minutes) min",
                                  symbol: "text.bubble") { EmptyView() }
                }
                if week.notes.isEmpty {
                    Text("No notes this week. A note can be written as each round ends.")
                        .aomText(AOMFont.callout, AOMColor.textGuide)
                        .aomRowInset()
                }
            }
        }
    }

    @ViewBuilder private func running(_ run: FocusRun, now: Date, awaits: Bool) -> some View {
        let session = FocusSession.shared
        HStack(alignment: .center, spacing: AOMSpace.x4) {
            ZStack {
                FocusRing(progress: awaits ? 1 : run.progress(at: now), lineWidth: 6, isBreak: run.phase.isBreak)
                Image(systemName: run.phase.isBreak ? "cup.and.saucer.fill" : "moon.fill")
                    .font(AOMFont.title)
                    .foregroundStyle(AOMColor.textSecondary)
            }
            .frame(width: AOMSpace.x12 + AOMSpace.x4, height: AOMSpace.x12 + AOMSpace.x4)
            VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                Text(awaits ? "Break over" : run.phase.title)
                    .aomText(AOMFont.headline, AOMColor.text)
                Text([run.roundText.map { "Round \($0)" }, run.isPaused(at: now) ? "Paused, apps open" : nil,
                      run.plan.protection == .untilEnd ? "Until it ends" : nil].compactMap { $0 }.joined(separator: " · "))
                    .aomText(AOMFont.callout, AOMColor.textGuide)
            }
            Spacer(minLength: AOMSpace.x3)
            if !awaits {
                Text(AOMIslandModel.clock(Int(run.remaining(at: now).rounded(.up))))
                    .font(AOMFont.focusNumber)
                    .accessibilityLabel("\(FocusDurationFormat.spoken(run.remaining(at: now))) left")
            }
        }
        .accessibilityElement(children: .combine)
        HStack(spacing: AOMSpace.x2) {
            if awaits {
                Button("Start Round \(run.round)") { session.startNextRound() }
                    .aomPrimaryButton()
            }
            if session.canInterrupt {
                if run.phase == .focus, !awaits, !run.isPaused(at: now) {
                    Button("Pause \(FocusSession.pauseMinutes) Minutes") { session.pause() }
                }
                Button("End Session") { session.stop(announce: true) }
            }
        }
        .padding(.top, AOMSpace.x2)
    }

    @ViewBuilder private var planRows: some View {
        AOMSettingRow("Focus", symbol: "moon") {
            AOMPicker("Focus", selection: binding(\.focusMinutes), [25, 45, 50, 60, 90, 120], id: \.self) { Text("\($0) min").tag($0) }
                .labelsHidden().fixedSize()
        }
        AOMSettingRow("Break", symbol: "cup.and.saucer") {
            AOMPicker("Break", selection: binding(\.breakMinutes), [5, 10, 15, 20], id: \.self) { Text("\($0) min").tag($0) }
                .labelsHidden().fixedSize()
        }
        AOMSettingRow("Rounds", detail: plan.longBreaksEnabled && plan.rounds > 1 ? "A \(plan.longBreakMinutes)-minute break after the last" : nil,
                      symbol: "repeat") {
            AOMPicker("Rounds", selection: binding(\.rounds), Array(FocusSessionPlan.roundsRange), id: \.self) { Text("\($0)").tag($0) }
                .labelsHidden().fixedSize()
        }
        AOMSettingRow("Protection", detail: plan.protection.detail, symbol: "lock") {
            AOMPicker("Protection", selection: binding(\.protection), FocusSessionPlan.Protection.allCases) { Text($0.title).tag($0) }
                .labelsHidden().fixedSize()
        }
        AOMToggleRow("Note after each round", detail: "One line, skippable, kept on this Mac", symbol: "text.bubble",
                     isOn: binding(\.asksForNote))
        AOMToggleRow("Start the next round by itself", symbol: "forward.end", isOn: binding(\.autoStartsNext))
        HStack {
            Spacer()
            Button("Start Focus Plan") { FocusSession.shared.startPlan() }
                .aomPrimaryButton()
                .keyboardShortcut(.return, modifiers: [.command])
        }
        .aomRowInset()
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
