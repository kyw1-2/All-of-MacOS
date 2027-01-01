import AOMCore
import SwiftUI

/// What is used of each coding agent's limits on the Now page: one line, a ring
/// for each agent with its app's icon inside, and beside it the percentages of
/// its five hours and its week. Opening Now asks once; nothing polls.
/// 9.16: a press opens the list of every account right there, with Refresh,
/// Sign In and Add Account in it, so nobody has to look for them in Settings.
struct AOMAgentUsageCard: View {
    let close: () -> Void
    let resized: () -> Void
    @ObservedObject private var monitor = AgentLimitsMonitor.shared
    @ObservedObject private var setUp = AgentSetUp.shared
    @ObservedObject private var accounts = AgentAccounts.shared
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
            if !cells.isEmpty { AOMAgentUsageLine(cells: cells, open: open, refresh: { monitor.askAll(ifOlderThan: 0) }, resized: resized) }
        }
        // It may come once the panel is open.
        .onAppear {
            resized()
            if !isPreview { monitor.askAll() }
        }
        .onChange(of: cells.map { [$0.id] + $0.lines.map { String($0.id) } }) { _, _ in resized() }
    }

    private func open() {
        close()
        DispatchQueue.main.async { AOMSettingsLink.open(AOMSettingsLink.agentAccounts) }
    }
}

/// The agents side by side; the added accounts are one more ring at the end.
struct AOMAgentUsageLine: View {
    let cells: [AOMAgentUsage.Cell]
    let open: () -> Void
    let refresh: () -> Void
    var resized: () -> Void = {}
    @State private var isListed = false
    /// The row that shows all its limits with their times.
    @State private var selected: String?
    @FocusState private var ringFocus: String?
    private static let more = "more"

    private func dismiss() {
        let previous = selected ?? Self.more
        AOMStatusPanelController.unfold { (isListed, selected) = (false, nil) }
        DispatchQueue.main.async { ringFocus = previous }
    }

    private func press(_ id: String?) {
        if isListed, selected == id { dismiss() } else { AOMStatusPanelController.unfold { (isListed, selected) = (true, id) } }
    }

    private func isOpen(_ id: String?) -> Bool { isListed && selected == id }

    var body: some View {
        let agents = cells.filter { $0.account == nil }, added = cells.filter { $0.account != nil }
        let places = agents.count + (added.isEmpty ? 0 : 1)
        // Five side by side have room for "5h" and "7d" once, at the left.
        let named = places > 4 ? agents.first { $0.word == nil }?.id : nil
        VStack(spacing: AOMSpace.x2) {
            HStack(spacing: 0) {
                ForEach(agents) { cell in
                    AOMAgentUsageButton(cell: cell, style: AOMPanelPressStyle(scale: AOMMenuBarPanelStyle.tilePressScale),
                                        open: open, disclose: { press(cell.id) }) {
                        ring(AOMAgentRingCell(cell: cell, isNarrow: places > 2, hasTitles: named == nil || named == cell.id), isOpen: isOpen(cell.id), places: places)
                    }
                    .accessibilityAddTraits(.aomIf(isOpen(cell.id), .isSelected))
                    .focused($ringFocus, equals: cell.id)
                }
                if let tightest = AOMAgentUsage.ranked(added).first {
                    Button { press(nil) } label: {
                        ring(AOMAgentRingCell(cell: tightest, isNarrow: places > 2, hasTitles: places < 3, more: added.count), isOpen: isOpen(nil), places: places)
                    }
                    .buttonStyle(AOMPanelPressStyle(scale: AOMMenuBarPanelStyle.tilePressScale))
                    .help(added.map(\.help).joined(separator: "\n\n"))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(added.count == 1 ? "1 added account" : "\(added.count) added accounts")
                    .accessibilityValue("\(tightest.title), \(tightest.accessibleValue)")
                    .accessibilityAddTraits(.aomIf(isOpen(nil), .isSelected))
                    .accessibilityHint("Shows every account")
                    .focused($ringFocus, equals: Self.more)
                }
            }
            // A child popover can take key away from the nonactivating panel.
            if isListed {
                AOMDivider()
                AOMAgentUsageList(cells: cells, selected: $selected, refresh: refresh, close: dismiss, open: open)
                    .padding(.horizontal, AOMSpace.x2)
                    .transition(.opacity)
                    // "Refreshing…", a problem or a further limit makes it taller while it is open.
                    .onGeometryChange(for: CGFloat.self, of: \.size.height) { _ in resized() }
            }
        }
        #if DEBUG || AOM_INTERNAL_PREVIEWS
        .onAppear {
            if PresetManager.isUIPreview && ProcessInfo.processInfo.arguments.contains("--aom-preview-expanded-usage") {
                press(CodingAgent.antigravity.rawValue)
            }
        }
        #endif
        // Opened from elsewhere: the tile on Tools.
        .onAppear { if AOMAgentUsageList.takeWish() { isListed = true } }
        .onReceive(NotificationCenter.default.publisher(for: AOMAgentUsageList.wished)) { _ in
            if AOMAgentUsageList.takeWish() { AOMStatusPanelController.unfold { (isListed, selected) = (true, nil) } }
        }
        .onChange(of: isListed) { _, _ in
            holdEscape()
            resized()
        }
        .onChange(of: selected) { _, _ in resized() }
        .onChange(of: cells.map(\.id)) { _, ids in
            if let selected, !ids.contains(selected) { self.selected = nil }
        }
        .onDisappear {
            if isListed && !PresetManager.isUIPreview { AOMStatusPanelController.shared.escapeStep = nil }
        }
        .padding(.vertical, AOMSpace.x1)
        .padding(.horizontal, AOMSpace.x1)
        .aomPanelTile()
        .aomActionMenu(ring: AOMMenuBarPanelStyle.tileRadius) {
            [.settings("Agent Limits", at: AOMSettingsLink.agentLimits),
             AOMBarAction(id: "agentLimits.ask", title: "Refresh", identity: .neutral("arrow.clockwise"), run: refresh)]
        }
    }

