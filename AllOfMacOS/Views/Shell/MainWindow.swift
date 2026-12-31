import AOMCore
import AppKit
import Combine
import SwiftUI

struct MainWindow: View {
    /// Not observed (9.2): what this window's frame shows of it is in `shellModel`.
    let appState: AppState
    @ObservedObject private var shellModel: AOMShellModel
    @AppStorage("AOMShowLog") private var showLog = false
    @AppStorage("AOMShowTouchVisualizer") private var showTouchVisualizer = false
    /// A preview opens Welcome only when asked: over a page it hid what was
    /// to be looked at and checked.
    @State private var showTutorial = !UserDefaults.hasSeenTutorial && !PresetManager.isUIPreview
    @AppStorage("AOMAppearance") private var appearance: String = "system"
    @Environment(\.openSettings) private var openSettings
    /// Not observed: the page change itself is recorded by `AOMNavigation`.
    private let history = AOMNavigationHistory.shared

    init(appState: AppState) {
        self.appState = appState
        shellModel = appState.shell
    }

    /// The last page, restored at launch (HIG Launching: restore the previous
    /// state). Isolated previews and tests share no state with the app, so
    /// they neither read nor write it.
    static let lastPageKey = "AOMLastPage"
    static var persistsLastPage: Bool { !PresetManager.isUIPreview && !PresetManager.isRunningTests }
    private static var restoredLastPage = false

    // 7.38: the shell, the page switch and the scene commands as typed
    // parts; as one chain the body took 0.46 s to type-check.
    var body: some View {
        shell
            .overlay {
                if showTutorial {
                    // Over the page, not in it: it takes the page's buttons by hand.
                    TutorialOverlayView(isPresented: $showTutorial).aomButtonDefaults()
                }
            }
            // Only an isolated preview shows it here; else the launcher opens.
            .overlay { if PresetManager.isUIPreview { AOMWindowPalette(appState: appState) } }
            // The master switch and the diagnostics drawer, for Controls › Pause
            // AOM and the Window menu (they left the sidebar footer in 3.3.3).
            .focusedSceneValue(\.aomShellCommands, shellCommands)
            .onAppear {
                restoreLastPage()
                if PresetManager.isUIPreview {
                    let args = ProcessInfo.processInfo.arguments
                    if args.contains("--aom-preview-welcome-access") || args.contains("--aom-preview-welcome-ready") {
                        showTutorial = true
                    }
                }
                // Isolated previews can open Settings for review (`--aom-preview-settings`),
                // once the main window is on screen — the way a person would.
                if PresetManager.isUIPreview, ProcessInfo.processInfo.arguments.contains("--aom-preview-settings") {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { openSettings() }
                }
            }
            // On the next turn, once the request is stored.
            .onReceive(appState.$showTutorialRequested.filter { $0 }.receive(on: DispatchQueue.main)) { _ in
                guard appState.showTutorialRequested else { return }
                showTutorial = true
                appState.showTutorialRequested = false
            }
    }

