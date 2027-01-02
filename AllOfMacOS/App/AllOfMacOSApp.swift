import AOMCore
import SwiftUI
import UniformTypeIdentifiers
import AppKit

/// The process entry: `AOMMain/main.swift` calls `main()` (7.57: the app is a library, Package.swift says why).
public enum AOMLauncher {
    private static var instanceLease: SingleInstanceLease?
    public static func main() {
        if CommandLine.arguments.dropFirst().first == AppRestRecovery.flag {
            guard CommandLine.arguments.count == 3 else { exit(2) }
            let recovered = AppRestReceiptStore.system?.consume(CommandLine.arguments[2], ownerGone: {
                AppRestReceiptStore.waitForOwnerExit($0)
            })
            exit(recovered == true ? 0 : 2)
        }
        // 9.4: a status line of Claude Code, asked for several times a second: nothing else is begun.
        if CommandLine.arguments.count > 1, CommandLine.arguments[1] == AgentLimitsCommand.word { AgentLimitsCommand.run(CommandLine.arguments) }
        if CommandLine.arguments.count > 1, CommandLine.arguments[1] == HangulReadCommand.word { HangulReadCommand.run(Array(CommandLine.arguments.dropFirst(2))) }
        if CommandLine.arguments.dropFirst().elementsEqual(["--aom-selftest-capture-text"]) { NativeTextCaptureCheck.run() }
        if CommandLine.arguments.dropFirst().elementsEqual(["--aom-selftest-capture-text", "ko"]) { NativeTextCaptureCheck.run(korean: true) }
        // 7.54: what the Files and Folder Rules services in AOMCore ask of the app.
        AOMAppHooks.install()
        let args = ProcessInfo.processInfo.arguments
        // AI tools launch `AllOfMacOS --mcp` as a stdio MCP server; it only
        // bridges to the running app and never starts a second UI instance.
        if args.contains("--mcp") { ClipboardMCPBridge.run(arguments: args) }
        // 9.4 (D1): a guard for AOM's own process, which turns the built-in screen's light on if that is killed.
        if args.count > 1, args[1] == BuiltInDisplayOff.guardFlag { BuiltInDisplayOff.standGuard(Array(args.dropFirst(2))) }
        // A malformed preview launch must never fall back to the real preset.
        if (args.contains("--aom-ui-preview") || Bundle.main.bundleIdentifier == AOMApp.previewBundleID) && !PresetManager.isUIPreview {
            fputs("UI preview requires an isolated temporary directory.\n", stderr); exit(2)
        }
        if let i = args.firstIndex(of: "--aom-restore-audio"), args.indices.contains(i + 1) {
            let before = AudioOutputRestore.defaultOutputUID() ?? ""
            let restored = AudioOutputRestore.restoreIfNeeded(reason: "command line")
            let after = AudioOutputRestore.defaultOutputUID() ?? ""
            let result: [String: Any] = ["restored": restored, "before": before, "after": after]
            writeCheck(result, path: args[i + 1]); exit(0)
        }
        if let i = args.firstIndex(of: "--aom-select-audio"), args.indices.contains(i + 2) {
            _ = NSApplication.shared
            let name = args[i + 1]
            var completed = false; var success = false
            let before = AudioOutputService.currentDeviceID()
            AudioOutputService.shared.select(name: name, uid: nil) { ok in success = ok; completed = true }
            let deadline = Date().addingTimeInterval(20)
            while !completed && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
            let result: [String: Any] = ["requested": name, "success": success && completed,
                "accessibility": AXIsProcessTrusted(), "before": before.map(Int.init) ?? -1,
                "after": AudioOutputService.currentDeviceID().map(Int.init) ?? -1]
            writeCheck(result, path: args[i + 2]); exit(success && completed ? 0 : 1)
        }
        if let i = args.firstIndex(of: "--aom-adjust-volume"), args.indices.contains(i + 2), let delta = Double(args[i + 1]), abs(delta) <= 6 {
            _ = NSApplication.shared
            let before = AudioOutputService.currentVolume()
            var completed = false; var success = false
            AudioOutputService.shared.adjustVolume(percentagePoints: delta) { ok in success = ok; completed = true }
            let deadline = Date().addingTimeInterval(3)
            while !completed && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
            writeCheck(["success": success && completed, "deltaPercentagePoints": delta,
                        "before": before.map(Double.init) ?? -1, "after": AudioOutputService.currentVolume().map(Double.init) ?? -1], path: args[i + 2])
            exit(success && completed ? 0 : 1)
        }
        // 7.37 (R1): the bundled WebP codec on this Mac, for CI on macOS 15 (the oldest GitHub runs) and 27.
        if let i = args.firstIndex(of: "--aom-selftest-webp"), args.indices.contains(i + 1) {
            let report = WebPEncoder.selfTest()
            writeCheck(report, path: args[i + 1])
            exit(report["success"] as? Bool == true ? 0 : 1)
        }
        if let i = args.firstIndex(of: "--aom-check-xpc"), args.indices.contains(i + 1) {
            _ = NSApplication.shared
            let allCases: [(String, String, Double, Int32, Bool)] = [
                ("shell", "sleep 0.2; printf xpc-ok", 2, 0, false),
                ("applescript", "return \"xpc-apple-ok\"", 2, 0, false),
                ("shell", "exit 7", 2, 7, false),
                ("shell", "yes x | head -c 200000", 2, 0, false),
                ("shell", "sleep 30 & echo $!; wait", 0.2, 137, true),
                ("shell", "kill -KILL $PPID", 2, -1, false),
                ("shell", "printf recovered", 2, 0, false)]
            // Signed CI only needs a successful round trip to this bundle's XPC service.
            let cases = args.contains("--aom-xpc-ping-only") ? Array(allCases.prefix(1)) : allCases
            var reports: [[String: Any]] = []; var done = false; var ticks = 0
            let timer = Timer.scheduledTimer(withTimeInterval: 0.01, repeats: true) { _ in ticks += 1 }
            func step(_ index: Int) {
                guard index < cases.count else { done = true; return }
                let (kind, source, timeout, expected, expectedTimeout) = cases[index]
                ScriptRunnerClient.shared.run(kind: kind, source: source, timeout: timeout) { code, output, timedOut in
                    var ok = code == expected && timedOut == expectedTimeout
                    if index == 0 { ok = ok && output == "xpc-ok" }
                    if index == 1 { ok = ok && output.trimmingCharacters(in: .whitespacesAndNewlines) == "xpc-apple-ok" }
                    if index == 3 { ok = ok && output.utf8.count == 65536 }
                    if index == 6 { ok = ok && output == "recovered" }
                    reports.append(["case": index, "success": ok, "exitCode": code, "timedOut": timedOut, "outputBytes": output.utf8.count])
                    step(index + 1)
                }
            }
            step(0)
            let deadline = Date().addingTimeInterval(35)
            while !done && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
            timer.invalidate()
            let success = done && ticks >= (cases.count == 1 ? 3 : 10) && reports.allSatisfy { $0["success"] as? Bool == true }
            writeCheck(["success": success, "mainRunLoopTicks": ticks, "cases": reports], path: args[i + 1])
            exit(success ? 0 : 1)
        }
        // A test host is not a second running copy: it must neither take the
        // input-owner lease nor defer to the installed app, or the suite can
        // never start while AOM is running.
        if !PresetManager.isUIPreview && !PresetManager.isRunningTests {
            let path = FileManager.default.temporaryDirectory.appendingPathComponent("allofmacos-input-owner.lock").path
            guard let lease = SingleInstanceLease(path: path) else {
                // Opened again, not only brought forward: the running copy shows its window.
                if let running = NSRunningApplication.runningApplications(withBundleIdentifier: AOMApp.bundleID)
                    .first(where: { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier })?.bundleURL {
                    let open = try? Process.run(URL(fileURLWithPath: "/usr/bin/open"), arguments: ["--", running.path])
                    open?.waitUntilExit()
                }
                return
            }
            instanceLease = lease
        } else { ActionExecutor.onActionExecuted = { _ in } }
        AllOfMacOSApp.main()
    }

