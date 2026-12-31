import AOMCore
import AppKit
import Combine
import SwiftUI

/// The floating "ask first" card: when a rule wants to move something to the
/// Trash, optimize, compress, extract or install, it asks here without taking
/// focus from the app in front. A batch or a lasting permission gets an
/// explicit review. Review… opens the page. Closing the card keeps the question waiting on
/// the page and in the status menu.
@MainActor
final class FolderRulesApprovalPanel {
    static let shared = FolderRulesApprovalPanel()

    private var panel: FolderRulesFloatingPanel?
    private var hosting: NSHostingView<FolderRulesApprovalRoot>?
    /// The question on the card.
    private var asked: UUID?
    private var cancellable: AnyCancellable?
    private var dismissed: Set<UUID> = []
    private weak var engine: FolderRulesEngine?

    func observe(_ engine: FolderRulesEngine) {
        self.engine = engine
        cancellable = engine.$approvals
            .receive(on: DispatchQueue.main)
            .sink { [weak self] approvals in MainActor.assumeIsolated { self?.update(approvals) } }
    }

    private func update(_ approvals: [FolderRuleApproval]) {
        dismissed = dismissed.intersection(approvals.map(\.id))
        let visible = approvals.filter { !dismissed.contains($0.id) }
        guard let engine, let first = visible.first else {
            asked = nil
            if let panel { AOMHUDWindow.dismiss(panel, then: { [weak self] in self?.letGo() }) }
            return
        }
        let card = FolderRulesApprovalCard(engine: engine, approval: first, remaining: visible.count - 1) { [weak self] in
            self?.dismissed.insert(first.id)
            self?.update(engine.approvals)
        }
        // 9.2 (re-review 10-25): one view for all questions. Made anew each time
        // a file came in, it forgot the checkbox, went to the screen the pointer
        // was on, and VoiceOver read the same question again.
        let root = FolderRulesApprovalRoot(card: card)
        let corner = panel.map { NSPoint(x: $0.frame.maxX, y: $0.frame.maxY) }
        let hosting = self.hosting ?? NSHostingView(rootView: root)
        hosting.rootView = root
        self.hosting = hosting
        let size = hosting.fittingSize
        let panel = self.panel ?? FolderRulesFloatingPanel(size: size)
        self.panel = panel
        if panel.contentView !== hosting { panel.contentView = hosting }
        if asked == first.id, let corner {
            // The same question with more items: the card grows downwards.
            panel.setContentSize(size)
            panel.setFrameOrigin(NSPoint(x: corner.x - size.width, y: corner.y - size.height))
            return
        }
        asked = first.id
        panel.setContentSize(size)
        if let screen = NSScreen.underPointer {
            let frame = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: frame.maxX - size.width - AOMSpace.x4, y: frame.maxY - size.height - AOMSpace.x4))
        }
        AOMHUDWindow.present(panel)
        NSAccessibility.post(element: panel, notification: .announcementRequested,
                             userInfo: [.announcement: first.question, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    /// 9.3.1: a question comes seldom, and its window and views stayed until AOM quit.
    private func letGo() {
        guard asked == nil else { return }
        panel?.contentView = nil
        panel = nil
        hosting = nil
    }
}

/// A floating, non-activating panel: clicks work without bringing AOM forward.
final class FolderRulesFloatingPanel: NSPanel {
    init(size: NSSize) {
        super.init(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: true)
        isFloatingPanel = true
        level = .floating
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        AOMHUDWindow.configure(self)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        isReleasedWhenClosed = false
        title = "Folder Rules"
    }

    override var canBecomeKey: Bool { true }
}

/// The card of the question asked now; another question starts with a fresh one.
struct FolderRulesApprovalRoot: View {
    let card: FolderRulesApprovalCard

    var body: some View { card.id(card.approval.id) }
}

struct FolderRulesApprovalCard: View {
    let engine: FolderRulesEngine
    let approval: FolderRuleApproval
    let remaining: Int
    let close: () -> Void
    @State private var alwaysAllow = false

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            HStack(spacing: AOMSpace.x2) {
                AOMModuleBadge(.folderRules, size: AOMIcon.listBadge)
                Text("Folder Rules").font(AOMFont.headline).foregroundStyle(AOMColor.text)
                Spacer(minLength: AOMSpace.x2)
                AOMIconButton("xmark", label: "Ask Later", action: close)
            }
            Text(approval.question)
                .aomText(AOMFont.headline, AOMColor.text)
                .fixedSize(horizontal: false, vertical: true)
            Text(detail)
                .aomText(AOMFont.callout, AOMColor.textGuide)
                .fixedSize(horizontal: false, vertical: true)
            // 7.53.6 (Astra 7.53.5 review): every step the approval runs, in
            // order — not only the first one that asks.
            if !approval.steps.isEmpty {
                Text("Steps: \(approval.steps)")
                    .aomText(AOMFont.callout, AOMColor.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("Steps: \(approval.steps.replacingOccurrences(of: " → ", with: ", then "))")
            }
            Toggle("Don't ask again for this rule", isOn: $alwaysAllow)
                .toggleStyle(.checkbox)
                .font(AOMFont.callout)
            HStack(spacing: AOMSpace.x2) {
                Button("Review…") {
                    FolderRulesModule.openPage()
                    close()
                }
                Spacer(minLength: AOMSpace.x2)
                Button(FolderRulesDecision.title(approval, skip: true)) {
                    FolderRulesDecision.choose(approval, engine: engine, skip: true)
                }
                    .help("Leaves these items alone; the rule won't ask about them again")
                Button(FolderRulesDecision.title(approval, alwaysAllow: alwaysAllow)) {
                    FolderRulesDecision.choose(approval, engine: engine, alwaysAllow: alwaysAllow)
                }
                    .aomPrimaryButton()
            }
            .aomButtonDefaults()
        }
        .padding(AOMSpace.x4)
        .frame(width: 360)
        .aomFloatingSurface(.panel)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Folder Rules: \(approval.question)")
    }

    private var detail: String {
        let names = approval.requests.map(\.info.name)
        var text = "“\(approval.ruleName)” in \(approval.folderName)"
        if names.count > 1 {
            text += ": " + names.prefix(3).joined(separator: ", ") + (names.count > 3 ? " and \(names.count - 3) more" : "")
        }
        if remaining > 0 { text += ". \(remaining) more \(remaining == 1 ? "question waits" : "questions wait") on the page." }
        return text
    }
}

