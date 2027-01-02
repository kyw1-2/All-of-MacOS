import AOMCore
import AppKit
import SwiftUI

/// Folder Rules (3.4.0, design-3.4.0 b.2 list + detail + inspector): the
/// watched folders on the left with each folder's rules under it, the rule
/// editor in the middle, and the preview, a test file and the rule's history
/// in the inspector. The module's master switch sits in the page header.
struct FolderRulesPage: View {
    @StateObject private var model = FolderRulesPageModel(engine: FolderRulesEngine.shared)
    @ObservedObject private var engine = FolderRulesEngine.shared
    @AOMStoredWidth("AOMFolderRulesListWidth") private var listWidth = AOMSize.moduleListIdeal
    @AppStorage("AOMFolderRulesInspector") private var showsInspector = false
    @AOMStoredWidth("AOMFolderRulesInspectorWidth") private var inspectorWidth = Double(AOMSize.inspectorIdeal)
    @Environment(\.undoManager) private var undoManager
    @State private var pageWidth: CGFloat = 0
    /// Whether the inspector fits now (Workbench 2 D02/D27): decided from
    /// the measured width with the shared policy, with hysteresis, so a
    /// window resized across the threshold doesn't flip it on every point.
    @State private var inspectorFits = false

    private static let inspectorRange = Double(AOMSize.inspectorWidth.lowerBound)...Double(AOMSize.inspectorWidth.upperBound)

    /// The stored list width, checked (D04) and shrunk while the detail
    /// needs the room; the stored value itself only changes by dragging.
    private var clampedListWidth: CGFloat {
        AOMPaneWidth.effective(stored: listWidth, range: AOMSize.moduleListRange, fallback: AOMSize.moduleListIdeal,
                               available: pageWidth,
                               reserved: AOMSize.detailMinimum + AOMWorkbenchPolicy.dividerAllowance)
    }

    /// The width left for the inspector beside the list and a 420 pt detail.
    private var inspectorRoom: CGFloat {
        AOMWorkbenchPolicy.inspectorRoom(available: pageWidth, list: clampedListWidth, detailMinimum: AOMSize.detailMinimum)
    }

    /// The inspector only opens when the list, a 420 pt detail and the
    /// inspector all fit; in a narrower window the preview shows in the detail.
    private func updateInspectorFits() {
        guard pageWidth > 0 else { return }
        let fits = AOMWorkbenchArrangement.resolve(
            available: pageWidth, listMinimum: CGFloat(AOMSize.moduleListRange.lowerBound),
            detailMinimum: AOMSize.detailMinimum, inspectorMinimum: AOMSize.inspectorWidth.lowerBound,
            inspectorRequested: true, current: inspectorFits ? .listDetailInspector : .listDetail,
            list: clampedListWidth).showsInspectorBeside
        if fits != inspectorFits { inspectorFits = fits }
    }

    private var isInspectorShown: Bool { showsInspector && inspectorFits && model.draft != nil }
    private var inspectorOpen: Bool {
        model.draft != nil && (inspectorFits ? isInspectorShown : model.showsInlinePreview)
    }

    private var shownInspectorWidth: CGFloat {
        AOMPaneWidth.effective(stored: inspectorWidth, range: Self.inspectorRange, fallback: Double(AOMSize.inspectorIdeal),
                               available: inspectorRoom, reserved: 0)
    }

    private func toggleInspector() {
        guard model.draft != nil else { return }
        if inspectorFits {
            withAnimation(AOMMotion.panel) { showsInspector.toggle() }
        } else {
            withAnimation(AOMMotion.standard) { model.showsInlinePreview.toggle() }
        }
    }

