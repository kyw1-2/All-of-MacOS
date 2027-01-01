import AOMCore
import AppKit
import Combine

// 7.8 (Codex spec ME-01…03, AC-01…03): AOM's own menu bar icon, arranged by
// the person. A click opens the panel (its quick commands: which, in what
// order, 1–4 a row); a right-click or ⌥-click opens the menu (commands,
// separators, one level of groups, menu bar items under names of their
// own). Edits are a draft until Apply; nothing runs while editing. The
// system part — Edit Menu…, All Commands (the full 7.7 menu) and Quit —
// is always there, so a menu emptied by mistake can be put back.

/// A command the panel and the menu can hold.
struct AOMMenuCommand: Identifiable {
    let id: String
    let title: String
    let symbol: String
    /// The group the editor lists it under.
    let category: String
    /// A checkmark in the menu (a switch that is on now); nil: no state.
    var isOn: (@MainActor () -> Bool)? = nil
    var compactTitle: String? = nil
    var isEnabled = true
    let run: @MainActor () -> Void
}

@MainActor
enum AOMMenuCommandCatalog {
    static let menuItemPrefix = "item:"

    /// A button can survive the state that gave it its name: panel close
    /// defers execution, and a menu may stay open over a session change.
    /// Keep the advertised action or decline; never perform its opposite.
    static func workspaceCommand(_ snapshot: WorkspaceCommand) -> AOMMenuCommand {
        let kind = snapshot.kind
        return AOMMenuCommand(id: kind.layoutID, title: snapshot.title, symbol: snapshot.symbol,
                              category: category(kind.module)) {
            switch kind {
            case .recordScreen, .muteMicrophone:
                guard snapshot.matches(recording: ScreenRecordingService.shared.isRecording,
                                       muted: MicMuteController.shared.isMuted) else {
                    GestureHUD.shared.show(title: "Action Changed", detail: "Check its new name and try again.")
                    return
                }
            default: break
            }
            kind.run()
        }
    }

    /// Keep the layout ID even while collection is unavailable. Capture the
    /// exact pause/resume action, not a toggle: the menu may stay open over
    /// a storage failure, a timed resume or an engine change. Feature menus
    /// revalidate that same intent at dispatch. Never substitute Open History.
    static func historyCommand(_ features: [AOMFeatureCommand]?) -> AOMMenuCommand {
        let change = features?.first { $0.id == "clipboard.pause" || $0.id == "clipboard.resume" }
        return AOMMenuCommand(id: "clip.pause", title: change?.title ?? "Collect Copies",
                              symbol: change?.symbol ?? "doc.on.clipboard", category: "Clipboard",
                              compactTitle: change.map { $0.id == "clipboard.resume" ? "Resume Clips" : "Pause Clips" },
                              isEnabled: change != nil) { change?.run() }
    }