    private var shell: some View {
        AOMMainShell(appState: appState,
                     showingCommandPalette: Binding(get: { appState.showingCommandPalette }, set: { appState.showingCommandPalette = $0 }),
                     showLog: $showLog,
                     showTouchVisualizer: $showTouchVisualizer,
                     appearance: appearance) {
            // Pages are kept once visited; the host observes the selection,
            // so this window body does not re-render on a page change.
            AOMPageHost { [appState] tab in Self.page(tab, of: appState) }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var shellCommands: AOMShellCommandActions {
        AOMShellCommandActions(
            engineOn: shellModel.engineOn,
            toggleEngine: { appState.toggleGlobalEnabled() },
            showLog: showLog,
            setShowLog: { showLog = $0 },
            showTouchVisualizer: showTouchVisualizer,
            setShowTouchVisualizer: { showTouchVisualizer = $0 })
    }

    @ViewBuilder
    private static func page(_ tab: AOMMainTab, of appState: AppState) -> some View {
        switch tab {
        case .home: AOMHomeView(appState: appState)
        // 7.0: the two heaviest pages draw a skeleton first and build
        // on the next turn of the run loop, so the sidebar answers at once.
        case .gestures: AOMProgressiveHydration { AOMPageSkeleton() } content: { ModernGesturesWorkspace() }
        case .snapping: ModernWindowSnappingView()
        case .capture: CaptureStudioView()
        case .clipboard: ClipboardStudioView()
        case .audio: AOMProgressiveHydration { AOMPageSkeleton() } content: { AudioWorkspaceView() }
        case .tools: SystemToolsView()
        case .insights: StatisticsView(appState: appState)
        case .folderRules: FolderRulesPage()
        case .textActions: TextActionsPage()
        case .files: FilesPage()
        case .focus: FocusPage()
        case .menuBar: MenuBarControlPage()
        }
    }
}

private struct AOMWindowPalette: View {
    @ObservedObject var appState: AppState

    var body: some View {
        ZStack {
            if appState.showingCommandPalette {
                QuickCommandPalette(isPresented: $appState.showingCommandPalette)
                    .environmentObject(appState)
                    .transition(.opacity)
            }
        }
        .animation(AOMMotion.quick, value: appState.showingCommandPalette)
    }
}

extension MainWindow {
    /// Once per launch, and only if nothing else (a link, the menu bar) has
    /// picked a page yet.
    private func restoreLastPage() {
        guard Self.persistsLastPage, !Self.restoredLastPage else { return }
        Self.restoredLastPage = true
        guard appState.selectedMainTab == .home,
              let raw = UserDefaults.standard.string(forKey: Self.lastPageKey),
              let tab = AOMMainTab(rawValue: raw), tab != .home else { return }
        history.skipRecording(tab)
        appState.selectedMainTab = tab
    }
}

/// Keeps the main window's AppKit appearance in sync with the in-app
/// appearance choice. The window, title bar and toolbar are otherwise the
/// system's: SwiftUI owns the toolbar and the sidebar draws its own material.
struct AOMMainWindowChrome: NSViewRepresentable {
    var appearance: String

    private final class Probe: NSView {
        var appearanceChoice = "system"
        private var sizedForPreview = false
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { AppDelegate.mainWindowIsMade(window) }
            configure()
        }
        func configure() {
            guard let window else { return }
            let selected: NSAppearance? = appearanceChoice == "dark" ? NSAppearance(named: .darkAqua)
                : appearanceChoice == "light" ? NSAppearance(named: .aqua) : nil
            if window.appearance?.name != selected?.name { window.appearance = selected }
            // The titlebar, toolbar and window background stay the system's:
            // macOS 26 draws the toolbar as Liquid Glass with a scroll-edge
            // effect over the system canvas. Painting a custom background or
            // a transparent titlebar here hid both (3.0.x).
            if !sizedForPreview, let size = AOMMainWindowChrome.previewSize {
                sizedForPreview = true
                window.setFrame(NSRect(x: 0, y: 0, width: size.width, height: size.height), display: true)
                // 7.37 (D6): kept at that size on a smaller screen, and sized
                // again before a snapshot.
                AOMPreviewWindowFrame.adopt(window, size: size)
            }
        }
    }
    /// The isolated preview's window size. The last `--aom-preview-size`
    /// wins, so a size added after the kit's default 1320x820 (the 1000x680
    /// review) takes effect.
    static var previewSize: CGSize? {
        guard PresetManager.isUIPreview else { return nil }
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.lastIndex(of: "--aom-preview-size"), args.indices.contains(index + 1) else {
            return PresetManager.previewWindowSize
        }
        let parts = args[index + 1].split(separator: "x").compactMap { Double($0) }
        guard parts.count == 2, parts.allSatisfy({ $0 >= 400 && $0 <= 4000 }) else { return PresetManager.previewWindowSize }
        return CGSize(width: parts[0], height: parts[1])
    }

    func makeNSView(context: Context) -> NSView {
        let view = Probe(frame: .zero); view.appearanceChoice = appearance; return view
    }
    func updateNSView(_ view: NSView, context: Context) {
        guard let probe = view as? Probe else { return }
        probe.appearanceChoice = appearance; probe.configure()
    }
}
