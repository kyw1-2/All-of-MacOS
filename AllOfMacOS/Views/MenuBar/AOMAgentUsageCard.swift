import AOMCore
import SwiftUI

/// What is used of each coding agent's limits on the Now page: one line, a ring
/// for each agent with its app's icon inside, and beside it the percentages of
/// its five hours and its week. Opening Now asks once; nothing polls. When a
/// limit begins anew stands in its details, a press away (9.6.1).
struct AOMAgentUsageCard: View {
    let close: () -> Void
    let resized: () -> Void
    @ObservedObject private var monitor = AgentLimitsMonitor.shared
    @ObservedObject private var setUp = AgentSetUp.shared
    @AppStorage private var isOn: Bool

    init(close: @escaping () -> Void, resized: @escaping () -> Void) {
        (self.close, self.resized) = (close, resized)
        _isOn = AppStorage(wrappedValue: false, AOMExtra.agentLimits.key)
    }

    var body: some View {
        TimelineView(.everyMinute) { time in content(now: time.date) }
    }

    private func content(now: Date) -> some View {
        let isPreview = PresetManager.isUIPreview, limits = isPreview ? AOMAgentUsage.sample(now) : monitor.limits
        let cells = isPreview ? AOMAgentUsage.cells(limits, troubles: [:], present: [], now: now) : isOn ? monitor.cells(now: now) : []
        return VStack(spacing: 0) {
            if !cells.isEmpty { AOMAgentUsageLine(cells: cells, open: open, refresh: { monitor.ask(ifOlderThan: 0) }, resized: resized) }
        }
        // It may come once the panel is open.
        .onAppear {
            resized()
            if !isPreview { monitor.ask() }
        }
        .onChange(of: cells.map { $0.lines.map(\.id) }) { _, _ in DispatchQueue.main.async(execute: resized) }
    }

    private func open() {
        close()
        DispatchQueue.main.async { AOMSettingsLink.open(AOMSettingsLink.agentLimits) }
    }
}

/// The agents side by side.
struct AOMAgentUsageLine: View {
    let cells: [AOMAgentUsage.Cell]
    let open: () -> Void
    let refresh: () -> Void
    var resized: () -> Void = {}
    @State private var expanded: CodingAgent?
    @FocusState private var ringFocus: CodingAgent?

    private func dismiss() {
        let previous = expanded
        expanded = nil
        DispatchQueue.main.async { ringFocus = previous }
    }

    var body: some View {
        VStack(spacing: AOMSpace.x2) {
            HStack(spacing: 0) {
                ForEach(cells) { cell in
                    AOMAgentUsageButton(cell: cell, style: AOMPanelPressStyle(scale: AOMMenuBarPanelStyle.tilePressScale),
                                        open: open, disclose: {
                        if expanded == cell.agent { dismiss() } else { expanded = cell.agent }
                    }) {
                        AOMAgentRingCell(cell: cell, isNarrow: cells.count > 3)
                            .padding(.vertical, cells.count > 3 ? AOMSpace.x1 : 0)
                            .frame(maxWidth: .infinity, minHeight: AOMSize.actionRow)
                            .background(expanded == cell.agent ? AOMColor.chromeSelection : Color.clear,
                                        in: RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous))
                            .contentShape(Rectangle())
                    }
                    .accessibilityAddTraits(.aomIf(expanded == cell.agent, .isSelected))
                    .focused($ringFocus, equals: cell.agent)
                }
            }
            // A child popover can take key away from the nonactivating panel.
            if let cell = cells.first(where: { $0.agent == expanded }) {
                Divider()
                AOMUsageDetails(cell: cell, close: dismiss, open: open)
                    .padding(.horizontal, AOMSpace.x2)
                    // "Refreshing…", a problem or a further limit makes it taller while it is open.
                    .onGeometryChange(for: CGFloat.self, of: \.size.height) { _ in DispatchQueue.main.async(execute: resized) }
            }
        }
        #if DEBUG || AOM_INTERNAL_PREVIEWS
        .onAppear {
            if PresetManager.isUIPreview && ProcessInfo.processInfo.arguments.contains("--aom-preview-expanded-usage") {
                expanded = .antigravity
            }
        }
        #endif
        .onChange(of: expanded) { _, current in
            if !PresetManager.isUIPreview {
                let panel = AOMStatusPanelController.shared
                if current != nil {
                    panel.escapeStep = { dismiss(); return true }
                } else { panel.escapeStep = nil }
            }
            DispatchQueue.main.async(execute: resized)
        }
        .onChange(of: cells.map(\.agent)) { _, agents in
            if let expanded, !agents.contains(expanded) { dismiss() }
        }
        .onDisappear {
            if expanded != nil && !PresetManager.isUIPreview { AOMStatusPanelController.shared.escapeStep = nil }
        }
        .padding(.vertical, AOMSpace.x1)
        .padding(.horizontal, AOMSpace.x1)
        .aomPanelTile()
        .aomActionMenu(ring: AOMMenuBarPanelStyle.tileRadius) {
            [.settings("Agent Limits", at: AOMSettingsLink.agentLimits),
             AOMBarAction(id: "agentLimits.ask", title: "Refresh", identity: .neutral("arrow.clockwise"), run: refresh)]
        }
    }
}

