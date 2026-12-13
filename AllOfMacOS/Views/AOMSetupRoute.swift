import AOMCore
import Combine
import Foundation

/// Navigation only. A setup result must never execute a command or grant a permission.
enum AOMSetupRoute: String, CaseIterable, Identifiable, Hashable {
    case stats, panel, layout, weather, hotkeys, launcherShortcut, systemTools, displays, audio
    case clipboard, focus, automation, windowTiling, capture, files, textActions, folderRules

    var id: String { rawValue }

    var menuPane: MenuBarSettingsTab? {
        switch self {
        case .stats: .stats
        case .panel: .aomMenu
        case .layout: .layout
        case .weather: .weather
        case .hotkeys: .hotkeys
        default: nil
        }
    }

    /// The shortcut recorder lives in a separate Settings window.
    var page: AOMMainTab? {
        switch self {
        case .launcherShortcut: nil
        case .stats, .panel, .layout, .weather, .hotkeys: .menuBar
        case .systemTools, .displays: .tools
        case .audio: .audio
        case .clipboard: .clipboard
        case .focus: .focus
        case .automation: .gestures
        case .windowTiling: .snapping
        case .capture: .capture
        case .files: .files
        case .textActions: .textActions
        case .folderRules: .folderRules
        }
    }

    @MainActor func open() {
        if let menuPane {
            MenuBarNavigation.open(tab: menuPane)
            return
        }
        guard let page else {
            AOMModuleSwitches.openSettings(.shortcuts)
            return
        }
        guard let delegate = AppDelegate.current else { return }
        if page == .tools { AOMToolsDestination.shared.request(self) }
        delegate.appState?.selectedMainTab = page
        delegate.showMainWindow()
    }
}

/// A cached page and a page created on first use both receive one request.
/// Published state survives the trip through the page host, unlike a notification.
@MainActor
final class AOMToolsDestination: ObservableObject {
    static let shared = AOMToolsDestination()
    @Published private(set) var pending: AOMSetupRoute?

    func request(_ route: AOMSetupRoute) {
        guard route.page == .tools else { return }
        pending = route
    }

    func take() -> AOMSetupRoute? {
        defer { pending = nil }
        return pending
    }
}