    private static func writeCheck(_ result: [String: Any], path: String) {
        do {
            let data = try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys])
            try data.write(to: URL(fileURLWithPath: path), options: .atomic)
        } catch { fputs("Check report failed: \(error)\n", stderr); exit(2) }
    }
}

struct AllOfMacOSApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    /// 7.21: held, not observed. As a @StateObject every AppState change
    /// (a page switch, a keystroke in a search field, a selection) re-ran this
    /// body, so SwiftUI rebuilt the main menu each time and macOS 27 donated
    /// the new menu to Spotlight (CoreSpotlight "Submitting donation", twice
    /// per change, 700+ a day, all failing). The accent root and the menu
    /// commands observe only what they draw.
    @State private var appState = AppState()

    var body: some Scene {
        WindowGroup {
            AOMAccentRoot(appState: appState) {
                MainWindow(appState: appState)
                    .aomAccessibilityPreview()
                    .environmentObject(appState)
                    .frame(minWidth: AOMSize.windowMinWidth, minHeight: AOMSize.windowMinHeight)
                    .task { appDelegate.appState = appState }
            }
        }
        .windowStyle(.titleBar)
        .windowToolbarStyle(.unified)
        .windowResizability(.contentMinSize)
        .defaultSize(width: 1280, height: 800)
        // aom:// links and opened files are handled by AppDelegate; without
        // this every link (Raycast, Shortcuts, Alfred) opened another window.
        .handlesExternalEvents(matching: [])
        .commands {
            SidebarCommands()
            // View: Back, Forward, every page, Search…, Customize Workspace…
            // (System Settings' View menu; HIG The menu bar, design-3.4.0 b.14).
            CommandGroup(before: .sidebar) {
                AOMHistoryMenuItems(appState: appState, showMainWindow: { appDelegate.showMainWindow() })
                Divider()
                // 7.40.2: in the sidebar's order, every page with a shortcut.
                ForEach(AOMMainTab.displayOrder) { tab in
                    Button(tab.title) {
                        // 8.12.1: ⌘1–⌘9 meant for the app under an AOM overlay.
                        guard AOMOverlayActivation.mainWindowMenuCommandAllowed() else { return }
                        if tab == .home { AOMWorkspaceDestination.open(.today, in: appState.navigation) }
                        else { appState.selectedMainTab = tab }
                        appDelegate.showMainWindow()
                    }
                    .keyboardShortcut(tab.pageShortcut)
                }
                Button(AOMWorkspaceDestination.allTools.title) {
                    guard AOMOverlayActivation.mainWindowMenuCommandAllowed() else { return }
                    AOMWorkspaceDestination.open(.allTools, in: appState.navigation)
                    appDelegate.showMainWindow()
                }
                Divider()
                AOMSearchMenuItem(showLauncher: { AOMLauncherController.shared.show() },
                                  showPreview: { appState.showingCommandPalette = true })
                AOMJobsMenuItem()
                Button("Customize Today…") {
                    appDelegate.showMainWindow()
                    appState.selectedMainTab = .home
                    AOMWorkspaceLayout.shared.customizeRequested = true
                }
                Divider()
            }
            CommandGroup(replacing: .help) {
                Button("Show Welcome Again") {
                    appDelegate.showMainWindow()
                    appState.showTutorialRequested = true
                }
                // 7.42 (U-09): the shortcuts and the cheat sheet, from the main
                // window too (the cheat sheet was only in the menu bar's More).
                Button("Keyboard Shortcuts") { AOMSettingsLink.open(.shortcuts) }
                Button("Show Cheat Sheet") { GestureHUD.shared.toggleCheatSheet() }
                // 7.53.8 (A59): the update notes, again after they were closed.
                Button("What’s New") { WhatsNew.presentFromHelp() }
            }
            TriggerEditorCommands()
            AOMPageCommands()
            WorkflowVariableCommands()
            CommandGroup(after: .newItem) {
                // 7.40.2: no ⌘O — it opened an annotation project from every page.
                Button("Open Annotation Project…") { AnnotationEditorController.shared.chooseProject() }
            }
            CommandGroup(replacing: .appTermination) {
                Button("Quit All of MacOS") {
                    NSApp.terminate(nil)
                }
                .keyboardShortcut("q", modifiers: .command)
            }
        }

        Window("Workflow Variables", id: "workflow-variables") {
            WorkflowVariablesView()
                .scrollIndicators(.aomQuiet)
        }
        .defaultSize(width: 620, height: 440)
        // aom:// links must not open this window (AppDelegate handles them).
        .handlesExternalEvents(matching: [])

        Settings {
            AOMAccentRoot(appState: appState) {
                SettingsHubView(appState: appState)
                    .scrollIndicators(.aomQuiet)
                    .environmentObject(appState)
            }
        }
        // One toolbar row: the pane title sits at the leading edge as in
        // System Settings, instead of a centred title over an empty bar.
        .windowToolbarStyle(.unified)
    }
}