/// The same disclosure in Now and Today. A press never starts a download;
/// where the cell says Sign In, it does that.
struct AOMAgentUsageButton<Style: ButtonStyle, Content: View>: View {
    let cell: AOMAgentUsage.Cell
    let style: Style
    let open: () -> Void
    var disclose: (() -> Void)? = nil
    @ViewBuilder let content: () -> Content

    @State private var showing = false
    @FocusState private var focused: Bool

    var body: some View {
        Button {
            if cell.signsIn { AgentSetUp.shared.begin(cell.agent) } else if let disclose { disclose() } else { showing = true }
        } label: { content() }
            .buttonStyle(style)
            .focused($focused)
            .help(cell.help)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(cell.signsIn ? "Sign In, \(cell.agent.name)" : "\(cell.agent.name) usage")
            .accessibilityValue(cell.accessibleValue)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint(cell.signsIn ? "Opens its sign-in in your browser" : "Show usage details and refresh options")
            .popover(isPresented: $showing) {
                AOMUsageDetails(cell: cell, close: { showing = false }, open: open)
                    .padding(AOMSpace.x4)
                    .frame(width: AOMSize.menuPanelWidth)
            }
            .onChange(of: showing) { _, visible in if !visible { focused = true } }
    }
}

struct AOMUsageDetails: View {
    let cell: AOMAgentUsage.Cell
    let close: () -> Void
    let open: () -> Void
    @ObservedObject private var setup = AgentSetUp.shared
    @ObservedObject private var monitor = AgentLimitsMonitor.shared

    private func previousGroup(of limit: AgentLimit) -> String? {
        guard let index = cell.readings.firstIndex(where: { $0.id == limit.id }), index > 0 else { return nil }
        return cell.readings[index - 1].group
    }

    /// One line: Antigravity counts four limits, and the panel holds them all.
    private func times(_ limit: AgentLimit) -> String {
        let reset = limit.resets.map { "\(limit.isOver(at: cell.now) ? "Reset" : "Resets") \(AgentLimitsMonitor.clock($0, now: cell.now))" }
        return [reset, "Read \(AgentLimitsMonitor.clock(limit.seen, now: cell.now))"].compactMap { $0 }.joined(separator: " · ")
    }