    var body: some View {
        page
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // The page's width, which the inspector doesn't change (the
            // detail gives way), so the decision can't feed back into it.
            .background {
                GeometryReader { proxy in
                    Color.clear
                        .onAppear { pageWidth = proxy.size.width; updateInspectorFits() }
                        .onChange(of: proxy.size.width) { _, width in pageWidth = width; updateInspectorFits() }
                }
            }
            .onChange(of: inspectorFits) { _, fits in
                if fits && model.showsInlinePreview {
                    showsInspector = true
                    model.showsInlinePreview = false
                } else if !fits && showsInspector && model.draft != nil {
                    model.showsInlinePreview = true
                }
            }
            // Dragging the list wider can leave no room for the inspector.
            .onChange(of: listWidth) { _, _ in updateInspectorFits() }
        .aomPage("Folder Rules")
        .aomToolbarSubtitle(toolbarSubtitle)
        .aomPageToolbar { toolbarContent }
        .aomPageFocusedSceneValue(\.pageNewItem, AOMPageNewItem(title: "New Rule") {
            if !FolderRulesPageSamples.enabled { model.newRule() }
        })
        .aomToast(model.toast)
        .aomPageDeleteCommand {
            if !FolderRulesPageSamples.enabled { model.removeSelection(undoManager: undoManager) }
        }
        // Rules can be added or removed while the page is hidden.
        .aomPageLifecycle(onActivate: {
            model.selectDefault()
            if !FolderRulesPageSamples.enabled { engine.readRecords() }
            model.log.follow(engine)
            model.wake()
        }, onDeactivate: { model.rest() })
    }

    private var page: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: AOMSpace.x2) {
                if FolderRulesPageSamples.enabled {
                    AOMPageHeader("Folder Rules", subtitle: "\(model.config.rules.count) sample rules · Read-only · No folders watched")
                } else {
                    FolderRulesHeader(engine: engine) { model.selection = .activity }
                    FolderRulesNotices(model: model, engine: engine)
                }
            }
            .padding(.horizontal, AOMSpace.pageMargin)
            .padding(.top, AOMSpace.pageTop)
            columns
                .onKeyPress(.escape) { escape() }
        }
        .aomPageGround()
    }

    /// b.2's list + detail + inspector as plain columns. Below this page
    /// header, `AOMListDetail` (whose `.inspector` expects to sit right under
    /// the toolbar) drew a blurred, toolbar-high band over the top of the
    /// list and the detail; plain columns don't.
    /// 7.40.2: Esc goes out one level, as on Files: the inspector folds
    /// first, then the selection clears. It did nothing here before.
    private func escape() -> KeyPress.Result {
        if model.turnOnPreview != nil {
            model.cancelTurnOn()
            return .handled
        }
        if inspectorOpen {
            toggleInspector()
            return .handled
        }
        guard model.selection != nil else { return .ignored }
        model.selection = nil
        return .handled
    }

    private var columns: some View {
        // 7.37 (D6): the preview snapshot's report of the wide layout.
        AOMPreviewLayoutReport.record("Folder Rules", width: pageWidth,
                                      arrangement: inspectorFits ? .listDetailInspector : .listDetail,
                                      panes: ["list": true, "detail": true, "inspector": isInspectorShown])
        return HStack(spacing: 0) {
            FolderRulesListColumn(model: model, engine: engine)
                .frame(maxHeight: .infinity)
                .padding(.leading, AOMSpace.pageMargin)
                .frame(width: clampedListWidth)
            AOMResizeDivider(width: $listWidth, range: AOMSize.moduleListRange, paneEdge: .leading,
                             displayed: clampedListWidth,
                             maximum: pageWidth > 0 ? pageWidth - AOMSize.detailMinimum - AOMWorkbenchPolicy.dividerAllowance : nil)
            FolderRulesDetail(model: model, engine: engine, inspectorOpen: inspectorOpen, toggleInspector: toggleInspector)
                .disabled(FolderRulesPageSamples.enabled)
                .frame(minWidth: AOMSize.detailMinimum, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            if isInspectorShown {
                HStack(spacing: 0) {
                    AOMResizeDivider(width: $inspectorWidth, range: Self.inspectorRange, paneEdge: .trailing,
                                     displayed: shownInspectorWidth, maximum: inspectorRoom)
                    FolderRulesInspector(model: model, engine: engine)
                        .frame(maxHeight: .infinity)
                        .frame(width: shownInspectorWidth)
                        .disabled(FolderRulesPageSamples.enabled)
                }
                .transition(.aomSlide(.trailing))
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Inspector")
            }
        }
        // 7.8 (Codex WIN-01): the page below already lays the tint; a second
        // one here doubled it under the columns.
    }

    /// "3 of 5 rules on"; with no rules the header alone says so.
    private var toolbarSubtitle: String {
        let total = engine.config.rules.count
        guard total > 0 else { return "" }
        let on = engine.config.isEnabled ? engine.activeRules.count : 0
        return "\(on) of \(total) \(total == 1 ? "rule" : "rules") on"
    }

    @ToolbarContentBuilder private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Button("New Rule", systemImage: "plus") { model.newRule() }
                .help("New Rule in the selected folder")
                .disabled(FolderRulesPageSamples.enabled)
            AOMToolbarMoreMenu("Templates and Folders") {
                Section("Templates") {
                    ForEach(FolderRuleTemplates.all) { template in
                        Button(template.title) { model.add(template) }
                    }
                }
                Divider()
                Button("Add Folder…") { model.addFolder() }
                Button("Install Disk Image…") { FolderRulesModule.installDiskImage() }
            }
            .disabled(FolderRulesPageSamples.enabled)
        }
        ToolbarItem(placement: .automatic) {
            Button(action: toggleInspector) {
                Label(inspectorOpen ? "Hide Inspector" : "Show Inspector", systemImage: "sidebar.trailing")
            }
            .keyboardShortcut("i", modifiers: [.command, .option])
            .help(inspectorOpen ? "Hide file test and history (⌥⌘I)" : "Show file test and history (⌥⌘I)")
            .disabled(model.draft == nil)
        }
    }
}

