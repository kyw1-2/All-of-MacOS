#if DEBUG || AOM_INTERNAL_PREVIEWS
import AOMCore
import AppKit
import SwiftUI

/// 9.4: the four new windows with something in them, for pictures
/// (`--aom-preview-tables`, `-servers`, `-repositories`, `-save-open`), and
/// the ten everyday utilities (`-utilities`, `-snap-assist`, `-app-keys` …).
@MainActor
enum UIPreviewSamples {
    static func openIfRequested() {
        let arguments = ProcessInfo.processInfo.arguments
        guard PresetManager.isUIPreview else { return }
        let prefix = "--aom-preview-review-"
        if let key = arguments.first(where: { $0.hasPrefix(prefix) }) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { showReview(String(key.dropFirst(prefix.count))) }
        }
        if arguments.contains("--aom-preview-tables") {
            AOMFileToolsLauncher.show(CopyTableModel(image: nil, tables: [table], isEstimate: arguments.contains("--aom-preview-table-estimate")))
        }
        if arguments.contains("--aom-preview-servers") {
            LocalServersModel.shared.take(servers)
            AOMFileToolsLauncher.localServers()
        }
        if arguments.contains("--aom-preview-repositories") {
            RepositoriesModel.shared.take(repositories)
            AOMFileToolsLauncher.repositories()
        }
        if arguments.contains("--aom-preview-save-open") { AOMFileToolsLauncher.saveWhatsOpen() }
        if arguments.contains("--aom-preview-phone-scan") { AOMFileToolsLauncher.scanWithPhone(pages: scans) }
        if RecordingPreviewSample.isOn { RecordingPreviewSample.open() }
        if arguments.contains("--aom-preview-utilities") {
            AOMToolWindows.shared.show("utilities", title: "AOM Utilities", size: NSSize(width: 720, height: 860),
                                       minSize: NSSize(width: 600, height: 500), autosave: "AOMUtilitiesPreview") { AOMUtilitiesGallery() }
        }
        if arguments.contains("--aom-preview-color-studio") { AOMColorShelf.open() }
        if arguments.contains("--aom-preview-qr") { AOMMakers.openQR("https://example.com/lecture/3") }
        if arguments.contains("--aom-preview-fit-size") { AOMFileToolsLauncher.fitToSize() }
        if arguments.contains("--aom-preview-snap-assist") { SnapAssist.shared.showPreviewSample(in: CGRect(x: 660, y: 60, width: 560, height: 700)) }
        if arguments.contains("--aom-preview-app-keys") { AppKeysService.shared.showPreviewSample() }
        // 9.5
        if arguments.contains("--aom-preview-app-updates") {
            AOMToolWindows.shared.show("appUpdatesSample", title: "App Updates", size: NSSize(width: 620, height: 560),
                                       minSize: NSSize(width: 520, height: 340), autosave: "AOMAppUpdatesPreview") { AppUpdatesView(model: updates) }
        }
        if arguments.contains("--aom-preview-copy-rules") {
            let store = CopyRuleStore(defaults: UserDefaults(suiteName: "aom.preview.copy-rules") ?? .standard)
            store.showForPreview(CopyRulesSheet.templates.prefix(2).map { $0.made() })
            AOMToolWindows.shared.show("copyRulesSample", title: "Copy Rules", size: NSSize(width: 640, height: 680),
                                       minSize: NSSize(width: 560, height: 480), autosave: "AOMCopyRulesPreview") { CopyRulesSheet(store: store) }
        }
        // 9.5.1
        if arguments.contains("--aom-preview-agent-rings") {
            // A Mac that builds AOM has none of the four apps: others stand in.
            for (agent, app) in zip(CodingAgent.allCases, ["Calendar", "Notes", "Music", "Chess"]) where AOMAgentMark.icon(agent) == nil {
                AOMAgentMark.icons[agent] = NSWorkspace.shared.icon(forFile: "/System/Applications/\(app).app")
            }
            AOMToolWindows.shared.show("agentRings", title: "Agent Limits", size: NSSize(width: 720, height: 980),
                                       minSize: NSSize(width: 600, height: 500), autosave: "AOMAgentRingsPreview") { AOMAgentRingsGallery() }
        }
        // 9.5.8: the folders beside an Open dialog: a few, and more than fit.
        if arguments.contains("--aom-preview-dialog-folders") {
            AOMToolWindows.shared.show("dialogFolders", title: "Go to Folder", size: NSSize(width: 1010, height: 740),
                                       minSize: NSSize(width: 560, height: 500), autosave: "AOMDialogFoldersPreview") { AOMDialogFoldersGallery() }
        }
        if arguments.contains("--aom-preview-new-rows") {
            AppRest.shared.showForPreview(["Notion", "Slack"])
            AOMToolWindows.shared.show("newRows", title: "New in 9.5", size: NSSize(width: 720, height: 980),
                                       minSize: NSSize(width: 600, height: 500), autosave: "AOMNewRowsPreview") { AOM95Gallery() }
        }
    }

    // Exercise production views in real sheets. No setup coordinator or live action.
    private static func showReview(_ key: String) {
        guard PresetManager.isUIPreview, let host = NSApp.windows.first(where: { $0.isVisible && $0.frame.width >= 600 }) else { return }
        func sheet<Content: View>(_ content: Content, _ width: CGFloat, _ height: CGFloat) {
            let panel = NSWindow(contentViewController: NSHostingController(rootView: content))
            panel.title = "Review " + key
            panel.setContentSize(NSSize(width: width, height: height))
            host.beginSheet(panel)
        }
        switch key {
        case "agent-accounts":
            AOMToolWindows.shared.show("agentAccounts", title: "Agent Usage", size: NSSize(width: 1_280, height: 760),
                                       minSize: NSSize(width: 800, height: 500), autosave: "AOMAgentAccountsPreview") { AOMAgentAccountsGallery() }
        case "agy":
            AgentSetUp.downloadAlert(update: false).beginSheetModal(for: host) { _ in }
        case "rewrite":
            sheet(AOMRewriteReview(title: "Remove Tracking Parameters",
                                   original: "https://example.org/guide?lang=ko&utm_source=notes&utm_campaign=winter",
                                   result: "https://example.org/guide?lang=ko", cancel: {}, confirm: {}), 620, 360)
        case "folder":
            sheet(AOMFolderReview(name: "File invoices", offPage: 1, summary: "3 files will move to Invoices.",
                                  rows: [("December.pdf", "Move to Invoices"), ("Receipt.pdf", "Rename to Receipt 2.pdf → Move to Invoices"),
                                         ("서울 출장 정산서.pdf", "Move to Invoices")],
                                  blocked: false, cancel: {}, confirm: {}), 540, 410)
        case "run-all", "run-all-done":
            // 9.16: the list Run All opens, and what it says when it is done.
            let config = FolderRulesPageSamples.config
            let rows = config.rules.map { FolderRulesRunAllRow($0, folder: config.folder($0.folderID), preview: FolderRulesPageSamples.preview($0)) }
            let plan = FolderRulesRunAllPlan(rows: rows, read: Date(), exists: { $0.lastPathComponent.hasPrefix("November") })
            let report = FolderRulesRunReport(finished: Date(), folders: 2, done: 2,
                                              failed: [.init(file: "서울 출장 정산서 최종 수정본 2026-12-31.pdf", rule: "File invoices", folder: "Inbox",
                                                             reason: "The disk is full.")],
                                              skipped: [.init(file: "Resources.zip", rule: "Collect archives", folder: "Downloads", reason: "It is there already.")],
                                              waiting: 1)
            sheet(FolderRulesRunAllSheet(model: FolderRulesRunAllModel(showing: plan, phase: key == "run-all" ? .ready : .finished(report), engine: .shared),
                                         showActivity: {}, close: {}), 560, 440)
        case "new-automation", "new-automation-action", "new-automation-review":
            // 9.16: the three pages of New Automation.
            guard let state = AppState.current else { return }
            var draft = Trigger(name: "", input: .keyboardShortcut(KeyboardShortcut(keyCode: 3, modifiers: [.command, .option])))
            draft.actions = [TriggerAction(actionType: .maximizeWindow)]
            let stage: NewAutomationStage = key.hasSuffix("action") ? .action : key.hasSuffix("review") ? .review : .input
            sheet(AddTriggerSheet(keyboardMonitor: state.keyboardMonitor, category: .keyboard, stage: stage, reviewing: stage == .input ? nil : draft)
                .environmentObject(state).aomButtonDefaults(), 720, 560)
        case "steps":
            let steps = [ActionType.openURL, .moveWindowLeft, .showHUD].map { TriggerAction(actionType: $0) }
            sheet(AOMStepReview(request: .init(automation: .init(preset: UUID(), trigger: UUID()), step: steps[2].id, actions: steps,
                                               again: Set(steps.prefix(2).map(\.id)), keptCount: 1), cancel: {}, confirm: {}), 440, 380)
        case "layout":
            let frame = CGRect(x: 0, y: 0, width: 0.5, height: 1)
            let windows = [SavedWindowPlacement(bundleID: "com.apple.finder", title: "Downloads", identifier: "a", displayID: "built-in", normalizedFrame: frame),
                           SavedWindowPlacement(bundleID: "com.apple.Notes", title: "회의 메모", identifier: "b", displayID: "external", normalizedFrame: frame)]
            var plan = SavedWindowRestorePlan.make(windows, candidates: windows, displayIDs: ["built-in"], visibleFrames: [host.frame])
            plan.displaysChanged = true
            sheet(AOMLayoutReview(layout: SavedWindowLayout(name: "Writing", windows: windows), plan: plan, cancel: {}, confirm: {}), 480, 420)
        default: break
        }
    }

    private static var updates: AppUpdatesModel {
        func one(_ name: String, _ version: String, _ latest: String?, _ source: AppUpdates.Source?) -> AppUpdatesModel.Row {
            .init(app: .init(url: URL(fileURLWithPath: "/Applications/\(name).app"), bundleID: "com.example.\(name.lowercased())", name: name,
                             version: version, build: version, source: source),
                  latest: latest.map { .init(version: $0) })
        }
        let feed = AppUpdates.Source.sparkle(URL(fileURLWithPath: "/"))
        return AppUpdatesModel(rows: [one("Raycast", "1.99.2", "1.100.0", feed), one("KakaoTalk", "26.10.0", "26.11.1", .store),
                                      one("IINA", "1.4.1", "1.4.1", feed), one("Keynote", "15.1", "15.1", .store),
                                      one("Hancom Office", "12.30", nil, nil)], checkedAt: Date())
    }

    /// Three blank sheets with a few grey lines.
    private static var scans: [CGImage] {
        (1...3).compactMap { page in
            guard let context = AOMBitmap.context(width: 620, height: 877) else { return nil }
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 620, height: 877))
            context.setFillColor(CGColor(gray: 0.7, alpha: 1))
            for line in 0..<(8 + page * 3) { context.fill(CGRect(x: 60, y: 780 - line * 40, width: 500 - (line * 37 + page * 50) % 180, height: 12)) }
            return context.makeImage()
        }
    }

    static let table = RecognizedTable([["교시", "월", "화", "수", "목", "금"],
                                        ["1교시", "", "자료구조", "", "자료구조", ""],
                                        ["2교시", "운영체제", "", "확률통계", "", "영어회화"],
                                        ["3교시", "운영체제", "", "", "세미나\n(격주)", ""],
                                        ["4교시", "", "데이터베이스", "", "", "캡스톤디자인"],
                                        ["합계", "2", "2", "1", "2", "2"]])

    static var servers: [LocalServer] {
        let now = Date().timeIntervalSince1970
        func one(_ pid: pid_t, _ name: String, _ ports: [ListeningPort], _ folder: String?, _ age: TimeInterval, system: Bool = false) -> LocalServer {
            LocalServer(pid: pid, started: UInt64((now - age) * 1_000_000), name: name, ports: ports, folder: folder, isSystem: system, isProtected: system)
        }
        let home = NSHomeDirectory()
        return [one(301, "vite (node)", [.init(port: 5173, isOpenToNetwork: false)], home + "/dev/my-app", 11_100),
                one(302, "next (node)", [.init(port: 3000, isOpenToNetwork: true), .init(port: 3001, isOpenToNetwork: false)], home + "/dev/portfolio-site", 190_000),
                one(303, "uvicorn (python3.12)", [.init(port: 8000, isOpenToNetwork: false)], home + "/dev/course-api", 65),
                one(304, "postgres", [.init(port: 5432, isOpenToNetwork: false)], nil, 700_000),
                one(401, "ControlCenter", [.init(port: 5000, isOpenToNetwork: true), .init(port: 7000, isOpenToNetwork: true)], nil, 900_000, system: true),
                one(402, "rapportd", [.init(port: 49_152, isOpenToNetwork: true)], nil, 900_000, system: true)]
    }

    static var repositories: [RepositoriesModel.Row] {
        let home = NSHomeDirectory()
        func one(_ path: String, _ text: String, remote: Bool = true) -> RepositoriesModel.Row {
            var status = RepositoryStatus(porcelain: text)
            status.hasRemote = remote
            return .init(path: home + path, status: status)
        }
        return [one("/dev/my-app", "# branch.oid 1\n# branch.head feat/login\n# branch.upstream origin/feat/login\n# branch.ab +2 -0\n1 .M x\n1 .M y\n? z"),
                one("/dev/course-api", "# branch.oid 1\n# branch.head main\n# branch.upstream origin/main\n# branch.ab +3 -1\n# stash 1"),
                one("/dev/worktrees/my-app-search", "# branch.oid 1\n# branch.head agent/search"),
                one("/dev/portfolio-site", "# branch.oid 1\n# branch.head main\n# branch.upstream origin/main\n# branch.ab +0 -0\nu UU x"),
                one("/dev/notes", "# branch.oid 1\n# branch.head main\n# branch.upstream origin/main\n# branch.ab +0 -4"),
                one("/dev/dotfiles", "# branch.oid 1\n# branch.head main\n# branch.upstream origin/main\n# branch.ab +0 -0"),
                .init(path: home + "/dev/old-thesis", problem: "git took longer than 10 seconds")]
    }
}

