import AOMCore
import SwiftUI

/// The idle-app rules (Quitter): one row per app with its live idle time,
/// memory and what happens next, the Hide and Quit thresholds, the rule's
/// switch and a ⋯ menu; then Add App and an explicit review before quitting.
struct FocusIdleAppsSection: View {
    @ObservedObject var idle: FocusIdleAppsController
    @ObservedObject var lists: FocusListsStore
    @ObservedObject var settings: FocusSettingsStore
    let remove: (FocusIdleRule) -> Void

    static let help = "An app is idle while it isn't the app in front; times count from when Focus began watching. Quitting asks the app to quit the normal way, so it can ask to save changes; nothing is force quit."

    // One saved permission, no timer. Never register the fixture with the
    // controller or persist it (even in the isolated preview store).
    private static let sampleRule: FocusIdleRule? = {
#if DEBUG || AOM_INTERNAL_PREVIEWS
        if AOMPreviewSection.enabled && ProcessInfo.processInfo.arguments.contains("--aom-preview-focus-low-memory") {
            return FocusIdleRule(bundleID: "com.example.editor", name: "Sample Editor",
                                 hideAfterMinutes: nil, quitAfterMinutes: nil, quitsUnderMemoryPressure: true)
        }
#endif
        return nil
    }()

    var body: some View {
        let options = settings.settings
        let rules = Self.sampleRule.map { [$0] } ?? lists.lists.idleRules
        AOMSection("Idle Apps", detail: rules.isEmpty ? "No rules" : rules.count == 1 ? "1 rule" : "\(rules.count) rules", help: Self.help,
                   // 7.68 (redesign P2): what is never touched and the
                   // wait after waking, under the rules rather than behind ⓘ.
                   footer: "Never touched: Finder, All of MacOS, the app in front, and apps playing or recording audio. Nothing is hidden or quit in the first \(Int(FocusIdleAppsController.wakeGrace / 60)) minutes after the Mac wakes.") {
            AOMToggleRow("Hide or quit idle apps", detail: Self.automationDetail(rules, options: options, moduleOn: idle.moduleOn),
                         symbol: "moon.zzz", isOn: $settings.settings.idleAppsEnabled)
            // 9.16: the switch is what was chosen; this is what it does now.
            let state = Self.workState(rules, options: options, moduleOn: idle.moduleOn, isWatching: idle.isActive,
                                       isPaused: idle.isPaused, isResting: idle.isResting, canHear: !FocusSystemProbes.isAudioCheckUnsupported)
            AOMStateRow(state) {
                if !idle.moduleOn {
                    Button("Turn On Focus") { AOMModuleSwitches.shared.set(.focus, on: true) }
                } else if state.kind == .paused, TriggerSuppression.shared.isPaused {
                    Button("Resume AOM") { TriggerSuppression.shared.resume() }
                }
            }
            if FocusSystemProbes.isAudioCheckUnsupported {
                AOMSettingRow("Idle rules need macOS 14.2 or later", symbol: "info.circle",
                              help: "This version doesn't report which apps are playing or recording audio, so Focus leaves them open.") {
                    EmptyView()
                }
            }
            if let rule = Self.sampleRule {
                FocusIdleRuleRow(row: FocusIdleRow(rule: rule), now: .distantPast, update: { _ in }, remove: {})
            } else if !rules.isEmpty {
                ForEach(idle.shownRows) { row in
                    FocusIdleRuleRow(row: row, now: idle.lookedAt, update: { changed in
                        // A picker or menu can outlive another edit. Never
                        // restore older timers or quit permissions with it.
                        guard lists.lists.idleRules.first(where: { $0.id == row.id }) == row.rule else { return }
                        lists.updateIdleRule(changed)
                    }, remove: { remove(row.rule) })
                }
            }
            HStack(spacing: AOMSpace.x2) {
                FocusAddAppMenu(excluded: Set(rules.map(\.bundleID))) { app in
                    lists.addIdleRule(for: app)
                }
                Text(rules.isEmpty ? "Choose when each app hides or quits." : "Only the listed apps can be affected by these rules.")
                    .aomText(AOMFont.body, AOMColor.textGuide)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, AOMSpace.rowInset)
            .padding(.vertical, AOMSpace.x2)
            .overlay(alignment: .top) { AOMRowDivider() }
            if !rules.isEmpty {
                let canReview = Self.hasQuitRule(in: rules)
                AOMSettingRow("Manual quit review", detail: canReview
                              ? "Review eligible apps before quitting. This ignores timers and AOM pause."
                              : "Enable a quit timer or allow low-memory quits first.", symbol: "list.bullet") {
                    Button("Review Apps to Quit…") {
                        guard !PresetManager.isUIPreview, Self.hasQuitRule(in: lists.lists.idleRules) else { return }
                        FocusModule.quitIdleAppsNow()
                    }
                    .disabled(!canReview)
                    .help(canReview ? "Review eligible listed apps before quitting. Manual review ignores the timer and AOM pause."
                                    : "To review apps, turn on at least one rule that allows quitting.")
                }
            }
        }
    }