/// "Folder Rules is on", the status line, Run Now and the master switch.
struct FolderRulesHeader: View {
    @ObservedObject var engine: FolderRulesEngine
    let showActivity: () -> Void
    @ObservedObject private var modules = AOMModuleSwitches.shared
    @State private var reviewsAll = false

    var body: some View {
        // 7.40.2: the module switch (Settings › Modules) stops the engine too.
        let moduleOn = modules.isOn(.folderRules)
        let on = engine.config.isEnabled && moduleOn
        let canRun = engine.isActive
        let runHelp = runInstruction(moduleOn: moduleOn, available: canRun)
        AOMPageHeader("Folder Rules", subtitle: moduleOn ? engine.statusDetail : "Folder watching is off",
                      status: moduleOn ? (status ?? AOMStatus(on ? "On" : "Off", tone: on ? .success : .neutral))
                                       : AOMStatus("Module Off", tone: .neutral),
                      help: "Folder Rules watches the folders on the left. Each new or changed item goes to the first rule that matches it, and that rule's actions run in order. Moves, renames and the Trash can be undone from the activity.") {
            // 9.16: every rule that is on, not the one in the editor. It says
            // which folders and how many items before anything changes.
            Button("Run All Rules…", systemImage: "play") { reviewsAll = true }
                .disabled(!canRun)
                .help(runHelp)
                .accessibilityHint(runHelp)
                .aomSheet(isPresented: $reviewsAll) {
                    FolderRulesRunAllSheet(model: FolderRulesRunAllModel(engine: engine), showActivity: showActivity) { reviewsAll = false }
                }
            Toggle("Folder Rules", isOn: Binding(get: { engine.config.isEnabled }, set: { engine.setMasterEnabled($0) }))
                .labelsHidden()
                .toggleStyle(.switch)
                .help(moduleOn ? (on ? "Turns Folder Rules off" : "Turns Folder Rules on") : runHelp)
                .accessibilityLabel("Folder Rules")
                .aomCoachAnchor("folderRules.toggle")
                .disabled(!moduleOn)
        }
        AOMModuleOffNotice(.folderRules)
    }