/// 9.5: the new rows of Settings as they are when they are on.
private struct AOM95Gallery: View {
    private static let shown: Set<String> = ["windowReturn", "workspaces", "workspaceKeys", "fileNames", "downloadNotice", "appRest", "appRestApps", "appRestWay", "appRestDelay"]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: AOMSpace.sectionGap) {
                AOMSection("Helpers") {
                    ForEach(SettingsCatalog.extraItems().filter { Self.shown.contains($0.id) }) { $0.content }
                }
                AOMSection("Mouse") { ButtonDragRow() }
                DiskHealthCard()
            }
            .padding(AOMSpace.x5)
        }
        .background(AOMColor.canvas)
    }
}

/// 9.16: the panel's line with its list open: read, waiting for the browser,
/// not finished, and one agent alone.
private struct AOMAgentAccountsGallery: View {
    private static let work = AgentAccount(id: "0000000a", agent: .codex, name: "Work", email: "work@example.com")
    private static let second = AgentAccount(id: "0000000b", agent: .claude, name: "Claude 2")
    private static let third = AgentAccount(id: "0000000c", agent: .codex, name: "Research Group for the Long Semester", email: "lab@example.com")
    private static let waiting = AgentAccount(id: "0000000d", agent: .codex, name: "Codex 1", email: "me@example.com")
    private static let states: [String: AgentAccounts.State] = [second.id: .init(step: .browser(URL(string: "https://claude.ai/")), isNew: true),
                                                               third.id: .init(problem: "The sign-in didn’t finish. Press Sign In to open the page again.", isNew: true)]