    /// Every command, in the editor's order. A real panel can also supply
    /// the snapshot used for its live rows, keeping both surfaces in sync.
    /// With `only`, what has to be asked for or sorted first is made for these
    /// ids alone (9.2, re-review 05-25: the panel shows a handful).
    static func all(panel: AOMMenuBarPanelModel? = nil, editing: Bool = false, only: Set<String>? = nil) -> [AOMMenuCommand] {
        func wants(_ id: String) -> Bool { only?.contains(id) ?? true }
        func wantsAny(_ prefix: String) -> Bool { only?.contains { $0.hasPrefix(prefix) } ?? true }
        let live = !PresetManager.isUIPreview && !PresetManager.isRunningTests
        let recording = panel?.recording ?? (live && ScreenRecordingService.shared.isRecording)
        let muted = panel?.micMuted ?? (live && MicMuteController.shared.isMuted)
        var commands: [AOMMenuCommand] = WorkspaceQuickActionKind.allCases.map { kind in
            workspaceCommand(WorkspaceCommand(kind, recording: recording, muted: muted))
        }
        commands += [
            AOMMenuCommand(id: "aom.launcher", title: "Open Launcher", symbol: "magnifyingglass", category: "All of MacOS") {
                AOMLauncherController.shared.show()
            },
            AOMMenuCommand(id: "aom.window", title: "Open All of MacOS", symbol: "macwindow", category: "All of MacOS") {
                AppDelegate.current?.showMainWindow()
            },
            AOMMenuCommand(id: "aom.settings", title: "Settings…", symbol: "gearshape", category: "All of MacOS") {
                AppDelegate.current?.openSettingsWindow()
            },
            AOMMenuCommand(id: "aom.engine", title: "Automation", symbol: "bolt", category: "Automation",
                           isOn: { AppDelegate.current?.appState?.globalEnabled ?? true }) {
                AppDelegate.current?.appState?.toggleGlobalEnabled()
            },
            AOMMenuCommand(id: "aom.hud", title: "On-Screen Feedback", symbol: "rectangle.on.rectangle", category: "Automation",
                           isOn: { HUDPreferences.read().mode != .off }) {
                if HUDPreferences.toggleQuickMode() == .off { GestureHUD.shared.dismiss() }
            },
            AOMMenuCommand(id: "aom.cheatSheet", title: "Show Cheat Sheet", symbol: "list.bullet.rectangle", category: "Automation") {
                GestureHUD.shared.toggleCheatSheet()
            },
            AOMMenuCommand(id: "clip.stack", title: "Paste Stack", symbol: "square.stack.3d.down.right", category: "Clipboard") {
                ClipboardPanelController.shared.showStack()
            },
            historyCommand(live && !editing && wants("clip.pause") ? AOMFeatureMenus.clipboard() : nil),
            AOMMenuCommand(id: "focus.awake", title: "Keep Awake", symbol: "cup.and.saucer", category: "Focus",
                           isOn: { KeepAwakeService.shared.isActive }) {
                let service = KeepAwakeService.shared
                if service.isActive { service.stop() } else { service.start(minutes: nil, keepDisplay: false) }
            },
            AOMMenuCommand(id: "win.snap", title: "Drag to Snap", symbol: "rectangle.split.2x2", category: "Windows",
                           isOn: { AppDelegate.current?.appState?.currentPreset.snappingEnabled ?? false }) {
                if let appState = AppDelegate.current?.appState { appState.setSnappingEnabled(!appState.currentPreset.snappingEnabled) }
            },
            AOMMenuCommand(id: "bar.shelf", title: "Menu Bar Shelf", symbol: "rectangle.topthird.inset.filled", category: "Menu Bar") {
                AOMMenuShelfController.shared.toggle()
            },
            AOMMenuCommand(id: "bar.strip", title: "Menu Bar Strip", symbol: "menubar.rectangle", category: "Menu Bar") {
                MenuBarStripController.shared.toggle()
            },
            revealCommand(running: MenuBarLayoutModel.showsSample || MenuBarHider.shared.isRunning),
        ]
        if #available(macOS 14.2, *) {
            let mixing = panel?.appAudio ?? (live && !editing && AppAudioEngine.shared.isEnabled)
            commands += [
                AOMMenuCommand(id: "audio.engine", title: "App Mixing", symbol: "speaker.wave.2", category: "Audio",
                               isOn: { mixing }) {
                    guard live && !editing, AppAudioEngine.shared.isEnabled == mixing else { return }
                    AppAudioEngine.shared.isEnabled = !mixing
                },
                AOMMenuCommand(id: "audio.mixer", title: "Floating Mixer…", symbol: "slider.horizontal.3", category: "Audio") {
                    AppAudioMixerService.shared.showPanel()
                },
            ]
        }
        // AC-01: saved Scenes, by their id.
        for scene in wantsAny("scene:") ? SceneStore.shared.scenes : [] {
            commands.append(AOMMenuCommand(id: "scene:\(scene.id.uuidString)", title: scene.name, symbol: "rectangle.3.group",
                                           category: "Scenes") {
                if let current = SceneStore.shared.scenes.first(where: { $0.id == scene.id }) { SceneRunner.shared.run(current) }
            })
        }
        // MB-02: menu bar items people named, opened by their lasting key.
        for (key, alias) in wantsAny(menuItemPrefix) ? AOMMenuBarAliasStore.shared.aliases.sorted(by: { $0.key < $1.key }) : [] {
            let fallback = String(key.split(separator: "|").last ?? "Item").replacingOccurrences(of: "sys:", with: "")
                .replacingOccurrences(of: "ax:", with: "").replacingOccurrences(of: "desc:", with: "")
            commands.append(AOMMenuCommand(id: menuItemPrefix + key, title: alias.name ?? fallback, symbol: alias.symbol ?? "menubar.rectangle",
                                           category: "Menu bar items") {
                AOMMenuShelfController.shared.open(stableKey: key)
            })
        }
        return only.map { ids in commands.filter { ids.contains($0.id) } } ?? commands
    }

    /// Snapshot the advertised intent too: a control labelled Set Up must
    /// never reveal Always Hidden if the hider starts before the click.
    static func revealCommand(running: Bool) -> AOMMenuCommand {
        AOMMenuCommand(id: "bar.revealAll", title: running ? "Show All Hidden Icons" : "Set Up Icon Hiding",
                       symbol: running ? "chevron.left.2" : "eye.slash", category: "Menu Bar") {
            guard running, MenuBarHider.shared.isRunning else {
                MenuBarNavigation.open(tab: .general)
                return
            }
            MenuBarHider.shared.revealFromTrigger(includeAlways: true)
        }
    }

    static func category(_ module: AOMModule) -> String {
        switch module {
        case .capture: return "Capture"
        case .clipboard: return "Clipboard"
        case .files: return "Files"
        case .focus: return "Focus"
        case .audio: return "Audio"
        case .tiling: return "Windows"
        default: return "All of MacOS"
        }
    }

    /// 9.16: for "Find a command"; scenes and menu bar items have the names people gave them.
    nonisolated static let korean: [String: String] = [
        "qa.captureArea": "영역 캡처, 캡쳐, 화면 일부", "qa.captureWindow": "창 캡처, 캡쳐", "qa.recordScreen": "화면 녹화, 녹화 중지",
        "qa.copyText": "화면 글자 복사, 텍스트 추출, 글자 인식", "qa.clipboardHistory": "클립보드 기록, 복사한 것",
        "qa.measureScreen": "화면 자, 길이 재기, 측정", "qa.dropShelf": "파일 선반, 드롭 선반", "qa.muteMicrophone": "마이크 끄기, 음소거",
        "qa.windowSwitcher": "창 전환, 창 목록",
        "aom.launcher": "런처 열기, 검색창", "aom.window": "앱 창 열기, 메인 창", "aom.settings": "설정, 환경설정",
        "aom.engine": "자동화 켜기, 끄기", "aom.hud": "화면 알림, 화면 표시", "aom.cheatSheet": "단축키 안내, 커닝 페이퍼",
        "clip.stack": "붙여넣기 묶음, 차례로 붙여넣기", "clip.pause": "클립보드 수집 멈추기, 복사 기록 일시 정지",
        "focus.awake": "잠자기 방지, 깨어 있기", "win.snap": "끌어서 창 배치, 창 스냅",
        "bar.shelf": "메뉴 막대 선반, 메뉴바 아이콘", "bar.strip": "메뉴 막대 줄, 메뉴바 아이콘", "bar.revealAll": "숨긴 아이콘 모두 보기, 아이콘 숨기기 설정",
        "audio.engine": "앱별 음량, 앱 소리 조절", "audio.mixer": "떠 있는 믹서, 앱별 음량",
    ]

    nonisolated static func korean(category: String) -> String {
        switch category {
        case "Capture": "캡처, 캡쳐, 화면 기록"
        case "Clipboard": "클립보드"
        case "Files": "파일"
        case "Focus": "집중"
        case "Audio": "소리, 오디오"
        case "Windows": "창 배치, 창 관리"
        case "Automation": "자동화"
        case "Menu Bar": "메뉴 막대, 메뉴바"
        case "Scenes": "장면"
        case "Menu bar items": "메뉴 막대 항목, 메뉴바 항목"
        default: ""
        }
    }

    static func index(panel: AOMMenuBarPanelModel? = nil, editing: Bool = false, only: Set<String>? = nil) -> [String: AOMMenuCommand] {
        Dictionary(all(panel: panel, editing: editing, only: only).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }
}