    private func runInstruction(moduleOn: Bool, available: Bool) -> String {
        if !moduleOn || !engine.moduleOn { return "Enable Folder Rules in Settings › Modules first" }
        if !engine.config.isEnabled { return "Turn on Folder Rules first" }
        if !engine.gateIsOpen() { return "Resume AOM to run folder rules" }
        return available ? "Shows what every rule that is on would do, then runs them" : "Turn on a complete rule first"
    }

    private var status: AOMStatus? {
        if engine.isRunning { return AOMStatus("Working", tone: .info, symbol: "arrow.triangle.2.circlepath") }
        if engine.config.isEnabled, !engine.gateIsOpen() { return AOMStatus("Paused with AOM", tone: .neutral, symbol: "pause.circle") }
        if engine.waitingCount > 0 { return AOMStatus("\(engine.waitingCount) waiting", tone: .warning) }
        return nil
    }
}

/// What needs the person: approvals, folder access, a rule turned off by the
/// loop guard, an unreadable rules file.
struct FolderRulesNotices: View {
    @ObservedObject var model: FolderRulesPageModel
    @ObservedObject var engine: FolderRulesEngine

    var body: some View {
        ForEach(engine.approvals) { approval in
            AOMNotice(.info, approval.question, detail: approvalDetail(approval)) {
                Button(FolderRulesDecision.title(approval, skip: true)) {
                    FolderRulesDecision.choose(approval, engine: engine, skip: true)
                }
                    .help("Leaves these items alone; the rule won't ask about them again")
                Button(FolderRulesDecision.title(approval)) {
                    FolderRulesDecision.choose(approval, engine: engine)
                }
                    .aomPrimaryButton()
                    .help("Runs the rule on these items now")
            }
            .contextMenu {
                Button("Always Allow for This Rule…") {
                    FolderRulesDecision.choose(approval, engine: engine, alwaysAllow: true)
                }
                Button("Show Rule") { model.selection = .rule(approval.ruleID) }
            }
        }
        ForEach(deniedFolders) { folder in
            AOMNotice(.warning, "macOS doesn't let All of MacOS read \(folder.name)",
                      detail: "Allow it in System Settings › Privacy & Security › Files and Folders, then choose Run All Rules.") {
                Button("Open Privacy Settings") { FolderRulesPrivacy.openFilesAndFolders() }
            }
        }
        // 7.23 (DeepSeek design reference §2.3, Hazel): files only in iCloud
        // or a file provider, said in a sentence, with the choice beside it.
        if !engine.cloudSkipped.isEmpty || !engine.cloudDownloading.isEmpty || !engine.cloudFailed.isEmpty {
            AOMNotice(engine.cloudFailed.isEmpty ? .info : .warning,
                      FolderRulesRunner.cloudSummary(skipped: engine.cloudSkipped.count, downloading: engine.cloudDownloading.count,
                                                     failed: engine.cloudFailed.count),
                      detail: engine.config.cloudFiles.explanation + " " +
                        Self.names(engine.cloudFailed + engine.cloudSkipped + engine.cloudDownloading)) {
                AOMPopUp("Cloud-only files", selection: Binding(get: { engine.config.cloudFiles }, set: { engine.setCloudPolicy($0) })) {
                    ForEach(FolderRuleCloudPolicy.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
                .help("What rules do with files whose content is only in iCloud or a file provider")
            }
        }
        // 7.35 (P1-04): automatic runs wait while the handled-files memory
        // isn't whole; the person retries or starts a new one.
        if let problem = engine.memoryProblem {
            AOMNotice(.warning, "Automatic runs are waiting", detail: problem) {
                Button("Try Again") { engine.retryMemory() }
                Button("Start a New List…") { startNewList() }
                    .help("Rules may act again on files they handled before")
            }
        }
        if let blocked = engine.savesBlocked {
            AOMNotice(.error, "Folder Rules can’t save", detail: blocked) {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([FolderRulesStore().configURL]) }
            }
        } else if let setAside = engine.setAside {
            AOMNotice(.warning, engine.loadLosses > 0 ? "Part of the rules file couldn't be read" : "The rules file couldn't be read",
                      detail: engine.loadLosses > 0
                        ? "\(engine.loadLosses) damaged \(engine.loadLosses == 1 ? "entry was" : "entries were") skipped, and rules missing a condition or action were turned off. The original was kept as \(setAside.lastPathComponent)."
                        : "It was kept as \(setAside.lastPathComponent) in \(FolderRulesSafety.display(setAside.deletingLastPathComponent())), and Folder Rules started fresh.") {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([setAside]) }
            }
        }
    }