    var body: some View {
        let agent = cell.agent
        let busy = monitor.asking.contains(agent)
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            HStack {
                AOMAgentMark(agent: agent).frame(width: AOMSize.usageAppIcon, height: AOMSize.usageAppIcon)
                Text(agent.name).aomText(AOMFont.section, AOMColor.text).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Done", action: close).keyboardShortcut(.cancelAction)
            }
            if let why = cell.reason {
                Text(why).aomText(AOMFont.callout, AOMColor.text).fixedSize(horizontal: false, vertical: true)
            }
            if cell.percent == nil, let problem = setup.problems[agent], problem != cell.reason {
                Text(problem).aomText(AOMFont.callout, AOMColor.warningText)
            }
            ForEach(cell.readings) { limit in
                let isNow = !limit.isOver(at: cell.now) && !limit.isStale(at: cell.now)
                if limit.id == cell.readings.first?.id || limit.group != previousGroup(of: limit) { Divider() }
                VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                    HStack {
                        Text([limit.group, limit.name].compactMap { $0 }.joined(separator: " ").capitalizedFirst)
                        Spacer()
                        Text(AOMAgentUsage.figure(limit, now: cell.now))
                            .aomText(AOMFont.headline.monospacedDigit(), isNow && limit.percent >= 90 ? AOMColor.warningText : AOMColor.text)
                            .fixedSize()
                    }
                    .aomText(AOMFont.body, AOMColor.text)
                    Text(times(limit)).aomText(AOMFont.callout, AOMColor.textGuide)
                }
                .accessibilityElement(children: .combine)
            }
            if cell.canSetUp || setup.steps[agent] != nil {
                AgentSetUpButtons(agent: agent, trouble: cell.trouble, step: setup.steps[agent])
            }
            Divider()
            HStack {
                Button(busy ? "Checking…" : "Refresh \(agent.name)") { monitor.ask(ifOlderThan: 0, [agent]) }
                    .disabled(busy || setup.steps[agent] != nil || PresetManager.isUIPreview)
                Spacer()
                Button("Settings…") { close(); open() }
            }
        }
        .controlSize(.small)
    }
}

/// Today's table: the agents by name, with room for it there.
/// The fixed columns keep missing periods distinct from a reported zero.
/// Agents may also report windows other than five hours and one week.
struct AOMAgentTable: View {
    let cells: [AOMAgentUsage.Cell]
    let note: String?
    @ObservedObject private var monitor = AgentLimitsMonitor.shared
    let open: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: AOMSpace.x2) {
                Text("Agent Usage").aomText(AOMFont.cardTitle, AOMColor.text).accessibilityAddTraits(.isHeader)
                Spacer()
                if !monitor.asking.isEmpty {
                    ProgressView().controlSize(.small).accessibilityLabel("Refreshing usage")
                } else if let seen = cells.flatMap(\.readings).map(\.seen).max() {
                    Text(AOMDayRibbon.clock(of: seen)).aomText(AOMFont.caption, AOMColor.textGuide)
                        .help("The newest reading. Each agent’s details have its own time.")
                        .accessibilityLabel("Last reading \(seen.formatted(date: .abbreviated, time: .shortened))")
                }
                Button { monitor.ask(ifOlderThan: 0) } label: {
                    Image(systemName: "arrow.clockwise")
                        .frame(width: AOMIcon.hitArea, height: AOMIcon.hitArea)
                        .contentShape(Rectangle())
                }
                .buttonStyle(AOMRowButtonStyle(radius: AOMRadius.control, dips: true))
                .disabled(!monitor.asking.isEmpty || PresetManager.isUIPreview)
                .accessibilityLabel("Refresh all usage")
                .help("Refresh all usage")
                ForEach(["5 hours", "7 days"], id: \.self) { title in
                    Text(title).aomText(AOMFont.callout, AOMColor.textGuide)
                        .frame(width: AOMSize.usageFigures, alignment: .trailing)
                }
            }
            .padding(.bottom, AOMSpace.x1)
            ForEach(cells) { cell in
                AOMAgentUsageButton(cell: cell, style: AOMRowButtonStyle(radius: AOMRadius.control, dips: true), open: open) {
                    AOMAgentUsageRow(cell: cell)
                }
            }
            if let note {
                Text(note).aomText(AOMFont.callout, AOMColor.warningText)
                    .fixedSize(horizontal: false, vertical: true).padding(.top, AOMSpace.x1)
            }
        }
        .padding(.horizontal, AOMSpace.x1)
    }
}

/// What the line shows, in words and numbers. Pure.
enum AOMAgentUsage {
    /// "5h 62%".
    struct Line: Identifiable, Equatable {
        /// Its length in minutes.
        let id: Int
        let title: String
        /// nil since it began anew: nobody has said it yet.
        let percent: Int?
        /// The one the ring shows.
        let isLead: Bool
        var isTight: Bool { (percent ?? 0) >= 90 }
        /// 9.13: "100%" beside a full ring was read as all of it left.
        var figure: String {
            guard let percent else { return "—" }
            return percent >= 100 ? "Used up" : "\(percent)%"
        }
    }