    static func hasQuitRule(in rules: [FocusIdleRule]) -> Bool {
        rules.contains { $0.isEnabled && $0.mayQuit }
    }

    /// What the feature does now. Pure: no rule and a switch that is on is
    /// "Nothing Chosen", not "On".
    static func workState(_ rules: [FocusIdleRule], options: FocusSettings, moduleOn: Bool, isWatching: Bool,
                          isPaused: Bool, isResting: Bool, canHear: Bool) -> AOMWorkState {
        guard moduleOn else { return .init(.off, "Focus is off. Your rules are kept.") }
        guard options.idleAppsEnabled else { return .init(.off, rules.isEmpty ? "No app is hidden or quit." : "Your rules are kept. No app is hidden or quit.") }
        guard canHear else { return .init(.unsupported, "This macOS doesn’t say which apps play or record, so all are left open.") }
        guard !rules.isEmpty else { return .init(.noTarget, "There is no rule yet, so no app is hidden or quit. Add an app below.") }
        let on = rules.filter(\.isEnabled)
        guard !on.isEmpty else { return .init(.noTarget, "Every rule below is off.") }
        let acting = on.filter { $0.hideAfterMinutes != nil || $0.quitAfterMinutes != nil || ($0.quitsUnderMemoryPressure && options.memoryPressureEnabled) }
        guard !acting.isEmpty else { return .init(.noTarget, "No rule has a timer. Choose when an app hides or quits.") }
        if isPaused { return .init(.paused, "AOM is paused, so apps are left open.") }
        guard isWatching else { return .init(.unknown, "It isn’t watching. Turn it off and on again.") }
        if isResting { return .init(.waiting, "It starts \(Int(FocusIdleAppsController.wakeGrace / 60)) minutes after the Mac wakes.") }
        return .init(.working, "Watching \(acting.count == 1 ? "1 app" : "\(acting.count) apps").")
    }

    static func automationDetail(_ rules: [FocusIdleRule], options: FocusSettings, moduleOn: Bool) -> String {
        guard moduleOn else { return "Focus is off. Automatic actions are paused." }
        guard !rules.isEmpty else { return "Only apps you add here can be hidden or quit." }
        guard options.idleAppsEnabled else { return "Your rules are saved. Automatic actions are off." }
        let timers = rules.contains { $0.isEnabled && ($0.hideAfterMinutes != nil || $0.quitAfterMinutes != nil) }
        let memory = options.memoryPressureEnabled && rules.contains { $0.isEnabled && $0.quitsUnderMemoryPressure }
        switch (timers, memory) {
        case (true, true): return "Timers apply. Low memory can also trigger a quit."
        case (true, false): return "Only the timers below can hide or quit apps."
        case (false, true): return "Apps can quit when memory runs low, even without a timer."
        case (false, false): return "Set a timer or enable a low-memory rule."
        }
    }
}

/// One idle-app rule.
struct FocusIdleRuleRow: View {
    let row: FocusIdleRow
    let now: Date
    let update: (FocusIdleRule) -> Void
    let remove: () -> Void