    /// Esc closes the list first, then the panel.
    private func holdEscape() {
        guard !PresetManager.isUIPreview else { return }
        AOMStatusPanelController.shared.escapeStep = isListed ? { dismiss(); return true } : nil
    }

    private func ring(_ cell: AOMAgentRingCell, isOpen: Bool, places: Int) -> some View {
        cell.padding(.vertical, places > 2 ? AOMSpace.x1 : 0)
            .frame(maxWidth: .infinity, minHeight: AOMSize.actionRow)
            .background(isOpen ? AOMColor.chromeSelection : Color.clear, in: RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous))
            .contentShape(Rectangle())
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
            if cell.signsIn { cell.signIn() } else if let disclose { disclose() } else { showing = true }
        } label: { content() }
            .buttonStyle(style)
            .focused($focused)
            .help(cell.help)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(cell.signsIn ? "Sign In, \(cell.title)" : "\(cell.title) usage")
            .accessibilityValue(cell.accessibleValue)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint(cell.signsIn ? "Opens its sign-in in your browser" : "Show usage details and refresh options")
            .aomPopover(isPresented: $showing) {
                // 9.18 (AOM-UX-04): Done and Esc give the keys back to the
                // button. A click somewhere else took them there, and they
                // jumped back.
                AOMUsageDetails(cell: cell, close: {
                    showing = false
                    DispatchQueue.main.async { focused = true }
                }, open: open)
                    .padding(AOMSpace.x4)
                    .frame(width: AOMSize.menuPanelWidth)
            }
    }
}

struct AOMUsageDetails: View {
    let cell: AOMAgentUsage.Cell
    let close: () -> Void
    let open: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            HStack {
                AOMAgentMark(agent: cell.agent).frame(width: AOMSize.usageAppIcon, height: AOMSize.usageAppIcon)
                Text(cell.title).aomText(AOMFont.section, AOMColor.text).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Done", action: close).keyboardShortcut(.cancelAction)
            }
            if let email = cell.email { Text(email).aomText(AOMFont.callout, AOMColor.textGuide).textSelection(.enabled) }
            if let why = cell.reason {
                Text(why).aomText(AOMFont.callout, AOMColor.text).fixedSize(horizontal: false, vertical: true)
            }
            AOMUsageProblem(cell: cell)
            AOMUsageReadings(cell: cell)
            AOMUsageSetUp(cell: cell)
            AOMCodexUseLine(cell: cell)
            AOMDivider()
            HStack {
                AOMUsageRefresh(cell: cell)
                Spacer()
                Button("Settings…") { close(); open() }
            }
        }
        .controlSize(.small)
    }
}