    struct Cell: Identifiable, Equatable {
        let agent: CodingAgent
        /// Of the limit with the least left, as in the menu bar. nil: nobody
        /// told it lately, and the ring is dotted.
        let percent: Int?
        let lines: [Line]
        /// In place of the lines, when an agent told nothing.
        let word: String?
        /// A press does what the word says.
        let canSetUp: Bool
        /// All its limits, with their times.
        let help: String
        let readings: [AgentLimit]
        let trouble: AgentTrouble?
        let reason: String?
        let now: Date

        /// Its word is the action: nothing to read first, one press.
        var signsIn: Bool { canSetUp && trouble == .signedOut }

        var fixedLines: [Line] {
            guard word == nil else { return [] }
            let standard = [300, 10_080].map { minutes in
                lines.first { $0.id == minutes } ?? Line(id: minutes, title: minutes == 300 ? "5h" : "7d", percent: nil, isLead: false)
            }
            return standard + lines.filter { $0.id != 300 && $0.id != 10_080 }
        }

        var accessibleValue: String {
            var parts = fixedLines.map { line in
                line.title + " " + (line.percent.map { "\($0)% used" } ?? "not reported")
            }
            if let reason { parts.append(reason) }
            if let seen = readings.map(\.seen).max() {
                parts.append("Read " + seen.formatted(date: .abbreviated, time: .shortened))
            }
            return parts.joined(separator: ", ")
        }
        var id: String { agent.rawValue }

        func percentage(for minutes: Int) -> String {
            guard let value = lines.first(where: { $0.id == minutes })?.percent else { return "—" }
            return "\(value)%"
        }
    }

    /// One for each agent. Where it counts its models apart, the fullest
    /// stands for each length; the others are in the help.
    static func cells(_ limits: [AgentLimit], troubles: [CodingAgent: AgentTrouble], present: Set<CodingAgent>,
                      steps: [CodingAgent: AgentSetUp.Step] = [:], asking: Set<CodingAgent> = [], now: Date) -> [Cell] {
        CodingAgent.allCases.compactMap { agent in
            let own = limits.filter { $0.agent == agent }, trouble = troubles[agent]
            guard !own.isEmpty || present.contains(agent) else { return nil }
            let known = own.map { limit in
                let name = [limit.group, limit.name].compactMap { $0 }.joined(separator: " ").capitalizedFirst
                return [name + ": " + AgentLimitsMonitor.words(limit, now: now), AgentLimitsMonitor.age(limit, now: now)].compactMap { $0 }.joined(separator: ", ")
            }
            let fresh = own.filter { !$0.isStale(at: now) }
            guard let lead = AgentLimits.tightest(fresh, at: now) else {
                let busy = asking.contains(agent)
                let trouble = busy ? nil : trouble
                let why = steps[agent].map(AgentSetUp.words) ?? trouble.map { AgentLimitsMonitor.words($0, of: agent) }
                    ?? (busy ? "Checking usage…" : reason(own, now: now))
                let fallback = busy ? "Asking…" : word(own, now: now)
                return Cell(agent: agent, percent: nil, lines: [], word: steps[agent].map(word) ?? trouble.map(word) ?? fallback,
                            canSetUp: steps[agent] == nil && AgentSetUp.title(trouble, of: agent) != nil,
                            help: ([agent.name, why] + known).joined(separator: "\n"), readings: own, trouble: trouble, reason: why, now: now)
            }
            let lines = Set(fresh.map(\.minutes)).sorted().compactMap { minutes -> Line? in
                let these = fresh.filter { $0.minutes == minutes }
                guard let shown = AgentLimits.tightest(these, at: now) ?? these.first else { return nil }
                return Line(id: minutes, title: shown.short, percent: shown.isOver(at: now) ? nil : shown.percent, isLead: lead.minutes == minutes)
            }
            return Cell(agent: agent, percent: lead.percent, lines: lines, word: nil, canSetUp: false, help: ([agent.name] + known).joined(separator: "\n"),
                        readings: own, trouble: trouble,
                        reason: asking.contains(agent) ? "Refreshing…" : trouble == .missing ? "From local activity" : trouble.map { AgentLimitsMonitor.words($0, of: agent) }, now: now)
        }
    }

