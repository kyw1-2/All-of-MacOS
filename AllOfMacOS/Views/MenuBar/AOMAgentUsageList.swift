import AOMCore
import SwiftUI

/// 9.16: every account with its own usage, opened by a press on the panel's
/// rings. Orca (stablyai/orca) keeps usage, the accounts and the way to add
/// one in the one place a person looks at; here that place is the panel. The
/// account with the least left stands first. Nothing in it needs Settings.
struct AOMAgentUsageList: View {
    let cells: [AOMAgentUsage.Cell]
    @Binding var selected: String?
    let refresh: () -> Void
    let close: () -> Void
    let open: () -> Void
    @ObservedObject private var monitor = AgentLimitsMonitor.shared

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x1) {
            HStack(spacing: AOMSpace.x1) {
                Text("Agent Usage").aomText(AOMFont.section, AOMColor.text).accessibilityAddTraits(.isHeader)
                Spacer()
                Button(action: refresh) {
                    ZStack {
                        if monitor.isAsking { ProgressView().controlSize(.small) } else { Image(systemName: "arrow.clockwise") }
                    }
                    .frame(width: AOMIcon.hitArea, height: AOMIcon.hitArea)
                    .contentShape(Rectangle())
                }
                .buttonStyle(AOMRowButtonStyle(radius: AOMRadius.control, dips: true))
                .disabled(monitor.isAsking || PresetManager.isUIPreview)
                .help("Refresh all usage")
                .accessibilityLabel(monitor.isAsking ? "Refreshing usage" : "Refresh all usage")
                Button("Done", action: close).keyboardShortcut(.cancelAction)
            }
            ForEach(AOMAgentUsage.ranked(cells)) { cell in
                AOMDivider()
                AOMAgentUsageListRow(cell: cell, isOpen: selected == cell.id) {
                    AOMStatusPanelController.unfold { selected = selected == cell.id ? nil : cell.id }
                }
            }
            AOMDivider()
            AOMAddAccountLine {
                Button(action: open) {
                    Image(systemName: "gearshape").frame(width: AOMIcon.hitArea, height: AOMIcon.hitArea).contentShape(Rectangle())
                }
                .buttonStyle(AOMRowButtonStyle(radius: AOMRadius.control, dips: true))
                .help("Names, removing and switching off: Settings › AI & Agents")
                .accessibilityLabel("Agent Limits Settings")
            }
        }
        .controlSize(.small)
    }

    // MARK: Opened from elsewhere

    /// The line on Now is asked to open its list.
    static let wished = Notification.Name("AOMAgentUsageListWished")
    @MainActor private static var isWished = false

    @MainActor static func wish() {
        isWished = true
        NotificationCenter.default.post(name: wished, object: nil)
    }

    @MainActor static func takeWish() -> Bool {
        defer { isWished = false }
        return isWished
    }
}

/// One account: a bar for each limit and when the first begins anew. Without a
/// reading it says why, with the button that helps beside it.
struct AOMAgentUsageListRow: View {
    let cell: AOMAgentUsage.Cell
    let isOpen: Bool
    let press: () -> Void
    @ObservedObject private var setup = AgentSetUp.shared
    @ObservedObject private var accounts = AgentAccounts.shared