/// Every limit of one account, with its times.
struct AOMUsageReadings: View {
    let cell: AOMAgentUsage.Cell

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
        ForEach(cell.readings) { limit in
            let isNow = !limit.isOver(at: cell.now) && !limit.isStale(at: cell.now)
            if limit.id == cell.readings.first?.id || limit.group != previousGroup(of: limit) { AOMDivider() }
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
    }
}

/// What went wrong, where nothing was read since.
struct AOMUsageProblem: View {
    let cell: AOMAgentUsage.Cell
    @ObservedObject private var setup = AgentSetUp.shared

    var body: some View {
        if cell.account == nil, cell.percent == nil, let problem = setup.problems[cell.agent], problem != cell.reason {
            Text(problem).aomText(AOMFont.callout, AOMColor.warningText).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The button that helps: the agent's own, or an added account's Sign In.
struct AOMUsageSetUp: View {
    let cell: AOMAgentUsage.Cell
    @ObservedObject private var setup = AgentSetUp.shared

    var body: some View {
        if let account = cell.account {
            AgentAccountButtons(account: account)
        } else if cell.canSetUp || setup.steps[cell.agent] != nil {
            AgentSetUpButtons(agent: cell.agent, trouble: cell.trouble, step: setup.steps[cell.agent])
        }
    }
}

struct AOMUsageRefresh: View {
    let cell: AOMAgentUsage.Cell
    @ObservedObject private var setup = AgentSetUp.shared
    @ObservedObject private var monitor = AgentLimitsMonitor.shared
    @ObservedObject private var accounts = AgentAccounts.shared

    var body: some View {
        let state = cell.account.map { accounts.state(of: $0.id) }
        let busy = state?.isAsking ?? monitor.asking.contains(cell.agent), waits = state.map { $0.step != nil || $0.isNew } ?? (setup.steps[cell.agent] != nil)
        Button(busy ? "Checking…" : "Refresh \(cell.title)") {
            if let account = cell.account { accounts.ask(ifOlderThan: 0, [account.id]) } else { monitor.ask(ifOlderThan: 0, [cell.agent]) }
        }
        .disabled(busy || waits || PresetManager.isUIPreview)
    }
}

/// Today's table: the agents by name, with room for it there.
/// The fixed columns keep missing periods distinct from a reported zero.
/// Agents may also report windows other than five hours and one week.
struct AOMAgentTable: View {
    let cells: [AOMAgentUsage.Cell]
    let note: String?
    @ObservedObject private var monitor = AgentLimitsMonitor.shared
    @ObservedObject private var accounts = AgentAccounts.shared
    let open: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: AOMSpace.x2) {
                Text("Agent Usage").aomText(AOMFont.cardTitle, AOMColor.text).accessibilityAddTraits(.isHeader)
                Spacer()
                if monitor.isAsking {
                    ProgressView().controlSize(.small).accessibilityLabel("Refreshing usage")
                } else if let seen = cells.flatMap(\.readings).map(\.seen).max() {
                    Text(AOMDayRibbon.clock(of: seen)).aomText(AOMFont.caption, AOMColor.textGuide)
                        .help("The newest reading. Each agent’s details have its own time.")
                        .accessibilityLabel("Last reading \(seen.aomStamp)")
                }
                AOMAddAccountMenu()
                Button { monitor.askAll(ifOlderThan: 0) } label: {
                    Image(systemName: "arrow.clockwise")
                        .frame(width: AOMIcon.hitArea, height: AOMIcon.hitArea)
                        .contentShape(Rectangle())
                }
                .buttonStyle(AOMRowButtonStyle(radius: AOMRadius.control, dips: true))
                .disabled(monitor.isAsking || PresetManager.isUIPreview)
                .accessibilityLabel("Refresh all usage")
                .help("Refresh all usage")
                ForEach(["5 hours", "7 days"], id: \.self) { title in
                    Text(title).aomText(AOMFont.callout, AOMColor.textGuide)
                        .frame(width: AOMSize.usageFigures, alignment: .trailing)
                }
            }
            .padding(.bottom, AOMSpace.x1)
            ForEach(AOMAgentUsage.inOrder(cells)) { cell in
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
        /// 9.16: nil is the one the agent works with on this Mac.
        var account: AgentAccount? = nil
        /// 9.18: what the account Codex works with is called, once there was another.
        var ownTitle: String? = nil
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
        var title: String { account?.title ?? ownTitle ?? agent.name }
        @MainActor var email: String? { account?.email ?? (account == nil ? AgentAccounts.shared.owners[agent] : nil) }

        @MainActor func signIn() {
            if let account { AgentAccounts.shared.signIn(account.id) } else { AgentSetUp.shared.begin(agent) }
        }

        /// "Resets 16:10": the first of its limits to begin anew.
        var nextReset: String? {
            readings.filter { !$0.isOver(at: now) && !$0.isStale(at: now) }.compactMap(\.resets).min().map { "Resets \(AgentLimitsMonitor.clock($0, now: now))" }
        }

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
                parts.append("Read " + seen.aomStamp)
            }
            return parts.joined(separator: ", ")
        }
        var id: String { [agent.rawValue, account.map { "#" + $0.id }].compactMap { $0 }.joined(separator: ".") }

        func percentage(for minutes: Int) -> String {
            guard let value = lines.first(where: { $0.id == minutes })?.percent else { return "—" }
            return "\(value)%"
        }
    }