    /// 9.5.9: "Expired" stood for a figure that is only old and for a period
    /// that is over, and "Asking…" where nobody asked. Pure.
    static func word(_ own: [AgentLimit], now: Date) -> String {
        guard !own.isEmpty else { return "Not read" }
        return own.filter { !$0.isOver(at: now) }.max { $0.used < $1.used }.map { "Was \($0.percent)%" } ?? "New period"
    }

    static func reason(_ own: [AgentLimit], now: Date) -> String {
        guard !own.isEmpty else { return "Not read yet" }
        if own[0].agent == .harness { return "Open DeepSeek Harness to update these figures." }
        return own.allSatisfy { $0.isOver(at: now) } ? "A new period began. Its use hasn’t been read yet." : "These figures are old. Refresh to update them."
    }

    /// One limit in its agent's details.
    static func figure(_ limit: AgentLimit, now: Date) -> String {
        limit.isOver(at: now) ? "Previous period · \(limit.percent)%" : limit.isStale(at: now) ? "Last \(limit.percent)%" : "\(limit.percent)% used"
    }

    /// Only once little is left: which limit it is, and when it begins anew.
    static func note(_ limits: [AgentLimit], now: Date) -> String? {
        guard let limit = AgentLimits.tightest(limits.filter { !$0.isStale(at: now) }, at: now), limit.percent >= 90, let resets = limit.resets else { return nil }
        return "\(limit.owner) \(limit.name) resets \(AgentLimitsMonitor.clock(resets, now: now))"
    }

    /// Short enough for its place beside a ring.
    static func word(_ trouble: AgentTrouble) -> String {
        switch trouble {
        case .missing: "Set Up"
        case .signedOut: "Sign In"
        case .old: "Update"
        case .none: "No limits"
        case .silent: "No answer"
        }
    }

    static func word(_ step: AgentSetUp.Step) -> String {
        switch step {
        case .getting(let part): part.map { "Get \(Int($0 * 100))%" } ?? "Getting…"
        case .browser: "Browser…"
        }
    }

    static func sample(_ now: Date) -> [AgentLimit] {
        func limit(_ agent: CodingAgent, _ minutes: Int, _ used: Double, _ left: Double, _ group: String? = nil) -> AgentLimit {
            AgentLimit(agent: agent, minutes: minutes, used: used, resets: now.addingTimeInterval(left * 60), seen: now, group: group)
        }
        return [limit(.claude, 300, 15, 100), limit(.claude, 10_080, 29, 6_600), limit(.codex, 300, 0, 300), limit(.codex, 10_080, 100, 4_400),
                limit(.antigravity, 300, 92, 45, "Gemini"), limit(.antigravity, 10_080, 41, 7_300, "Gemini"),
                limit(.antigravity, 300, 0, 300, "Claude and GPT"), limit(.antigravity, 10_080, 7, 7_300, "Claude and GPT"),
                limit(.harness, 300, 42, 200), limit(.harness, 10_080, 18, 8_100)]
    }
}

/// The panel's: a ring and small figures beside it, or under it where a fourth
/// agent leaves no room for them there.
struct AOMAgentRingCell: View {
    let cell: AOMAgentUsage.Cell
    var isNarrow = false