    private static func cells(_ agents: Int, _ accounts: [AgentAccount]) -> [AOMAgentUsage.Cell] {
        let now = Date()
        func limit(_ minutes: Int, _ used: Double, _ left: Double) -> AgentLimit {
            AgentLimit(agent: .codex, minutes: minutes, used: used, resets: now.addingTimeInterval(left * 60), seen: now).of(work)
        }
        return Array(AOMAgentUsage.cells(AOMAgentUsage.sample(now), troubles: [:], present: [], now: now).prefix(agents))
            + AOMAgentUsage.cells(of: accounts, [limit(300, 64, 80), limit(10_080, 31, 5_000)], states: states, now: now)
    }

    private struct Panel: View {
        let cells: [AOMAgentUsage.Cell]
        @State var selected: String?

        var body: some View {
            AOMAgentUsageList(cells: cells, selected: $selected, refresh: {}, close: {}, open: {})
                .padding(AOMSpace.x3).aomPanelTile().frame(width: AOMSize.menuPanelWidth - AOMSpace.x3 * 2)
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: AOMSpace.x5) {
            VStack(spacing: AOMSpace.x4) {
                AOMAgentUsageLine(cells: Self.cells(4, [Self.work, Self.second]), open: {}, refresh: {})
                AOMAgentUsageLine(cells: Self.cells(2, [Self.work]), open: {}, refresh: {})
                AOMAgentUsageLine(cells: Self.cells(1, [Self.work]), open: {}, refresh: {})
                Panel(cells: Self.cells(2, []), selected: nil)
                // One waits for Codex, one could be used.
                Panel(cells: Self.cells(2, [Self.work, Self.waiting]), selected: nil)
            }
            .frame(width: AOMSize.menuPanelWidth - AOMSpace.x3 * 2)
            Panel(cells: Self.cells(4, [Self.work, Self.second, Self.third]), selected: "codex.#0000000a")
            VStack(alignment: .leading, spacing: AOMSpace.x4) {
                AOMAgentTable(cells: Self.cells(4, [Self.work, Self.second, Self.third]), note: nil, open: {}).padding(AOMSpace.x3).aomCardBackground()
                AOMSection("Agent Limits") {
                    ForEach(SettingsCatalog.extraItems().filter { $0.id == "agentLimitsNow" }) { $0.content }
                }
            }
            .frame(width: 520)
        }
        .padding(AOMSpace.x5)
        .background(AOMColor.canvas)
        .onAppear {
            AgentAccounts.shared.showSample([Self.work, Self.second, Self.third], Self.states)
            CodexSwitch.shared.showSample(Self.waiting.id, .waiting(.chats(1)))
        }
    }
}