    /// One for each agent. Where it counts its models apart, the fullest
    /// stands for each length; the others are in the help.
    static func cells(_ limits: [AgentLimit], troubles: [CodingAgent: AgentTrouble], present: Set<CodingAgent>,
                      steps: [CodingAgent: AgentSetUp.Step] = [:], asking: Set<CodingAgent> = [], titles: [CodingAgent: String] = [:], now: Date) -> [Cell] {
        CodingAgent.allCases.compactMap { agent in
            let own = limits.filter { $0.agent == agent && $0.account == nil }
            guard !own.isEmpty || present.contains(agent) else { return nil }
            let trouble = troubles[agent], step = steps[agent]
            return cell(agent, nil, title: titles[agent], own, trouble: trouble, step: step, busy: asking.contains(agent), problem: nil,
                        canSetUp: step == nil && AgentSetUp.title(trouble, of: agent) != nil, now: now)
        }
    }

    /// 9.16: one for each added account.
    static func cells(of accounts: [AgentAccount], _ limits: [AgentLimit], states: [String: AgentAccounts.State], now: Date) -> [Cell] {
        accounts.map { account in
            let state = states[account.id] ?? .init()
            // Only signing in helps here; the command itself is the agent's row's.
            let isOut = state.trouble == .signedOut || state.isNew
            return cell(account.agent, account, limits.filter { $0.account == account.id }, trouble: isOut ? .signedOut : state.trouble, step: state.step,
                        busy: state.isAsking, problem: state.problem, canSetUp: state.step == nil && isOut, now: now)
        }
    }

    private static func cell(_ agent: CodingAgent, _ account: AgentAccount?, title ownTitle: String? = nil, _ own: [AgentLimit], trouble: AgentTrouble?, step: AgentSetUp.Step?,
                             busy: Bool, problem: String?, canSetUp: Bool, now: Date) -> Cell {
        let title = account?.title ?? ownTitle ?? agent.name
        let known = own.map { limit in
            let name = [limit.group, limit.name].compactMap { $0 }.joined(separator: " ").capitalizedFirst
            return [name + ": " + AgentLimitsMonitor.words(limit, now: now), AgentLimitsMonitor.age(limit, now: now)].compactMap { $0 }.joined(separator: ", ")
        }
        let fresh = own.filter { !$0.isStale(at: now) }
        guard let lead = AgentLimits.tightest(fresh, at: now) else {
            let trouble = busy ? nil : trouble
            let why = step.map(AgentSetUp.words) ?? problem ?? trouble.map { AgentLimitsMonitor.words($0, of: agent) }
                ?? (busy ? "Checking usage…" : reason(own, now: now))
            let fallback = busy ? "Asking…" : word(own, now: now)
            return Cell(agent: agent, account: account, ownTitle: ownTitle, percent: nil, lines: [], word: step.map(word) ?? trouble.map(word) ?? fallback,
                        canSetUp: canSetUp && trouble != nil,
                        help: ([title, why] + known).joined(separator: "\n"), readings: own, trouble: trouble, reason: why, now: now)
        }
        let lines = Set(fresh.map(\.minutes)).sorted().compactMap { minutes -> Line? in
            let these = fresh.filter { $0.minutes == minutes }
            guard let shown = AgentLimits.tightest(these, at: now) ?? these.first else { return nil }
            return Line(id: minutes, title: shown.short, percent: shown.isOver(at: now) ? nil : shown.percent, isLead: lead.minutes == minutes)
        }
        return Cell(agent: agent, account: account, ownTitle: ownTitle, percent: lead.percent, lines: lines, word: nil, canSetUp: false, help: ([title] + known).joined(separator: "\n"),
                    readings: own, trouble: trouble,
                    reason: busy ? "Refreshing…" : problem ?? (trouble == .missing ? "From local activity" : trouble.map { AgentLimitsMonitor.words($0, of: agent) }), now: now)
    }