    var body: some View {
        let rule = row.rule
        let status = row.statusLine(now: now)
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            HStack(spacing: AOMSpace.x2) {
                FocusAppIconView(bundleID: rule.bundleID)
                    .opacity(row.app == nil ? AOMDim.off : 1)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                    Text(rule.name)
                        .aomText(AOMFont.headline, rule.isEnabled ? AOMColor.text : AOMColor.textGuide)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(status)
                        .aomText(AOMFont.callout.monospacedDigit(), statusColor)
                        .fixedSize(horizontal: false, vertical: true)
                }.layoutPriority(1)
                Spacer(minLength: AOMSpace.x2)
                Toggle("Rule for \(rule.name)", isOn: Binding(get: { rule.isEnabled }, set: { var r = rule; r.isEnabled = $0; update(r) }))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .help(rule.isEnabled ? "Turns this rule off" : "Turns this rule on")
                    .accessibilityLabel("Automatic idle rule for \(rule.name)")
                AOMIconMenu(label: "More for \(rule.name)") { menuItems }
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: AOMSpace.x3) { timers(rule) }.fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading, spacing: AOMSpace.x2) { timers(rule) }
            }
            Toggle("Allow low-memory quits", isOn: pressureBinding)
                .toggleStyle(.checkbox)
                .font(AOMFont.body)
                .accessibilityLabel("Allow quitting \(rule.name) when memory runs low")
                .help("Applies separately from the quit timer when low-memory quitting is on in Memory.")
        }
        #if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("focus.idleControls", [
            "quitTimer": rule.quitAfterMinutes != nil, "lowMemory": pressureBinding.wrappedValue,
            "ruleEnabled": rule.isEnabled
        ])
        #endif
        .padding(.horizontal, AOMSpace.rowInset)
        .padding(.vertical, AOMSpace.x2)
        .frame(minHeight: AOMSize.rowDetail, alignment: .leading)
        .overlay(alignment: .top) { AOMRowDivider(inset: AOMSpace.rowSymbolInset) }
        .contextMenu { menuItems }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(rule.name), \(status)")
    }

    @ViewBuilder private func timers(_ rule: FocusIdleRule) -> some View {
        Picker("Hide", selection: Binding(get: { rule.hideAfterMinutes }, set: { var r = rule; r.hideAfterMinutes = $0; update(r) })) {
            Text("Never").tag(Int?.none)
            ForEach(FocusIntervalChoices.including(rule.hideAfterMinutes, in: FocusIdleRule.hideChoices), id: \.self) {
                Text("After \($0) min").tag(Int?.some($0))
            }
        }
        .pickerStyle(.menu)
        .help("Hides \(rule.name) after it has been idle this long")
        .accessibilityLabel("Hide timer for \(rule.name)")
        Picker("Quit", selection: Binding(get: { rule.quitAfterMinutes }, set: { var r = rule; r.quitAfterMinutes = $0; update(r) })) {
            Text("No quit timer").tag(Int?.none)
            ForEach(FocusIntervalChoices.including(rule.quitAfterMinutes, in: FocusIdleRule.quitChoices), id: \.self) { minutes in
                Text("After \(FocusDurationFormat.short(TimeInterval(minutes) * 60))").tag(Int?.some(minutes))
            }
        }
        .pickerStyle(.menu)
        .help("This timer is separate from quitting when memory runs low.")
        .accessibilityLabel("Quit timer for \(rule.name)")
    }

    private var pressureBinding: Binding<Bool> {
        Binding(get: { row.rule.quitsUnderMemoryPressure }, set: { var r = row.rule; r.quitsUnderMemoryPressure = $0; update(r) })
    }

    @ViewBuilder private var menuItems: some View {
        let rule = row.rule
        Toggle("Allow Low-Memory Quits", isOn: pressureBinding)
        Divider()
        Button("Remove \(rule.name)", action: remove)
    }

    private var statusColor: Color {
        switch row.exclusion {
        case .aomPaused?, .pausedForApp?, .audioUnknown?: return AOMColor.warningText
        default: return AOMColor.textGuide
        }
    }
}

/// Memory pressure, swap and what Focus freed, and the memory-saver switch.
struct FocusMemorySection: View {
    @ObservedObject var idle: FocusIdleAppsController
    @ObservedObject var settings: FocusSettingsStore
    @ObservedObject var activity: FocusActivityStore
    static let minimumIdleChoices = [1, 5, 10, 15, 30, 60]

    var body: some View {
        let options = settings.settings
        AOMSection("Memory", help: "On an 8 GB Mac, apps left open in the background compete for memory and macOS starts swapping to the disk. When pressure turns yellow or red, Focus quits the idlest listed app first, waits for memory to come back, and stops when pressure is normal.") {
            AOMSettingRow("Memory pressure", detail: pressureDetail, symbol: "gauge.with.dots.needle.33percent") {
                AOMStatusPill(idle.pressure.title, tone: idle.pressure.tone, symbol: idle.pressure.tone.symbol)
            }
            AOMRowDivider()
            AOMStatStrip(items: [
                AOMStatItem(title: "Swap used", value: idle.swapUsedBytes.map(FocusByteFormat.string) ?? "…", unit: nil,
                            detail: "\(FocusByteFormat.string(FocusSystemProbes.physicalMemory)) physical memory",
                            systemImage: "arrow.left.arrow.right", tint: AOMColor.info),
                AOMStatItem(title: "Freed today", value: FocusByteFormat.string(activity.freedToday()), unit: nil,
                            detail: "by quitting idle apps", systemImage: "memorychip", tint: AOMModule.focus.hue)
            ])
            AOMRowDivider()
            AOMToggleRow("Quit idle apps when memory runs low",
                         detail: options.idleAppsEnabled ? "Only apps that allow low-memory quits, longest idle first"
                                                          : "Turn on idle-app rules above to use this", symbol: "memorychip",
                         isOn: $settings.settings.memoryPressureEnabled)
                .disabled(!options.idleAppsEnabled)
            AOMSettingRow("Only apps idle for at least", indent: true) {
                AOMPopUp("Only apps idle for at least", selection: $settings.settings.memoryPressureMinimumIdleMinutes) {
                    ForEach(FocusIntervalChoices.including(options.memoryPressureMinimumIdleMinutes, in: Self.minimumIdleChoices), id: \.self) {
                        Text("\($0) min").tag($0)
                    }
                }
            }
            .disabled(!options.idleAppsEnabled || !options.memoryPressureEnabled)
        }
    }

    private var pressureDetail: String? {
        switch idle.pressure {
        case .normal: return nil
        case .warning: return "Apps compete for memory"
        case .critical: return "The Mac is short of memory"
        case .unknown: return "Not available"
        }
    }
}
