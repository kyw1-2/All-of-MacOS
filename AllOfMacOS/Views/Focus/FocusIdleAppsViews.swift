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
            if FocusSystemProbes.isAudioCheckUnsupported {
                AOMSettingRow("Idle rules need macOS 14.2 or later", symbol: "info.circle",
                              help: "This version doesn't report which apps are playing or recording audio, so Focus leaves them open.") {
                    EmptyView()
                }
            }
            if let rule = Self.sampleRule {
                FocusIdleRuleRow(row: FocusIdleRow(rule: rule), now: .distantPast, update: { _ in }, remove: {})
            } else if !rules.isEmpty {
                AOMPageTimeline(every: 5) { context in
                    let rows = idle.rows(now: context.date)
                    ForEach(rows) { row in
                        FocusIdleRuleRow(row: row, now: context.date, update: { changed in
                            // A picker or menu can outlive another edit. Never
                            // restore older timers or quit permissions with it.
                            guard lists.lists.idleRules.first(where: { $0.id == row.id }) == row.rule else { return }
                            lists.updateIdleRule(changed)
                        }, remove: { remove(row.rule) })
                    }
                }
            }
            HStack(spacing: AOMSpace.x2) {
                FocusAddAppMenu(excluded: Set(rules.map(\.bundleID))) { app in
                    lists.addIdleRule(for: app)
                }
                if rules.isEmpty {
                    Text("Choose when each app hides or quits.")
                        .aomText(AOMFont.callout, AOMColor.textGuide)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: AOMSpace.x2)
                if !rules.isEmpty {
                    let canReview = Self.hasQuitRule(in: rules)
                    Text(canReview ? "Manual review ignores timers and AOM pause."
                                   : "Enable a quit timer or allow low-memory quits first.")
                        .aomText(AOMFont.callout, AOMColor.textGuide)
                        .fixedSize(horizontal: false, vertical: true)
                    Button {
                        guard !PresetManager.isUIPreview, Self.hasQuitRule(in: lists.lists.idleRules) else { return }
                        FocusModule.quitIdleAppsNow()
                    } label: {
                        Label("Review Apps to Quit…", systemImage: "list.bullet")
                    }
                    .disabled(!canReview)
                    .help(canReview ? "Review eligible listed apps before quitting. Manual review ignores the timer and AOM pause."
                                    : "To review apps, turn on at least one rule that allows quitting.")
                }
            }
            .controlSize(.small)
            .padding(.horizontal, AOMSpace.rowInset)
            .padding(.vertical, AOMSpace.x2)
            .overlay(alignment: .top) { AOMRowDivider() }
        }
        // An empty rule list needs neither a 10-second timer nor a scan
        // of running apps. Re-evaluate immediately on add or removal.
        .aomVisibleTask(id: rules.map(\.bundleID)) {
            guard Self.sampleRule == nil, !rules.isEmpty else { return }
            while !Task.isCancelled {
                idle.refreshMemory()
                do { try await Task.sleep(for: .seconds(10)) } catch { return }
            }
        }
    }

    static func hasQuitRule(in rules: [FocusIdleRule]) -> Bool {
        rules.contains { $0.isEnabled && $0.mayQuit }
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
        HStack(spacing: AOMSpace.x2) {
            FocusAppIconView(bundleID: rule.bundleID)
                .opacity(row.app == nil ? 0.5 : 1)
            VStack(alignment: .leading, spacing: 1) {
                Text(rule.name)
                    .aomText(AOMFont.body, rule.isEnabled ? AOMColor.text : AOMColor.textGuide)
                    .lineLimit(1)
                    .help(rule.name)
                Text(status)
                    .aomText(AOMFont.callout.monospacedDigit(), statusColor)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .help(status)
            }
            .layoutPriority(1)
            Spacer(minLength: AOMSpace.x2)
            VStack(alignment: .leading, spacing: AOMSpace.x1) {
                HStack(spacing: AOMSpace.x2) {
                    Picker("Hide timer for \(rule.name)", selection: Binding(get: { rule.hideAfterMinutes }, set: { var r = rule; r.hideAfterMinutes = $0; update(r) })) {
                        Text("Never Hide").tag(Int?.none)
                        ForEach(FocusIntervalChoices.including(rule.hideAfterMinutes, in: FocusIdleRule.hideChoices), id: \.self) {
                            Text("Hide After \($0) min").tag(Int?.some($0))
                        }
                    }
                    .help("Hides \(rule.name) after it has been idle this long")
                    Picker("Quit timer for \(rule.name)", selection: Binding(get: { rule.quitAfterMinutes }, set: { var r = rule; r.quitAfterMinutes = $0; update(r) })) {
                        Text("No Quit Timer").tag(Int?.none)
                        ForEach(FocusIntervalChoices.including(rule.quitAfterMinutes, in: FocusIdleRule.quitChoices), id: \.self) { minutes in
                            Text("Quit After \(FocusDurationFormat.short(TimeInterval(minutes) * 60))").tag(Int?.some(minutes))
                        }
                    }
                    .help("This timer is separate from quitting when memory runs low.")
                }
                .labelsHidden()
                .fixedSize()
                Toggle("Allow low-memory quits", isOn: pressureBinding)
                    .toggleStyle(.checkbox)
                    .font(AOMFont.callout)
                    .accessibilityLabel("Allow quitting \(rule.name) when memory runs low")
                    .help("Applies separately from the quit timer when low-memory quitting is on in Memory.")
            }
#if DEBUG || AOM_INTERNAL_PREVIEWS
            .aomPreviewSection("focus.idleControls", [
                "quitTimer": rule.quitAfterMinutes != nil, "lowMemory": pressureBinding.wrappedValue,
                "ruleEnabled": rule.isEnabled
            ])
#endif
            Toggle("Rule for \(rule.name)", isOn: Binding(get: { rule.isEnabled }, set: { var r = rule; r.isEnabled = $0; update(r) }))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .help(rule.isEnabled ? "Turns this rule off" : "Turns this rule on")
            Menu {
                menuItems
            } label: {
                Image(systemName: "ellipsis.circle")
                    .aomText(AOMFont.body.weight(.medium), AOMColor.textSecondary)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .tint(AOMColor.textSecondary)
            .fixedSize()
            .frame(width: AOMIcon.hitArea, height: AOMIcon.hitArea)
            .help("More for \(rule.name)")
            .accessibilityLabel("More for \(rule.name)")
        }
        .padding(.horizontal, AOMSpace.rowInset)
        .padding(.vertical, AOMSpace.x1 + AOMSpace.x0_5)
        .frame(minHeight: AOMSize.rowDetail)
        .overlay(alignment: .top) { AOMRowDivider(inset: AOMSpace.rowSymbolInset) }
        .contextMenu { menuItems }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(rule.name), \(status)")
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
                Picker("Only apps idle for at least", selection: $settings.settings.memoryPressureMinimumIdleMinutes) {
                    ForEach(FocusIntervalChoices.including(options.memoryPressureMinimumIdleMinutes, in: Self.minimumIdleChoices), id: \.self) {
                        Text("\($0) min").tag($0)
                    }
                }
            }
            .disabled(!options.idleAppsEnabled || !options.memoryPressureEnabled)
        }
        .aomPageLifecycle(minimumInterval: 5, onActivate: { idle.refreshPressure() })
        .aomVisibleTask {
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(10)) } catch { return }
                guard !Task.isCancelled else { return }
                idle.refreshPressure()
            }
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