    /// The button that helps stands in the row itself, not behind a press.
    private var showsHelp: Bool {
        guard let account = cell.account else { return cell.canSetUp || setup.steps[cell.agent] != nil }
        let state = accounts.state(of: account.id)
        return cell.canSetUp || state.step != nil || state.problem != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x1) {
            Button(action: press) {
                VStack(alignment: .leading, spacing: AOMSpace.x1) {
                    HStack(spacing: AOMSpace.x2) {
                        AOMAgentMark(agent: cell.agent).frame(width: AOMSize.usageAppIcon, height: AOMSize.usageAppIcon)
                        Text(cell.title).aomText(AOMFont.body.weight(.medium), AOMColor.text).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: AOMSpace.x2)
                        if let reset = cell.nextReset {
                            Text(reset).aomText(AOMFont.callout.monospacedDigit(), AOMColor.textGuide).fixedSize()
                        } else if let word = cell.word, !showsHelp {
                            Text(word).aomText(AOMFont.callout, AOMColor.textGuide).fixedSize()
                        }
                        Image(systemName: isOpen ? "chevron.down" : "chevron.right").aomText(AOMFont.caption.weight(.semibold), AOMColor.textGuide)
                            .frame(width: AOMSpace.x3)
                    }
                    if cell.percent != nil {
                        HStack(spacing: AOMSpace.x4) { ForEach(cell.fixedLines) { AOMUsageMeter(line: $0, tint: cell.agent.tint) } }
                    }
                }
                .padding(.vertical, AOMSpace.x1)
                .contentShape(Rectangle())
            }
            .buttonStyle(AOMRowButtonStyle(radius: AOMRadius.control, dips: true))
            .help(cell.help)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(cell.title) usage")
            .accessibilityValue([cell.accessibleValue, cell.nextReset].compactMap { $0 }.joined(separator: ", "))
            .accessibilityAddTraits(.aomIf(isOpen, [.isButton, .isSelected]))
            .accessibilityHint(isOpen ? "Hides its limits" : "Shows every limit with its times")
            if let why = cell.reason, cell.percent == nil || isOpen || cell.account != nil {
                Text(why).aomText(AOMFont.callout, AOMColor.text).fixedSize(horizontal: false, vertical: true)
            }
            AOMUsageProblem(cell: cell)
            if showsHelp { AOMUsageSetUp(cell: cell) }
            AOMCodexUseLine(cell: cell)
            if isOpen { details }
        }
    }

    @ViewBuilder private var details: some View {
        if let email = cell.email { Text(email).aomText(AOMFont.callout, AOMColor.textGuide).textSelection(.enabled) }
        AOMUsageReadings(cell: cell)
        if !showsHelp, cell.account != nil || cell.agent == .claude { AOMUsageSetUp(cell: cell) }
        AOMUsageRefresh(cell: cell)
    }
}

/// "5h", a bar and "62%".
struct AOMUsageMeter: View {
    let line: AOMAgentUsage.Line
    let tint: AOMTint

    var body: some View {
        HStack(spacing: AOMSpace.x1) {
            Text(line.title).aomText(AOMFont.callout.monospacedDigit(), AOMColor.textGuide).fixedSize()
            ProgressView(value: Double(line.percent ?? 0) / 100)
                .controlSize(.small)
                .tint(line.isTight ? AOMColor.warning : tint.bottomColor)
                .labelsHidden()
            Text(line.figure).aomText(AOMFont.callout.weight(line.isLead ? .semibold : .regular).monospacedDigit(), line.isTight ? AOMColor.warningText : AOMColor.text)
                .fixedSize()
        }
        .frame(maxWidth: .infinity)
    }
}

/// 9.18: which of its accounts Codex works with, and the press that changes
/// it: a check mark at the one in use, as macOS has it in its own lists, and a
/// button at each of the others. Nothing for the other agents, or while Codex
/// has one account only.
struct AOMCodexUseLine: View {
    let cell: AOMAgentUsage.Cell
    @ObservedObject private var accounts = AgentAccounts.shared
    @ObservedObject private var codex = CodexSwitch.shared

    var body: some View {
        if cell.agent == .codex {
            if let account = cell.account {
                if !cell.canSetUp, accounts.state(of: account.id).step == nil { AOMCodexUseButton(account: account) }
            } else if !accounts.accounts(of: .codex).isEmpty, !cell.signsIn {
                Label("In use in Codex", systemImage: "checkmark").aomText(AOMFont.callout, AOMColor.textGuide)
                    .help("The account Codex works with on this Mac, in its app and in Terminal")
            }
        }
    }
}

struct AOMCodexUseButton: View {
    let account: AgentAccount
    @ObservedObject private var codex = CodexSwitch.shared

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x1) {
            if codex.target == account.id, let phase = codex.phase {
                HStack(spacing: AOMSpace.x2) {
                    ProgressView().controlSize(.small).accessibilityHidden(true)
                    Text(phase.words).aomText(AOMFont.callout, AOMColor.text).fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.updatesFrequently)
                    if phase.canCancel { Button("Cancel") { codex.cancel() }.accessibilityLabel("Cancel, \(account.title)") }
                }
            } else {
                Button("Use in Codex") { codex.use(account.id) }
                    .disabled(codex.target != nil)
                    .help(Self.help)
                    .accessibilityLabel("Use \(account.title) in Codex")
                if let problem = codex.problems[account.id] {
                    Text(problem).aomText(AOMFont.callout, AOMColor.warningText).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .controlSize(.small)
    }

    static let help = "Closes Codex, has it work with this account and opens it again. If Codex is at work, AOM waits until it is done. The chats on this Mac stay, and the account in use now stays here, one press away. Codex in Terminal changes with it. Only ever by your press: OpenAI doesn’t allow changing accounts to get around a usage limit."
}

