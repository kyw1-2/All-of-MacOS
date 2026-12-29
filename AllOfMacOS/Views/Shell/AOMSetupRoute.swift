import AOMCore
import Combine
import Foundation

/// Navigation only. A setup result must never execute a command or grant a permission.
enum AOMSetupRoute: String, CaseIterable, Identifiable, Hashable {
    case stats, panel, layout, weather, hotkeys, launcherShortcut, systemTools, displays, audio
    case clipboard, focus, automation, windowTiling, capture, files, textActions, folderRules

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

    /// `part`: the part of the Mac System Tools opens on.
    @MainActor func open(part: AOMMacPart? = nil) {
        if let menuPane {
            MenuBarNavigation.open(tab: menuPane)
            return
        }
        guard let page else {
            AOMSettingsLink.open(.shortcuts)
            return
        }
        guard let delegate = AppDelegate.current else { return }
        if page == .tools { AOMToolsDestination.shared.request(self, part: part) }
        delegate.showMainWindow(on: page)
    }
}

/// A cached page and a page created on first use both receive one request.
/// Published state survives the trip through the page host, unlike a notification.
@MainActor
final class AOMToolsDestination: ObservableObject {
    static let shared = AOMToolsDestination()
    struct Request: Equatable {
        let route: AOMSetupRoute
        var part: AOMMacPart?
    }
    @Published private(set) var pending: Request?

    func request(_ route: AOMSetupRoute, part: AOMMacPart? = nil) {
        guard route.page == .tools else { return }
        pending = Request(route: route, part: part)
    }

    func take() -> Request? {
        defer { pending = nil }
        return pending
    }
}