    /// 9.3.1: asks, as its three dots say.
    private func startNewList() {
        let alert = NSAlert()
        alert.messageText = "Start a new list of handled files?"
        alert.informativeText = "Rules may act again on files they handled before. The old list is kept beside the new one if it is damaged."
        alert.addButton(withTitle: "Start New List")
        alert.addButton(withTitle: "Cancel")
        if AOMOverlayActivation.runModal(alert) == .alertFirstButtonReturn { engine.startNewMemory() }
    }

    static func names(_ names: [String]) -> String {
        names.prefix(3).joined(separator: ", ") + (names.count > 3 ? " and \(names.count - 3) more." : ".")
    }

    private var deniedFolders: [FolderRuleFolder] {
        engine.config.folders.filter { engine.folderStates[$0.id] == .denied }
    }

    private func approvalDetail(_ approval: FolderRuleApproval) -> String {
        let names = approval.requests.map(\.info.name)
        let listed = names.prefix(3).joined(separator: ", ") + (names.count > 3 ? " and \(names.count - 3) more" : "")
        let steps = approval.steps.isEmpty ? "" : " Steps: \(approval.steps)."
        return "“\(approval.ruleName)” in \(approval.folderName)" + (names.count > 1 ? ": \(listed)" : "") + "." + steps
    }
}

enum FolderRulesPrivacy {
    static func openFilesAndFolders() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders") {
            NSWorkspace.shared.open(url)
        }
    }
}

// MARK: - List column