/// Another account, one press away: its maker's page opens, and the row with
/// its usage is there once somebody signed in.
struct AOMAddAccountLine<Trailing: View>: View {
    @ViewBuilder let trailing: () -> Trailing
    @ObservedObject private var accounts = AgentAccounts.shared

    var body: some View {
        HStack(spacing: AOMSpace.x2) {
            Text("Add Account").aomText(AOMFont.callout, AOMColor.textGuide)
            ForEach(CodingAgent.allCases.filter(\.takesAccounts), id: \.self) { agent in
                Button { accounts.add(agent) } label: { Label(agent.shortName, systemImage: "plus") }
                    .disabled(!accounts.canAdd(agent))
                    .help(AOMAddAccount.help(agent, canAdd: accounts.canAdd(agent)))
                    .accessibilityLabel("Add \(agent.shortName) Account")
            }
            Spacer(minLength: 0)
            trailing()
        }
        .help(AOMAddAccount.others)
    }
}

/// The same on Today, where the header has room for one symbol.
struct AOMAddAccountMenu: View {
    @ObservedObject private var accounts = AgentAccounts.shared

    var body: some View {
        Menu {
            ForEach(CodingAgent.allCases.filter(\.takesAccounts), id: \.self) { agent in
                Button("Add \(agent.shortName) Account") { accounts.add(agent) }.disabled(!accounts.canAdd(agent))
            }
            AOMDivider()
            Text(AOMAddAccount.others)
            Button("Manage Accounts…") { AOMSettingsLink.open(AOMSettingsLink.agentAccounts) }
        } label: {
            Image(systemName: "plus").frame(width: AOMIcon.hitArea, height: AOMIcon.hitArea).contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(AOMRowButtonStyle(radius: AOMRadius.control, dips: true))
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("Add Account")
        .help("Add Account")
    }
}

enum AOMAddAccount {
    static func help(_ agent: CodingAgent, canAdd: Bool) -> String {
        guard canAdd else { return "\(agent.name)’s command isn’t on this Mac yet" }
        return "Opens the sign-in in your browser; choose the account to add there. \(agent.name) keeps it in a folder of AOM’s own, and the account you work with stays as it is. AOM sees no password."
            + (agent == .codex ? " OpenAI limits how many paid accounts one Mac can use." : "")
    }

    /// The agents that can't have another one, and why.
    static var others: String {
        "Antigravity: " + (CodingAgent.antigravity.oneAccountReason ?? "")
    }
}

/// An added account's own buttons.
struct AgentAccountButtons: View {
    let account: AgentAccount
    @ObservedObject private var accounts = AgentAccounts.shared

    var body: some View {
        let state = accounts.state(of: account.id)
        HStack(spacing: AOMSpace.x2) {
            if let step = state.step {
                if case .browser(.some) = step { Button("Open Page Again") { accounts.signIn(account.id) } }
                Button("Cancel") { accounts.cancel(account.id) }
            } else if state.isNew || state.trouble == .signedOut || state.problem != nil {
                Button("Sign In") { accounts.signIn(account.id) }
                    .accessibilityLabel("Sign In, \(account.title)")
                    .help(AOMAddAccount.help(account.agent, canAdd: true))
                if state.isNew { Button("Don’t Add") { accounts.cancel(account.id) } } else { remove }
            } else { remove }
        }
        .controlSize(.small)
    }

    private var remove: some View {
        Button("Remove…") { accounts.confirmRemoval(account.id) }
            .accessibilityLabel("Remove \(account.title)")
            .help("Signs out of this account in AOM. \(account.agent.name) itself stays signed in.")
    }
}