    var body: some View {
        // Nearer to its own ring than to the next one.
        let layout = isNarrow ? AnyLayout(VStackLayout(spacing: AOMSpace.x1)) : AnyLayout(HStackLayout(spacing: AOMSpace.x1))
        layout {
            ZStack {
                if let percent = cell.percent {
                    AOMRing(fraction: Double(percent) / 100, tint: cell.agent.tint, lineWidth: 4)
                } else {
                    // Dots: there is no reading, which isn't 0 %.
                    Circle().inset(by: 1).stroke(cell.agent.tint.bottomColor, style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [0.1, 4]))
                }
                AOMAgentMark(agent: cell.agent).frame(width: AOMSize.usageAppIcon, height: AOMSize.usageAppIcon)
            }
            .frame(width: AOMSize.usageRing, height: AOMSize.usageRing)
            VStack(alignment: isNarrow ? .center : .leading, spacing: 1) {
                if let word = cell.word { Text(word == "Set Up" ? "Details…" : word).aomText(AOMFont.caption.weight(cell.canSetUp ? .semibold : .regular), cell.canSetUp ? AOMColor.accent : AOMColor.textGuide) }
                ForEach(cell.fixedLines) { line in
                    HStack(spacing: AOMSpace.x1) {
                        Text(line.title).aomText(AOMFont.caption.monospacedDigit(), AOMColor.textGuide)
                        // 9.5.8: the column is as wide as its widest value, in type as heavy as
                        // it gets. A width in points cut "100%" to "10…".
                        // 9.13: "Used up" is the widest, where a limit is spent.
                        ZStack(alignment: .trailing) {
                            Text("Used up").font(AOMFont.caption.weight(.semibold).monospacedDigit()).hidden()
                            Text(line.figure)
                                .aomText(AOMFont.caption.weight(line.isLead ? .semibold : .regular).monospacedDigit(), line.isTight ? AOMColor.warningText : AOMColor.text)
                        }
                    }
                }
            }
            .lineLimit(1)
            // The hidden value keeps the rings still while the figures change.
            .fixedSize()
        }
        .contentShape(Rectangle())
    }
}

/// Today's: the name and its columns.
struct AOMAgentUsageRow: View {
    let cell: AOMAgentUsage.Cell

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: AOMSpace.x2) {
                AOMAgentMark(agent: cell.agent).frame(width: AOMSize.usageAppIcon, height: AOMSize.usageAppIcon)
                Text(cell.agent.name).aomText(AOMFont.body, AOMColor.text)
                Spacer(minLength: 0)
                if let word = cell.word {
                    Text(cell.canSetUp ? (AgentSetUp.actionTitle(cell.trouble, of: cell.agent) ?? word) : word).aomText(AOMFont.callout.weight(.medium), cell.canSetUp ? AOMColor.accent : AOMColor.textGuide)
                } else {
                    ForEach([300, 10_080], id: \.self) { minutes in
                        let line = cell.lines.first { $0.id == minutes }
                        Text(cell.percentage(for: minutes))
                            .aomText(AOMFont.body.weight(line?.isTight == true ? .bold : .medium).monospacedDigit(),
                                     line?.isTight == true ? AOMColor.warningText : AOMColor.text)
                            .frame(width: AOMSize.usageFigures, alignment: .trailing)
                    }
                }
            }
            .frame(minHeight: AOMSize.rowSingle)
            ForEach(cell.lines.filter { $0.id != 300 && $0.id != 10_080 }) { line in
                Text("\(line.title)  \(line.percent.map { "\($0)%" } ?? "—")")
                    .aomText(AOMFont.callout.monospacedDigit(), line.isTight ? AOMColor.warningText : AOMColor.textGuide)
            }
        }
        .contentShape(Rectangle())
    }
}

/// An agent by its app's own icon, as it is in the Dock. Without the app, a
/// plain symbol in the agent's colour.
struct AOMAgentMark: View {
    let agent: CodingAgent
    @MainActor static var icons: [CodingAgent: NSImage] = [:]

    var body: some View {
        if let icon = Self.icon(agent) {
            Image(nsImage: icon).resizable().accessibilityHidden(true)
        } else {
            Image(systemName: agent.symbol).font(AOMFont.headline.weight(.semibold)).foregroundStyle(agent.tint.bottomColor).accessibilityHidden(true)
        }
    }

    @MainActor static func icon(_ agent: CodingAgent) -> NSImage? {
        if let known = icons[agent] { return known }
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: agent.appID) else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: app.path)
        icons[agent] = icon
        return icon
    }
}

extension CodingAgent {
    /// The desktop app it comes in.
    var appID: String {
        switch self {
        case .claude: "com.anthropic.claudefordesktop"
        case .codex: "com.openai.codex"
        case .antigravity: "com.google.antigravity"
        case .harness: "com.deepseek.dsh"
        }
    }

    var symbol: String {
        switch self {
        case .claude: "asterisk"
        case .codex: "chevron.left.forwardslash.chevron.right"
        case .antigravity: "triangle"
        case .harness: "terminal"
        }
    }
}