/// The menu bar's rings on a light and a dark menu bar, large as well, with
/// the card and the rows they belong to.
private struct AOMAgentRingsGallery: View {
    private struct Title: NSViewRepresentable {
        let rings: [AgentRing]
        let appearance: NSAppearance.Name

        func makeNSView(context: Context) -> NSButton {
            let button = NSButton(title: "", target: nil, action: nil)
            button.isBordered = false
            button.appearance = NSAppearance(named: appearance)
            button.font = .monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
            button.image = AOMMenuBarIcon.image(.active, expiring: 0)
            button.imagePosition = .imageLeading
            button.attributedTitle = AOMAgentRings.title(" REC 04m | \(AOMAgentRings.mark) | 3°", rings: rings, font: button.font ?? .menuBarFont(ofSize: 0))
            return button
        }
        func updateNSView(_ button: NSButton, context: Context) {}
    }

    private static let samples: [[AgentRing]] = [
        [.init(agent: .claude, percent: 29), .init(agent: .codex, percent: 0), .init(agent: .antigravity, percent: 62)],
        [.init(agent: .claude, percent: 92), .init(agent: .codex, percent: 100), .init(agent: .antigravity, percent: 3)],
        [.init(agent: .claude, percent: nil), .init(agent: .codex, percent: 75), .init(agent: .antigravity, percent: nil)],
    ]

