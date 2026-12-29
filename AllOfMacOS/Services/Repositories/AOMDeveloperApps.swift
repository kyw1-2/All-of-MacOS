import AOMCore
import AppKit

/// 9.4: the terminals and editors a folder can be opened in, from Local
/// Servers and Repositories. The one used last is first the next time.
@MainActor
enum AOMDeveloperApps {
    enum Kind: String, CaseIterable {
        case terminal, editor

        /// In the order they are offered; Terminal is on every Mac.
        var bundleIDs: [String] {
            switch self {
            case .terminal: ["com.mitchellh.ghostty", "com.googlecode.iterm2", "dev.warp.Warp-Stable", "net.kovidgoyal.kitty",
                             "com.github.wez.wezterm", "org.alacritty", "com.apple.Terminal"]
            case .editor: ["com.todesktop.230313mzl4w4u92", "com.microsoft.VSCode", "dev.zed.Zed", "com.sublimetext.4",
                           "com.panic.Nova", "com.jetbrains.intellij", "com.jetbrains.WebStorm", "com.jetbrains.pycharm", "com.apple.dt.Xcode"]
            }
        }

        fileprivate var lastKey: String { "AOMDeveloperApps.last.\(rawValue)" }
        fileprivate var symbol: String { self == .terminal ? "terminal" : "chevron.left.forwardslash.chevron.right" }
    }

    struct App: Identifiable, Equatable {
        let id: String
        let name: String
        let url: URL
    }

    static func installed(_ kind: Kind) -> [App] {
        if PresetManager.isUIPreview {
            return [kind == .terminal ? App(id: "com.apple.Terminal", name: "Terminal", url: URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app"))
                                      : App(id: "com.microsoft.VSCode", name: "Visual Studio Code", url: URL(fileURLWithPath: "/Applications/Visual Studio Code.app"))]
        }
        let found = kind.bundleIDs.compactMap { id -> App? in
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
            return App(id: id, name: FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: ""), url: url)
        }
        return ordered(found, last: UserDefaults.standard.string(forKey: kind.lastKey))
    }

    /// Pure.
    nonisolated static func ordered(_ apps: [App], last: String?) -> [App] {
        apps.filter { $0.id == last } + apps.filter { $0.id != last }
    }

    static func open(_ folder: String, with app: App, as kind: Kind) {
        UserDefaults.standard.set(app.id, forKey: kind.lastKey)
        let url = URL(fileURLWithPath: folder, isDirectory: true)
        guard FileManager.default.fileExists(atPath: folder) else {
            GestureHUD.shared.show(title: "Folder Not Found", detail: (folder as NSString).abbreviatingWithTildeInPath, kind: .failure)
            return
        }
        NSWorkspace.shared.open([url], withApplicationAt: app.url, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            guard let error else { return }
            DispatchQueue.main.async { GestureHUD.shared.show(title: "Couldn’t Open \(app.name)", detail: error.localizedDescription, kind: .failure) }
        }
    }

    /// "Open in Ghostty", "Open in Cursor", the others behind them, Finder.
    static func actions(for folder: String) -> [AOMBarAction] {
        Kind.allCases.flatMap { kind -> [AOMBarAction] in
            let apps = installed(kind)
            guard let first = apps.first else { return [] }
            let line = AOMBarAction.choice("Open in \(first.name)", id: "open.\(kind.rawValue)", symbol: kind.symbol) { open(folder, with: first, as: kind) }
            guard apps.count > 1 else { return [line] }
            var others = AOMBarAction.choice(kind == .terminal ? "Other Terminal" : "Other Editor", id: "other.\(kind.rawValue)", symbol: "ellipsis") {}
            others.choices = apps.dropFirst().map { app in
                .choice(app.name, id: app.id, image: AOMIconCache.app(app.id)) { open(folder, with: app, as: kind) }
            }
            return [line, others]
        } + [AOMBarAction(.showInFinder) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: folder)]) }]
    }
}
