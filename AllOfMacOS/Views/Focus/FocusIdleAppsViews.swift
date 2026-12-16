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

    var body: some View {
        let options = settings.settings
        let rules = lists.lists.idleRules
        AOMSection("Idle Apps", detail: rules.isEmpty ? nil : "\(rules.count)", help: Self.help,
                   // 7.68 (redesign P2): what is never touched and the
                   // wait after waking, under the rules rather than behind ⓘ.
                   footer: "Never touched: Finder, All of MacOS, the app in front, and apps playing or recording audio. Nothing is hidden or quit in the first \(Int(FocusIdleAppsController.wakeGrace / 60)) minutes after the Mac wakes.") {
            AOMToggleRow("Hide or quit idle apps", detail: "Only the apps listed here, after the time you set",
                         symbol: "moon.zzz", isOn: $settings.settings.idleAppsEnabled)
            if FocusSystemProbes.isAudioCheckUnsupported {
                AOMSettingRow("Idle rules need macOS 14.2 or later", symbol: "info.circle",
                              help: "This version doesn't report which apps are playing or recording audio, so Focus leaves them open.") {
                    EmptyView()
                }
            }
            if !rules.isEmpty {
                AOMPageTimeline(every: 5) { context in
                    let rows = idle.rows(now: context.date)
                    ForEach(rows) { row in
                        FocusIdleRuleRow(row: row, now: context.date, enabled: options.idleAppsEnabled,
                                         update: { lists.updateIdleRule($0) }, remove: { remove(row.rule) })
                    }
                }
            }
            HStack(spacing: AOMSpace.x2) {
                FocusAddAppMenu(excluded: Set(rules.map(\.bundleID))) { app in
                    lists.addIdleRule(for: app)
                }
                if rules.isEmpty {
                    Text("Add an app to set its idle time.")
                        .aomText(AOMFont.callout, AOMColor.textGuide)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: AOMSpace.x2)
                if !rules.isEmpty {
                    let canReview = Self.hasQuitRule(in: rules)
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
            guard !rules.isEmpty else { return }
            while !Task.isCancelled {
                idle.refreshMemory()
                do { try await Task.sleep(for: .seconds(10)) } catch { return }
            }
        }
    }

    static func hasQuitRule(in rules: [FocusIdleRule]) -> Bool {
        rules.contains { $0.isEnabled && $0.mayQuit }
    }
}

/// One idle-app rule.
struct FocusIdleRuleRow: View {
    let row: FocusIdleRow
    let now: Date
    let enabled: Bool
    let update: (FocusIdleRule) -> Void
    let remove: () -> Void

    var body: some View {
        let rule = row.rule
        HStack(spacing: AOMSpace.x2) {
            FocusAppIconView(bundleID: rule.bundleID)
                .opacity(row.app == nil ? 0.5 : 1)
            VStack(alignment: .leading, spacing: 1) {
                Text(rule.name)
                    .aomText(AOMFont.body, rule.isEnabled ? AOMColor.text : AOMColor.textSecondary)
                    .lineLimit(1)
                Text(row.statusLine(now: now))
                    .aomText(AOMFont.callout.monospacedDigit(), statusColor)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .layoutPriority(1)
            Spacer(minLength: AOMSpace.x2)
            Picker("Hide", selection: Binding(get: { rule.hideAfterMinutes }, set: { var r = rule; r.hideAfterMinutes = $0; update(r) })) {
                Text("Never Hide").tag(Int?.none)
                ForEach(FocusIdleRule.hideChoices, id: \.self) { Text("Hide After \($0) min").tag(Int?.some($0)) }
            }
            .labelsHidden()
            .fixedSize()
            .help("Hides \(rule.name) after it has been idle this long")
            Picker("Quit", selection: Binding(get: { rule.quitAfterMinutes }, set: { var r = rule; r.quitAfterMinutes = $0; update(r) })) {
                Text("Never Quit").tag(Int?.none)
                ForEach(FocusIdleRule.quitChoices, id: \.self) { minutes in
                    Text("Quit After \(FocusDurationFormat.short(TimeInterval(minutes * 60)))").tag(Int?.some(minutes))
                }
            }
            .labelsHidden()
            .fixedSize()
            .help("Quits \(rule.name) after it has been idle this long")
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
        .accessibilityLabel("\(rule.name), \(row.statusLine(now: now))")
    }

    @ViewBuilder private var menuItems: some View {
        let rule = row.rule
        Toggle("Quit Early When Memory Runs Low", isOn: Binding(get: { rule.quitsUnderMemoryPressure },
                                                              set: { var r = rule; r.quitsUnderMemoryPressure = $0; update(r) }))
        Divider()
        Button("Remove \(rule.name)", action: remove)
    }

    private var statusColor: Color {
        switch row.exclusion {
        case .playingAudio?, .recording?, .frontmost?: return AOMColor.textSecondary
        case .aomPaused?, .pausedForApp?, .audioUnknown?: return AOMColor.warningText
        default: return AOMColor.textSecondary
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
            AOMToggleRow("When memory runs low, quit idle apps first",
                         detail: options.idleAppsEnabled ? "The idlest eligible app first, until pressure is normal"
                                                          : "Turn on idle-app rules above to use this", symbol: "memorychip",
                         isOn: $settings.settings.memoryPressureEnabled)
                .disabled(!options.idleAppsEnabled)
            AOMSettingRow("Only apps idle for at least", indent: true) {
                Picker("Only apps idle for at least", selection: $settings.settings.memoryPressureMinimumIdleMinutes) {
                    ForEach(Self.minimumIdleChoices, id: \.self) { Text("\($0) min").tag($0) }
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