/// The arrangement, saved as JSON (AC-03: version, revision, ids, names and
/// order; never a pid, a position or a live value).
struct AOMStatusMenuLayout: Codable, Equatable {
    static let currentVersion = 1

    struct Entry: Codable, Equatable, Identifiable {
        enum Kind: String, Codable { case command, separator, group }
        var id = UUID()
        var kind: Kind
        var command: String?
        /// A name of the person's for a command, or a group's title.
        var title: String?
        /// A group's commands and separators (one level).
        var children: [Entry]?

        static func command(_ id: String, title: String? = nil) -> Entry { Entry(kind: .command, command: id, title: title) }
        static var separator: Entry { Entry(kind: .separator) }
        static func group(_ title: String, _ children: [Entry] = []) -> Entry { Entry(kind: .group, title: title, children: children) }
    }

    /// The commands these entries name, in groups too.
    static func commandIDs(_ entries: [Entry]) -> Set<String> {
        entries.reduce(into: []) { ids, entry in
            if let id = entry.command { ids.insert(id) }
            ids.formUnion(commandIDs(entry.children ?? []))
        }
    }

    var version = Self.currentVersion
    var revision = 0
    /// The right-click menu; nil until the person applies one (the 7.7 menu shows).
    var menu: [Entry]?
    /// The panel's quick commands; nil follows Workspace's quick actions.
    var panel: [String]?
    /// Quick commands in one row of the panel (1–4); the rest go under More.
    var panelPerRow = 3
    var effectivePanelColumns: Int { panel == nil ? 4 : Self.clampedPerRow(panelPerRow) }