/// Activity, then each folder with its rules indented under it (Hazel's
/// folders and rules in one list), and the + − ⋯ bar.
struct FolderRulesListColumn: View {
    @ObservedObject var model: FolderRulesPageModel
    @ObservedObject var engine: FolderRulesEngine
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        AOMListColumn(header: {
            HStack {
                Text("Folders").font(AOMFont.section).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Add Folder…", systemImage: "folder.badge.plus") { model.addFolder() }
                    .buttonStyle(AOMSoftButtonStyle())
                    .disabled(FolderRulesPageSamples.enabled)
            }
        }, rows: {
            List(selection: .after(model, \.selection)) {
                ForEach(model.config.folders) { folder in
                    let rules = model.rules(in: folder.id)
                    folderRow(folder, rules: rules)
                        .tag(FolderRulesPageModel.Selection.folder(folder.id))
                        .listRowSeparator(.hidden)
                        .aomRowPlate(model.selection == .folder(folder.id))
                    ForEach(Array(rules.enumerated()), id: \.element.id) { index, rule in
                        ruleRow(rule, position: index + 1)
                            .tag(FolderRulesPageModel.Selection.rule(rule.id))
                            .listRowSeparator(.hidden)
                            .aomRowPlate(model.selection == .rule(rule.id))
                    }
                }
                Section("History") {
                    AOMListRow("Activity", detail: activityDetail) {
                        Image(systemName: "clock.arrow.circlepath")
                    }
                    .tag(FolderRulesPageModel.Selection.activity)
                    .listRowSeparator(.hidden)
                    .aomRowPlate(model.selection == .activity)
                }
            }
            .listStyle(.inset(alternatesRowBackgrounds: false))
            .scrollContentBackground(.hidden)
            .aomSoftSelection()
            .accessibilityLabel("Folders and rules in priority order")
            .onKeyPress(keys: [.upArrow, .downArrow]) { key in
                guard key.modifiers == .option, let rule = model.selectedRule,
                      !FolderRulesPageSamples.enabled else { return .ignored }
                model.move(rule, by: key.key == .upArrow ? -1 : 1)
                return .handled
            }
            .dropDestination(for: URL.self) { urls, _ in
                guard !FolderRulesPageSamples.enabled else { return false }
                let folders = urls.filter { url in
                    var isDirectory: ObjCBool = false
                    return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
                }
                for folder in folders { model.addFolder(folder) }
                return !folders.isEmpty
            }
        }, footer: {
            AOMAddRemoveBar(addLabel: "New Rule", add: { model.newRule() }, removeLabel: removeLabel,
                            remove: canRemove ? { model.removeSelection(undoManager: undoManager) } : nil) {
                Button("Add Folder…") { model.addFolder() }
                Menu("Add Template") {
                    ForEach(FolderRuleTemplates.all) { template in
                        Button(template.title) { model.add(template) }
                    }
                }
                Divider()
                Button("Duplicate Rule") { model.duplicateSelectedRule() }.disabled(!isRuleSelected)
                Button("Move Rule Up") { model.moveSelectedRule(by: -1) }.disabled(!canMove(-1))
                Button("Move Rule Down") { model.moveSelectedRule(by: 1) }.disabled(!canMove(1))
            }
            .disabled(FolderRulesPageSamples.enabled)
        })
    }

    private var isRuleSelected: Bool {
        if case .rule = model.selection { return true }
        return false
    }

    private func canMove(_ offset: Int) -> Bool {
        model.selectedRule.map { model.canMove($0, by: offset) } ?? false
    }

    private var canRemove: Bool {
        switch model.selection {
        case .rule, .folder: return true
        default: return false
        }
    }

    private var removeLabel: String {
        if case .folder = model.selection { return "Stop Watching Folder" }
        return "Delete Rule"
    }

    private var activityDetail: String {
        let today = engine.filesToday
        return today == 0 ? "Nothing today" : "\(today) \(today == 1 ? "file" : "files") today"
    }

    private func folderRow(_ folder: FolderRuleFolder, rules: [FolderRule]) -> some View {
        let problem = engine.folderStates[folder.id]?.problem
        return HStack(spacing: AOMSpace.x2) {
            AOMToolGlyph("folder", active: problem == nil)
            VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                Text(folder.name).font(AOMFont.headline).lineLimit(1).truncationMode(.middle)
                if let problem {
                    Label(problem, systemImage: "exclamationmark.triangle")
                        .font(AOMFont.callout)
                        .fixedSize(horizontal: false, vertical: true)
                } else if rules.isEmpty {
                    Text("No rules").font(AOMFont.callout).foregroundStyle(.aomGuide)
                }
            }
            Spacer(minLength: 0)
            Button { model.newRule(in: folder.id) } label: {
                Image(systemName: "plus").frame(width: AOMIcon.hitArea, height: AOMIcon.hitArea)
            }
            .buttonStyle(.borderless)
            .help("New rule in " + folder.name)
            .accessibilityLabel("New rule in " + folder.name)
            .disabled(FolderRulesPageSamples.enabled)
        }
        .padding(.vertical, AOMSpace.x1)
        .contentShape(Rectangle())
        .help(FolderRulesSafety.display(folder.url))
        .contextMenu {
            Button("New Rule") { model.newRule(in: folder.id) }.disabled(FolderRulesPageSamples.enabled)
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([folder.url]) }
            Button("Copy Path") {
                AOMPlainText.write(folder.path)
            }
            Divider()
            Button("Stop Watching Folder", role: .destructive) { model.removeFolder(folder.id, undoManager: undoManager) }
                .disabled(FolderRulesPageSamples.enabled)
        }
    }

    private func ruleRow(_ rule: FolderRule, position: Int) -> some View {
        let name = rule.name.isEmpty ? "Untitled rule" : rule.name
        return AOMListRow(name, detail: FolderRulesText.summary(rule), detailLines: 2) {
            if rule.problems.isEmpty {
                Text(position.formatted()).font(AOMFont.metric.monospacedDigit())
                    .accessibilityLabel("Priority \(position)")
            } else {
                Image(systemName: "exclamationmark.triangle")
                    .help(rule.problems.joined(separator: " "))
                    .accessibilityLabel("Incomplete")
            }
        } trailing: {
            Toggle(name, isOn: Binding(get: { rule.isEnabled }, set: { enabled in
                if enabled {
                    model.selection = .rule(rule.id)
                    model.setEnabled(true)
                } else {
                    engine.setRule(rule.id, enabled: false)
                }
            }))
            .labelsHidden()
            .toggleStyle(.switch)
            .disabled(FolderRulesPageSamples.enabled)
            .accessibilityLabel("Rule: " + name)
            .help(rule.isEnabled ? "Turn off " + name : "Review matching items before turning on " + name)
        }
        .padding(.leading, AOMSpace.x2)
        .accessibilityValue(rule.isEnabled ? "On" : "Off")
        .help("First match wins. Move this rule with ⌥↑ or ⌥↓.")
        .contextMenu {
            if !FolderRulesPageSamples.enabled {
                if rule.isEnabled {
                    Button("Turn Off") { engine.setRule(rule.id, enabled: false) }
                } else {
                    Button("Turn On…") {
                        model.selection = .rule(rule.id)
                        model.setEnabled(true)
                    }
                }
                Button("Duplicate") {
                    if let copy = engine.duplicate(rule.id) { model.selection = .rule(copy.id) }
                }
                Button("Move Up") { model.move(rule, by: -1) }.disabled(!model.canMove(rule, by: -1))
                Button("Move Down") { model.move(rule, by: 1) }.disabled(!model.canMove(rule, by: 1))
                Divider()
                Button("Delete Rule", role: .destructive) { model.deleteRule(rule.id, undoManager: undoManager) }
            }
        }
    }
}