    /// For the list: the one with the least left first, then those without a
    /// reading, which say why.
    static func ranked(_ cells: [Cell]) -> [Cell] {
        cells.enumerated().sorted { one, other in
            switch (one.element.percent, other.element.percent) {
            case (let one?, let other?) where one != other: one > other
            case (.some, nil): true
            case (nil, .some): false
            default: one.offset < other.offset
            }
        }
        .map(\.element)
    }

    /// For the table on Today: an agent's accounts under the agent.
    static func inOrder(_ cells: [Cell]) -> [Cell] {
        CodingAgent.allCases.flatMap { agent in cells.filter { $0.agent == agent && $0.account == nil } + cells.filter { $0.agent == agent && $0.account != nil } }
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

/// The panel's: a ring and small figures beside it, or under it from three
/// agents on. 9.16: beside three rings "Used up" touched the next ring.
struct AOMAgentRingCell: View {
    let cell: AOMAgentUsage.Cell
    var isNarrow = false
    /// Without them the lines are the neighbours' own: five hours over seven days.
    var hasTitles = true
    /// How many added accounts it stands for, by the one with the least left.
    var more: Int?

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
                if let more {
                    Text("+\(more)").aomText(AOMFont.callout.weight(.semibold).monospacedDigit(), AOMColor.text)
                } else {
                    AOMAgentMark(agent: cell.agent).frame(width: AOMSize.usageAppIcon, height: AOMSize.usageAppIcon)
                }
            }
            .frame(width: AOMSize.usageRing, height: AOMSize.usageRing)
            VStack(alignment: isNarrow ? .center : .leading, spacing: 1) {
                if let word = cell.word { Text(word == "Set Up" ? "Details…" : word).aomText(AOMFont.caption.weight(cell.canSetUp ? .semibold : .regular), cell.canSetUp ? AOMColor.accent : AOMColor.textGuide) }
                ForEach(cell.fixedLines) { line in
                    HStack(spacing: AOMSpace.x1) {
                        if hasTitles { Text(line.title).aomText(AOMFont.caption.monospacedDigit(), AOMColor.textGuide) }
                        // 9.5.8: the column is as wide as its widest value, in type as heavy as
                        // it gets. A width in points cut "100%" to "10…".
                        // 9.13: "Used up" is the widest, where a limit is spent.
                        ZStack(alignment: hasTitles ? .trailing : .center) {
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
                Text(cell.title).aomText(AOMFont.body, AOMColor.text).lineLimit(1).truncationMode(.middle)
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
    /// When an agent's app was last looked for in vain. 9.18: the menu bar's
    /// title asked macOS for it again with every reading.
    @MainActor private static var missed: [CodingAgent: TimeInterval] = [:]

    var body: some View {
        if let icon = Self.icon(agent) {
            Image(nsImage: icon).resizable().accessibilityHidden(true)
        } else {
            Image(systemName: agent.symbol).font(AOMFont.headline.weight(.semibold)).foregroundStyle(agent.tint.bottomColor).accessibilityHidden(true)
        }
    }

    @MainActor static func icon(_ agent: CodingAgent) -> NSImage? {
        if let known = icons[agent] { return known }
        let now = ProcessInfo.processInfo.systemUptime
        if let last = missed[agent], now - last < 600 { return nil }
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: agent.appID) else {
            missed[agent] = now
            return nil
        }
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