    /// Pure (ME-02): what is drawn — no separator first, last or twice in a
    /// row, no empty group, nothing whose command no longer exists.
    static func normalized(_ entries: [Entry], known: Set<String>) -> [Entry] {
        var out: [Entry] = []
        for entry in entries {
            switch entry.kind {
            case .command:
                guard let id = entry.command, known.contains(id) else { continue }
                out.append(entry)
            case .separator:
                guard let last = out.last, last.kind != .separator else { continue }
                out.append(entry)
            case .group:
                var group = entry
                group.children = normalized((entry.children ?? []).filter { $0.kind != .group }, known: known)
                guard !(group.children ?? []).isEmpty else { continue }
                out.append(group)
            }
        }
        while out.last?.kind == .separator { out.removeLast() }
        return out
    }

    /// Pure: clamps a stored per-row count.
    static func clampedPerRow(_ value: Int) -> Int { min(4, max(1, value)) }

    /// ME-03: the first menu, from what the person already arranged —
    /// Workspace's quick actions in their order, then the switches the 7.7
    /// menu kept on top, then the window and Settings.
    @MainActor static func starter(quickActions: [WorkspaceQuickActionKind]) -> [Entry] {
        var entries: [Entry] = quickActions.map { .command($0.layoutID) }
        entries.append(.separator)
        entries += ["focus.awake", "aom.engine"].map { .command($0) }
        if #available(macOS 14.2, *) { entries.insert(.command("audio.engine"), at: entries.count - 1) }
        entries.append(.separator)
        entries += ["aom.window", "aom.settings"].map { .command($0) }
        return entries
    }
}

@MainActor
final class AOMStatusMenuStore: ObservableObject {
    static let shared = AOMStatusMenuStore()
    nonisolated static let key = "AOMStatusMenuLayout"
    nonisolated static let unreadableKey = "AOMStatusMenuLayout.unreadable"