    /// One at its limit, one hardly used, one that still has to be set up.
    private static var uneven: [AOMAgentUsage.Cell] {
        let now = Date()
        func limit(_ agent: CodingAgent, _ minutes: Int, _ used: Double) -> AgentLimit {
            AgentLimit(agent: agent, minutes: minutes, used: used, resets: now.addingTimeInterval(3_000), seen: now)
        }
        return AOMAgentUsage.cells([limit(.claude, 300, 100), limit(.claude, 10_080, 64), limit(.codex, 300, 3), limit(.codex, 10_080, 0)],
                                   troubles: [.antigravity: .missing], present: [.antigravity], now: now)
    }

    /// Two that have to be signed in, and one whose browser page is open.
    private static var unread: [AOMAgentUsage.Cell] {
        AOMAgentUsage.cells([AgentLimit(agent: .claude, minutes: 10_080, used: 0, resets: nil, seen: Date().addingTimeInterval(-50_000))],
                            troubles: [.claude: .signedOut, .codex: .silent, .antigravity: .signedOut], present: Set(CodingAgent.allCases),
                            steps: [.antigravity: .browser(nil)], now: Date())
    }

    /// 9.5.9: old, in a new period, and never read. None of them is 0 %.
    private static var old: [AOMAgentUsage.Cell] {
        let now = Date()
        return AOMAgentUsage.cells([AgentLimit(agent: .claude, minutes: 10_080, used: 61, resets: now.addingTimeInterval(90_000), seen: now.addingTimeInterval(-50_000)),
                                    AgentLimit(agent: .codex, minutes: 300, used: 88, resets: now.addingTimeInterval(-900), seen: now.addingTimeInterval(-9_000))],
                                   troubles: [:], present: Set(CodingAgent.allCases), now: now)
    }