/// The compact card can only name a few files. Review every path before a
/// batch decision or a permanent grant, keeping the displayed requests fixed.
@MainActor
enum FolderRulesDecision {
    static func title(_ approval: FolderRuleApproval, skip: Bool = false, alwaysAllow: Bool = false) -> String {
        let verb = skip ? "Skip" : approval.verb
        return approval.requests.count > 1 || alwaysAllow ? verb + "…" : verb
    }

    static func choose(_ approval: FolderRuleApproval, engine: FolderRulesEngine, skip: Bool = false, alwaysAllow: Bool = false) {
        if approval.requests.count > 1 || alwaysAllow {
            let alert = NSAlert()
            alert.messageText = skip ? "Skip these \(approval.requests.count) items?" : approval.question
            var detail = "“\(approval.ruleName)” in \(approval.folderName)."
            if skip { detail += " The rule won't ask about these items again." }
            else {
                detail += " \(approval.steps)"
                if alwaysAllow { detail += "\nFuture matches will also run without asking. Replacing an installed app still asks." }
            }
            alert.informativeText = detail
            let list = ScrollView {
                LazyVStack(alignment: .leading, spacing: AOMSpace.x2) {
                    ForEach(approval.requests) { request in
                        Text(verbatim: FolderRulesSafety.display(request.info.url))
                            .font(AOMFont.callout)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                }
                .padding(AOMSpace.x2)
            }.frame(width: 360, height: CGFloat(min(6, approval.requests.count)) * 38)
            let view = NSHostingView(rootView: list)
            view.frame.size = view.fittingSize
            alert.accessoryView = view
            alert.addButton(withTitle: "Cancel")
            alert.addButton(withTitle: skip ? "Skip" : (alwaysAllow ? "Run and Always Allow" : approval.verb))
            guard AOMOverlayActivation.runModal(alert) == .alertSecondButtonReturn else { return }
        }
        // The engine checks full equality, not just an approval group UUID.
        if skip { engine.skip(approval) } else { engine.approve(approval, alwaysAllow: alwaysAllow) }
    }
}