// MARK: - Detail

struct FolderRulesDetail: View {
    @ObservedObject var model: FolderRulesPageModel
    @ObservedObject var engine: FolderRulesEngine
    let inspectorOpen: Bool
    let toggleInspector: () -> Void

    var body: some View {
        switch model.selection {
        case .activity:
            FolderRulesActivityView(model: model, log: model.log, engine: engine)
        case .folder(let id):
            if let folder = model.config.folder(id) {
                FolderRulesFolderView(model: model, engine: engine, folder: folder)
            } else {
                empty
            }
        case .rule:
            if let rule = model.draft {
                FolderRulesRuleEditor(model: model, engine: engine, inspectorOpen: inspectorOpen, toggleInspector: toggleInspector)
                    .id(rule.id)
            } else { empty }
        case nil:
            empty
        }
    }

    @ViewBuilder private var empty: some View {
        if engine.config.folders.isEmpty {
            AOMEmptyState("No folders", systemImage: "folder.badge.plus",
                          message: "Add a folder for Folder Rules to watch, such as Downloads.") {
                Button("Add Folder…") { model.addFolder() }.aomPrimaryButton()
            }
        } else {
            AOMEmptyState("No rule selected", systemImage: "folder.badge.gearshape",
                          message: "Choose a folder or a rule on the left, or start with a template.") {
                Button("New Rule") { model.newRule() }.aomPrimaryButton()
            }
        }
    }
}

/// Summarize the dry run and populate its action bar in one pass. Never
/// allocate several full result arrays just to display the counts.
struct FolderPreviewTally {
    let ready: Int
    /// Display only: equivalent to preview.willRun.filter(picked).count
    /// without materializing either array as a side effect of a redraw.
    let pickedReady: Int
    let summary: String