    private func bar(_ scheme: ColorScheme) -> some View {
        HStack(spacing: AOMSpace.x5) {
            ForEach(Self.samples.indices, id: \.self) {
                Title(rings: Self.samples[$0], appearance: scheme == .dark ? .darkAqua : .aqua).fixedSize()
            }
        }
        .frame(maxWidth: .infinity, minHeight: 30)
        .background(scheme == .dark ? Color.black : Color.white)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: AOMSpace.sectionGap) {
                VStack(spacing: 0) { bar(.light); bar(.dark) }
                HStack(spacing: AOMSpace.x5) {
                    ForEach(Self.samples.indices, id: \.self) {
                        Image(nsImage: AOMAgentRings.image(Self.samples[$0])).resizable().scaledToFit().frame(height: 56)
                    }
                }
                HStack(alignment: .top, spacing: AOMSpace.x4) {
                    AOMAgentUsageCard(close: {}, resized: {})
                    VStack(spacing: AOMSpace.x4) {
                        AOMAgentUsageLine(cells: Self.uneven, open: {}, refresh: {})
                        AOMAgentUsageLine(cells: Self.unread, open: {}, refresh: {})
                        AOMAgentUsageLine(cells: Self.old, open: {}, refresh: {})
                    }
                }
                // What a press on a ring opens: with readings, and with something to set up.
                HStack(alignment: .top, spacing: AOMSpace.x4) {
                    ForEach([true, false], id: \.self) { reads in
                        AOMUsageDetails(cell: reads ? AOMAgentUsage.cells(AOMAgentUsage.sample(Date()), troubles: [:], present: [], now: Date())[2] : Self.uneven[2], close: {}, open: {})
                            .padding(AOMSpace.x4).frame(maxWidth: .infinity).aomCardBackground()
                    }
                }
                HStack(alignment: .top, spacing: AOMSpace.x4) {
                    ForEach(Self.old.prefix(2)) { cell in
                        AOMUsageDetails(cell: cell, close: {}, open: {})
                            .padding(AOMSpace.x4).frame(maxWidth: .infinity).aomCardBackground()
                    }
                }
                AOMSection("Agent Limits") {
                    ForEach(SettingsCatalog.extraItems().filter { $0.id.hasPrefix("agentLimits") }) { $0.content }
                }
            }
            .padding(AOMSpace.x5)
        }
        .background(AOMColor.canvas)
    }
}