    @Published private(set) var layout: AOMStatusMenuLayout
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        layout = Self.decode(defaults.data(forKey: Self.key)) ?? AOMStatusMenuLayout()
    }

    /// Nil when it is damaged or a newer AOM wrote it.
    private static func decode(_ data: Data?) -> AOMStatusMenuLayout? {
        guard let data, let saved = try? JSONDecoder().decode(AOMStatusMenuLayout.self, from: data),
              saved.version <= AOMStatusMenuLayout.currentVersion else { return nil }
        return saved
    }

    enum SaveResult: Equatable { case saved, conflict, failed }

    /// Saves a whole draft at once (ME-02). A draft started from an older
    /// revision is refused, so two open editors can't overwrite each other.
    @discardableResult
    func save(_ draft: AOMStatusMenuLayout, basedOn revision: Int) -> SaveResult {
        guard revision == layout.revision else { return .conflict }
        // A restore or a second editor can have changed the saved menu. It is
        // taken over here, so Reload in the editor shows it.
        if let stored = defaults.object(forKey: Self.key) {
            if let saved = Self.decode(stored as? Data) {
                guard saved == layout else { layout = saved; return .conflict }
            } else {
                // Damaged, or from a newer AOM: kept aside, or the menu could never be changed again.
                defaults.set(stored, forKey: Self.unreadableKey)
            }
        } else if layout != AOMStatusMenuLayout() {
            layout = AOMStatusMenuLayout()
            return .conflict
        }
        guard revision < Int.max else { return .failed }
        var next = draft
        next.version = AOMStatusMenuLayout.currentVersion
        next.revision = layout.revision + 1
        next.panelPerRow = AOMStatusMenuLayout.clampedPerRow(next.panelPerRow)
        guard let data = try? JSONEncoder().encode(next) else { return .failed }
        defaults.set(data, forKey: Self.key)
        layout = next
        return .saved
    }

    /// Back to the 7.7 menu and Workspace's quick actions.
    func restoreDefaults() {
        save(AOMStatusMenuLayout(), basedOn: layout.revision)
    }

    /// The panel's quick commands now (AC-02).
    /// 7.24 (menu bar spec MBP-2): four tools, not three captures under the
    /// Capture tile — Capture Area, Clipboard History, the Drop Shelf, Show
    /// All Hidden Icons (Keep Awake and Focus are the chips above). The
    /// person's own list (the menu editor) still wins.
    static let defaultPanelCommandIDs = ["qa.captureArea", "qa.clipboardHistory", "qa.dropShelf", "bar.revealAll"]

    static func resolvedIDs(custom: [String]?, workspace: [String]) -> [String] {
        if let custom { return custom }
        var seen = Set<String>()
        return (defaultPanelCommandIDs + workspace).filter { seen.insert($0).inserted }
    }

    func panelCommands(panel: AOMMenuBarPanelModel? = nil) -> [AOMMenuCommand] {
        let ids = Self.resolvedIDs(custom: layout.panel,
            workspace: AOMWorkspaceLayout.shared.visibleQuickActions.map(\.layoutID))
        let index = AOMMenuCommandCatalog.index(panel: panel, only: Set(ids))
        return ids.compactMap { index[$0] }
    }
}

/// Turns entries into menu items. A command item runs its closure through
/// this target, after the menu has closed.
@MainActor
final class AOMMenuCommandTarget: NSObject {
    static let shared = AOMMenuCommandTarget()

    @objc func runCommand(_ sender: NSMenuItem) {
        guard let run = sender.representedObject as? AOMMenuRunBox else { return }
        DispatchQueue.main.async { run.run() }
    }

    func items(for entries: [AOMStatusMenuLayout.Entry], index: [String: AOMMenuCommand]) -> [NSMenuItem] {
        let known = Set(index.keys)
        return AOMStatusMenuLayout.normalized(entries, known: known).compactMap { entry in
            switch entry.kind {
            case .separator:
                return .separator()
            case .command:
                guard let id = entry.command, let command = index[id] else { return nil }
                return item(command, title: entry.title)
            case .group:
                let group = NSMenuItem(title: entry.title ?? "Group", action: nil, keyEquivalent: "")
                group.image = NSImage(systemSymbolName: "folder", accessibilityDescription: nil)
                let submenu = NSMenu(title: entry.title ?? "Group")
                for child in items(for: entry.children ?? [], index: index) { submenu.addItem(child) }
                group.submenu = submenu
                return group
            }
        }
    }

    func item(_ command: AOMMenuCommand, title: String? = nil) -> NSMenuItem {
        let name = title.flatMap { $0.isEmpty ? nil : $0 } ?? command.title
        let item = NSMenuItem(title: name, action: #selector(runCommand(_:)), keyEquivalent: "")
        item.target = self
        item.image = NSImage(systemSymbolName: command.symbol, accessibilityDescription: nil)
        guard command.isEnabled else {
            item.action = nil
            item.isEnabled = false
            item.toolTip = "Check Save Copies in the AOM panel."
            return item
        }
        item.representedObject = AOMMenuRunBox(command.run)
        if let isOn = command.isOn { item.state = isOn() ? NSControl.StateValue.on : NSControl.StateValue.off }
        return item
    }
}

final class AOMMenuRunBox: NSObject {
    let run: @MainActor () -> Void
    init(_ run: @escaping @MainActor () -> Void) { self.run = run }
}