struct BackupSettingsView: View {
    @EnvironmentObject var appState: AppState
    @State private var backupsEnabled = PresetManager.backupsEnabled
    @AppStorage("AOMBackupPath") private var customPath: String?
    @State private var maxBackups = Double(PresetManager.maxBackups)
    @State private var listing = BackupFolderListing()

    var body: some View {
        // The same sections and rows as the other Settings sheets
        // (Permissions, Shortcuts): monochrome symbols, no coloured squircles.
        ScrollView {
            VStack(alignment: .leading, spacing: AOMSpace.sectionGap) {
                AOMSection("Automatic Backups") {
                    AOMToggleRow("Enable automatic backups",
                                 detail: "A copy of your automations, profiles and settings each time they change",
                                 symbol: "clock.arrow.circlepath", isOn: $backupsEnabled)
                    AOMSettingRow("Backups to keep", detail: "And the last one of each day for a week", symbol: "archivebox",
                                  help: "While you go on editing, a newer backup takes the place of the last one, so those kept are at least 20 minutes apart. Only verified backups created on this Mac are removed automatically.") {
                        // The shared row slider (track and value widths of
                        // every settings slider; twenty steps slide freely).
                        AOMRowSlider("Backups to keep", value: $maxBackups, in: 1...20, step: 1,
                                     format: { "\(Int($0))" })
                    }
                    AOMSettingRow("Backup folder", detail: folderLabel,
                                  symbol: "folder") {
                        HStack(spacing: AOMSpace.x2) {
                            Button("Choose…") {
                                let panel = AOMFilePicker.open(files: false, folders: true, createsFolders: true)
                                if AOMOverlayActivation.runModal(panel) == .OK, let url = panel.url {
                                    setFolder(url)
                                }
                            }
                            if customPath?.isEmpty == false {
                                Button("Use the Default Folder") { setFolder(nil) }
                            }
                        }
                    }
                }
                .onChange(of: backupsEnabled) { _, newValue in PresetManager.backupsEnabled = newValue }
                .onChange(of: maxBackups) { _, newValue in PresetManager.maxBackups = Int(newValue) }

                // What a backup holds, stated where backups are restored
                // (audit 2026-10-28 F07).
                Text("Each backup holds your automations, app-specific sets, activation groups and snap layouts, plus the settings of the same moment: gestures and their timing, title-bar snap, key remapping, pausing rules, shortcuts, capture, text capture and recording, clipboard preferences, audio and appearance. Restoring them puts back exactly those settings, including the ones that were still at their defaults. Not included: clipboard history, captures and recordings, the backup and capture folders, the backup options, whether automation is paused, and AI tool or screen-reading access.")
                    .aomText(AOMFont.callout, AOMColor.textGuide)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, AOMSpace.x0_5)

                AOMSection("Existing Backups", detail: listing.rows.isEmpty ? nil : "\(listing.rows.count)") {
                    // The section-title link of the other sheets ("Restore
                    // Capture Defaults"), not a bordered button.
                    AOMCardLink("Show in Finder", symbol: nil) {
                        NSWorkspace.shared.open(PresetManager.backupDirectory)
                    }
                    .help("Open the backup folder in Finder")
                } content: {
                    backupRows
                    if let visit = listing.request, listing.phase == .ready {
                        AOMSettingRow("Older or copied backup", detail: "Review a backup in this folder without adding it to automatic cleanup.",
                                      symbol: "doc.badge.clock") {
                            Button("Choose File…") { choosePreviousBackup(from: visit) }
                                .accessibilityLabel("Choose an older or copied backup to review")
                        }
                    }
                }
            }
            .aomSettingsSheetContent()
        }.scrollIndicators(.aomQuiet)
        .onAppear { refresh() }
        .onChange(of: customPath) { _, _ in
            if listing.request?.directory != PresetManager.configuredBackupDirectory { refresh() }
        }
        .task(id: listing.request) { [request = listing.request] in
            guard let request, !Task.isCancelled else { return }
            let rows = await Task.detached(priority: .utility) {
                try? PresetManager.readBackups(in: request.directory)
            }.value
            guard !Task.isCancelled else { return }
            listing.finish(rows, for: request, current: PresetManager.configuredBackupDirectory)
        }
    }

    private var folderLabel: String {
        if let customPath, !customPath.isEmpty { return (customPath as NSString).abbreviatingWithTildeInPath }
        return "Default (~/.allofmacos_backups)"
    }

    private func setFolder(_ url: URL?) {
        customPath = url?.path
        refresh()
    }

    private func refresh() {
        listing.begin(in: PresetManager.configuredBackupDirectory)
    }

    @ViewBuilder
    private var backupRows: some View {
        switch listing.phase {
        case .loading:
            ProgressView("Reading backups")
                .controlSize(.small)
                .frame(maxWidth: .infinity, minHeight: AOMSize.rowDetail)
        case .unavailable:
            AOMSettingRow("Can’t read this backup folder", detail: "Check access or choose another folder.",
                          symbol: "exclamationmark.triangle") {
                Button("Retry") { refresh() }
            }
        case .ready:
            if listing.rows.isEmpty {
                AOMInlineEmpty(symbol: "doc.badge.clock", message: "No automatic backups on this Mac yet.")
            } else if let visit = listing.request {
                ForEach(listing.rows, id: \.url) { backup in
                    let date = backup.date.aomStamp
                    AOMSettingRow(date, detail: backupSubtitle(backup), symbol: "doc.badge.clock") {
                        HStack(spacing: AOMSpace.x2) {
                            Button("Restore…") { confirmRestore(backup.url, date: backup.date, from: visit) }
                                .accessibilityLabel("Restore the backup from \(date)")
                            Button("Show in Finder") {
                                guard check(backup.url, from: visit) else { return }
                                NSWorkspace.shared.selectFile(backup.url.path, inFileViewerRootedAtPath: "")
                            }
                            .accessibilityLabel("Show the backup from \(date) in Finder")
                        }
                    }
                }
            }
        }
    }

    private func choosePreviousBackup(from visit: BackupFolderListing.Request) {
        guard listing.request == visit, visit.directory == PresetManager.configuredBackupDirectory else { return }
        let panel = AOMFilePicker.open(files: true, folders: false, multiple: false, types: [.json],
                                       directory: visit.directory, title: "Choose an AOM Backup",
                                       message: "Choose a preset_backup_… JSON file in the current backup folder.",
                                       prompt: "Review")
        panel.resolvesAliases = false
        guard AOMOverlayActivation.runModal(panel) == .OK, let url = panel.url else { return }
        guard let choice = listing.nominated(url, from: visit, current: PresetManager.configuredBackupDirectory) else {
            appState.presetOperationReporter("Backup Unavailable", "Choose an AOM backup in the current folder.", .failure)
            return
        }
        confirmRestore(choice.url, date: choice.date, from: visit, nominated: choice)
    }

    private func check(_ url: URL, from visit: BackupFolderListing.Request,
                       nominated: PresetManager.BackupInfo? = nil) -> Bool {
        guard listing.allows(url, from: visit, current: PresetManager.configuredBackupDirectory, nominated: nominated) else {
            refresh()
            appState.presetOperationReporter("Backup Unavailable",
                                             "The backup or folder changed. Choose a backup again.", .failure)
            return false
        }
        return true
    }

    private func backupSubtitle(_ backup: PresetManager.BackupInfo) -> String {
        let size = ByteCountFormatter.string(fromByteCount: backup.size, countStyle: .file)
        let name = backup.url.deletingPathExtension().lastPathComponent
        if name.contains("-before-import") { return "\(size) · kept before an import" }
        if name.contains("-before-restore") { return "\(size) · kept before a restore" }
        return size
    }

    /// One backup restores the automations, and — when it was saved with
    /// them — the settings of the same moment (e.g. on a new Mac).
    private func confirmRestore(_ url: URL, date: Date, from visit: BackupFolderListing.Request,
                                nominated: PresetManager.BackupInfo? = nil) {
        guard check(url, from: visit, nominated: nominated) else { return }
        // What would change, before anything does.
        guard let source = try? PresetManager.prepareRestore(of: url) else {
            appState.presetOperationReporter("Couldn't Read the Backup",
                                             "\(url.lastPathComponent) is not a readable AOM backup. Nothing was changed.", .failure)
            return
        }
        // Offered only when the settings file was actually read.
        let preview = source.preview(current: appState.currentPreset)
        let hasSettings = preview.hasSettings
        let alert = NSAlert()
        alert.messageText = "Restore the backup from \(date.aomStamp)?"
        alert.informativeText = preview.summary + "\n\n"
            + "It replaces your current automations, app profiles and snap layouts"
            + (hasSettings ? ", and optionally your settings" : "")
            + ". What it replaces is kept as a backup first."
        alert.addButton(withTitle: "Restore Automations")
        if hasSettings { alert.addButton(withTitle: "Restore Automations and Settings") }
        alert.addButton(withTitle: "Cancel")
        guard let confirmed = BackupFolderListing.confirmed(source, response: AOMOverlayActivation.runModal(alert)),
              check(confirmed.url, from: visit, nominated: nominated) else { return }
        appState.restorePresetBackup(confirmed)
        refresh()
    }
}