    init(_ preview: FolderRulePreview, picked: Set<String> = []) {
        var runnable = 0, checked = 0, waiting = 0, handled = 0, earlier = 0, review = 0, cloud = 0
        for item in preview.items {
            switch item.state {
            case .willRun:
                runnable += 1
                if !picked.isEmpty && picked.contains(item.id) { checked += 1 }
            case .waiting: waiting += 1
            case .handled: handled += 1
            case .earlierRule: earlier += 1
            case .needsReview: review += 1
            case .cloudOnly: cloud += 1
            case .noMatch: break
            }
        }
        ready = runnable
        pickedReady = checked
        var parts: [String] = []
        if ready > 0 {
            parts.append("Would act on \(ready) of \(preview.scanned) \(preview.scanned == 1 ? "item" : "items")")
        } else if preview.items.isEmpty {
            parts.append("No item matches now")
        } else {
            parts.append("Nothing to do now")
        }
        if review > 0 { parts.append("\(review) for review") }
        if cloud > 0 { parts.append("\(cloud) cloud-only") }
        if waiting > 0 { parts.append("\(waiting) still changing") }
        if handled > 0 { parts.append("\(handled) already handled") }
        if earlier > 0 { parts.append("\(earlier) taken by an earlier rule") }
        if preview.inProgress > 0 {
            parts.append("\(preview.inProgress) unfinished \(preview.inProgress == 1 ? "download" : "downloads") left alone")
        }
        summary = parts.joined(separator: ", ")
    }
}

/// Short sentences for rules, conditions and actions.
enum FolderRulesText {
    static func previewSummary(_ preview: FolderRulePreview) -> String {
        FolderPreviewTally(preview).summary
    }

    /// What the rule doesn't touch, as one line.
    static func staying(_ preview: FolderRulePreview) -> String? {
        let others = preview.scanned - preview.items.count
        return others > 0 ? "\(others) other \(others == 1 ? "file stays" : "files stay")" : nil
    }

    /// "3 files" or "2 files · 1 failed" for a group of activity lines.
    static func dayCount(_ entries: [FolderRuleActivity]) -> String? {
        guard !entries.isEmpty else { return nil }
        let done = entries.filter { $0.result == .succeeded }.count
        let failed = entries.filter { $0.result == .failed }.count
        var text = "\(done) \(done == 1 ? "file" : "files")"
        if failed > 0 { text = done == 0 ? "\(failed) failed" : text + " · \(failed) failed" }
        return text
    }

    static func summary(_ rule: FolderRule) -> String {
        let condition = rule.conditions.first.map(sentence) ?? "No conditions"
        let more = rule.conditions.count > 1 ? " +\(rule.conditions.count - 1)" : ""
        // 9.5.2: what comes of it and where it goes lead; at the end they were cut.
        let action = rule.actions.first.map(\.stepTitle) ?? "No actions"
        let steps = rule.actions.count > 1 ? " +\(rule.actions.count - 1)" : ""
        return "\(action)\(steps) · \(condition)\(more)"
    }

    static func sentence(_ condition: FolderRuleCondition) -> String {
        let subject = condition.attribute.title
        let verb = condition.comparison.title
        switch condition.attribute {
        case .kind:
            return "\(subject) \(verb) \(condition.kind.title)"
        case .dateAdded, .dateCreated, .dateModified, .dateLastOpened:
            let amount = condition.amount.formatted()
            let unit = condition.timeUnit.title(condition.amount)
            return condition.comparison == .olderThan ? "\(subject) \(verb) \(amount) \(unit) ago" : "\(subject) \(verb) \(amount) \(unit)"
        case .size:
            return "\(subject) \(verb) \(condition.amount.formatted()) \(condition.sizeUnit.rawValue)"
        case .name where condition.comparison == .matchesRegex:
            return "\(subject) \(verb) \(condition.pattern)"
        default:
            let values = condition.cleanValues
            let list = values.isEmpty ? "…" : values.map { "“\($0)”" }.joined(separator: values.count > 2 ? ", " : " or ")
            return "\(subject) \(verb) \(list)"
        }
    }
}