private struct AOMScreenFindMarks: NSViewRepresentable {
    func makeNSView(context: Context) -> ScreenFindMarksView {
        let view = ScreenFindMarksView(frame: CGRect(x: 0, y: 0, width: ScreenFindPanel.width, height: 150))
        view.show([CGRect(x: 20, y: 20, width: 90, height: 18), CGRect(x: 180, y: 60, width: 90, height: 18), CGRect(x: 60, y: 100, width: 90, height: 18)], current: 1)
        return view
    }

    func updateNSView(_ view: ScreenFindMarksView, context: Context) {}
}

private struct AOMDialogFoldersGallery: View {
    private static func model(_ windows: Int, status: FilesDialogPanelModel.Status? = nil) -> FilesDialogPanelModel {
        func entries(_ names: [String], _ source: FilesFolderEntry.Source) -> [FilesFolderEntry] {
            names.map { FilesFolderEntry(path: "/Sample Files/\($0)", source: source, name: $0) }
        }
        let model = FilesDialogPanelModel()
        model.appName = "TextEdit"
        model.finderState = .ready
        model.finder = entries((1...windows).map { "Project \($0)" }, .finder)
        model.favorites = entries(["Desktop", "Documents", "Downloads", "강의 자료"], .favorite)
        model.recents = entries(["Invoices", "References", "Photos"], .recent)
        let files: [(String, String, String?, TimeInterval)] = [
            ("project-report.pdf", "PDF", "Downloads", 120), ("Screenshot 2026-12-27 at 6.40.12 PM.png", "Screenshot", nil, 900),
            ("project-report.pdf", "PDF", "Invoices", 86_000),
        ]
        model.files = files.map { name, kind, place, age in
            FilesAttachable(url: URL(fileURLWithPath: "/Sample Files/\(place ?? "Desktop")/\(name)"), added: Date().addingTimeInterval(-age), kind: kind, place: place)
        }
        model.status = status
        model.undo = nil
        return model
    }

    private static let states: [(String, ScreenFindModel.Phase, Int)] = [
        ("", .reading, 0), ("budget", .ready, 7), ("예산", .ready, 0), ("budget", .changed, 0), ("budget", .failed("No window"), 0),
    ]
    private static let finds: [ScreenFindModel] = states.map { query, phase, count in
        let model = ScreenFindModel()
        model.query = query
        model.phase = phase
        model.count = count
        model.index = min(1, max(0, count - 1))
        return model
    }

    @StateObject private var few = Self.model(1, status: .told("Went to Downloads. Check that “project-report.pdf” is selected."))
    @StateObject private var many = Self.model(9)

    var body: some View {
        HStack(alignment: .top, spacing: AOMSpace.x5) {
            FilesDialogPanelView(model: few).frame(height: FilesDialogPanelController.contentHeight(for: few))
            FilesDialogPanelView(model: many).frame(height: FilesDialogPanelController.contentHeight(for: many))
            // 9.6: Find on Screen as it reads, finds, finds nothing, and after the window changed.
            VStack(alignment: .leading, spacing: AOMSpace.x4) {
                ForEach(0..<Self.finds.count, id: \.self) { ScreenFindBar(model: Self.finds[$0]).frame(width: ScreenFindPanel.width) }
                AOMScreenFindMarks().frame(width: ScreenFindPanel.width, height: 150)
            }
        }
        .padding(AOMSpace.x5)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(AOMColor.canvas)
    }
}

/// The switches of the everyday utilities as they are when they are on.
private struct AOMUtilitiesGallery: View {
    var body: some View {
        ScrollView {
            AOMSection("Everyday Utilities") {
                SoundOutputOrderRow()
                AppKeysRow()
                ReopenClosedRow()
                StashWindowsRow()
                FinderPicturesRow()
                WholeFileNamesRow()
            }
            .padding(AOMSpace.x5)
        }
        .background(AOMColor.canvas)
    }
}
#endif
