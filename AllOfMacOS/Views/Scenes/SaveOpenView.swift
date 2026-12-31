import AOMCore
import AppKit
import SwiftUI

/// 9.4 (Save What's Open): what was found, each with a check mark, and the
/// scene that is left when some are taken out.
@MainActor
final class SaveOpenModel: ObservableObject {
    struct Item: Identifiable, Equatable {
        enum Kind: Equatable { case app(String), page(String), folder, file(String), terminal(String) }
        let id: String
        let kind: Kind
        let title: String
        let detail: String
        /// For its icon.
        let bundleID: String
    }

    @Published var name = ""
    @Published private(set) var found: SceneReader.Found?
    @Published private(set) var items: [Item] = []
    @Published var left: Set<String> = []
    @Published private(set) var isReading = false

    init(_ found: SceneReader.Found? = nil) { if let found { take(found) } }

    func read() {
        guard !isReading else { return }
        isReading = true
        Task { [weak self] in
            let found = await SceneReader.read()
            self?.take(found)
            self?.isReading = false
        }
    }

    func take(_ found: SceneReader.Found) {
        self.found = found
        items = Self.items(found)
        left = left.intersection(items.map(\.id))
        if name.isEmpty { name = Self.name(found) }
    }

    /// Pure: "my-app" after the folder worked in, else the day.
    nonisolated static func name(_ found: SceneReader.Found, now: Date = Date()) -> String {
        if let folder = found.contents.terminals.first?.paths.first ?? found.contents.folders.first, folder != NSHomeDirectory() {
            return (folder as NSString).lastPathComponent
        }
        return "Open on " + now.formatted(.dateTime.month(.abbreviated).day())
    }

    /// Pure: 9.6.2: named by what they are. Numbered by place, a page that was
    /// taken out was in again once another came before it. The same page twice
    /// is two lines.
    nonisolated static func ids(_ list: [String], _ prefix: String) -> [String] {
        var seen: [String: Int] = [:]
        return list.map { item in
            let count = seen[item, default: 0]
            seen[item] = count + 1
            return "\(prefix).\(item)" + (count == 0 ? "" : "#\(count)")
        }
    }

    /// Pure: the list.
    nonisolated static func items(_ found: SceneReader.Found) -> [Item] {
        let contents = found.contents
        let windows = Dictionary(grouping: contents.windows, by: \.bundleID).mapValues(\.count)
        var items = found.apps.map { app -> Item in
            let count = windows[app.bundleID] ?? 0
            return Item(id: "app.\(app.bundleID)", kind: .app(app.bundleID), title: app.name,
                        detail: count == 0 ? "No window in reach" : count == 1 ? "1 window" : "\(count) windows", bundleID: app.bundleID)
        }
        for browser in contents.browsers {
            items += zip(ids(browser.tabs.map(\.url), "page.\(browser.bundleID)"), browser.tabs).map { id, tab in
                Item(id: id, kind: .page(browser.bundleID), title: tab.title,
                     detail: URL(string: tab.url)?.host ?? tab.url, bundleID: browser.bundleID)
            }
        }
        func paths(_ list: [String], _ id: String, _ kind: Item.Kind, _ bundleID: String) -> [Item] {
            zip(ids(list, id), list).map { id, path in
                Item(id: id, kind: kind, title: (path as NSString).lastPathComponent,
                     detail: ((path as NSString).deletingLastPathComponent as NSString).abbreviatingWithTildeInPath, bundleID: bundleID)
            }
        }
        items += paths(contents.folders, "folder", .folder, FilesFinder.bundleID)
        for files in contents.documents { items += paths(files.paths, "file.\(files.bundleID)", .file(files.bundleID), files.bundleID) }
        for folders in contents.terminals { items += paths(folders.paths, "terminal.\(folders.bundleID)", .terminal(folders.bundleID), folders.bundleID) }
        return items
    }

    /// Pure: the scene of what is still checked. Without an app its pages,
    /// files and windows are left out too.
    nonisolated static func scene(_ found: SceneReader.Found, name: String, left: Set<String>) -> SceneProfile {
        var scene = SceneProfile(name: name.trimmingCharacters(in: .whitespacesAndNewlines))
        scene.launchApps = found.apps.filter { !left.contains("app.\($0.bundleID)") }
        let known = Set(found.apps.map(\.bundleID)), kept = Set(scene.launchApps.map(\.bundleID))
        func isIn(_ bundleID: String) -> Bool { kept.contains(bundleID) || !known.contains(bundleID) }
        func paths(_ list: [String], _ id: String) -> [String] { zip(ids(list, id), list).filter { !left.contains($0.0) }.map(\.1) }
        var contents = SceneContents()
        /// The titles of the pages that were taken out.
        var hidden: [String: [String]] = [:]
        contents.browsers = found.contents.browsers.filter { isIn($0.bundleID) }.compactMap { browser in
            var browser = browser
            browser.tabs = zip(ids(browser.tabs.map(\.url), "page.\(browser.bundleID)"), browser.tabs).filter { id, tab in
                guard left.contains(id) else { return true }
                hidden[browser.bundleID, default: []].append(tab.title)
                return false
            }.map(\.1)
            return browser.tabs.isEmpty ? nil : browser
        }
        contents.folders = paths(found.contents.folders, "folder")
        contents.documents = found.contents.documents.filter { isIn($0.bundleID) }.map { .init(bundleID: $0.bundleID, name: $0.name, paths: paths($0.paths, "file.\($0.bundleID)")) }.filter { !$0.paths.isEmpty }
        contents.terminals = found.contents.terminals.filter { isIn($0.bundleID) }.map { .init(bundleID: $0.bundleID, name: $0.name, paths: paths($0.paths, "terminal.\($0.bundleID)")) }.filter { !$0.paths.isEmpty }
        contents.windows = found.contents.windows.filter { window in
            window.bundleID == FilesFinder.bundleID ? !contents.folders.isEmpty : isIn(window.bundleID)
        }.map { window in
            // A browser's window has its page's name: it isn't kept either.
            guard let titles = hidden[window.bundleID], titles.contains(where: { !$0.isEmpty && window.title.contains($0) }) else { return window }
            var window = window
            window.title = ""
            return window
        }
        scene.contents = contents.isEmpty ? nil : contents
        return scene
    }

    var scene: SceneProfile? { found.map { Self.scene($0, name: name, left: left) } }

    func isOff(_ item: Item) -> Bool {
        if left.contains(item.id) { return true }
        switch item.kind {
        case .page(let app), .file(let app), .terminal(let app): return left.contains("app.\(app)")
        case .app, .folder: return false
        }
    }

    func toggle(_ item: Item) { if left.contains(item.id) { left.remove(item.id) } else { left.insert(item.id) } }
}

struct SaveOpenView: View {
    static let window = "save-open"

    @ObservedObject var model: SaveOpenModel
    var store: SceneStore = .shared
    let close: @MainActor () -> Void
    @FocusState private var nameFocused: Bool

    /// The window says its own name; this says what it found.
    private var focus: String? {
        guard model.found != nil else { return nil }
        let count = model.items.filter { !model.isOff($0) }.count
        return count == 1 ? "1 thing to keep" : "\(count) things to keep"
    }

    var body: some View {
        AOMToolScaffold(focus: focus,
                        help: "Keeps this as a scene. Running it opens what isn’t open, puts the windows back and says for each step what it did. Safari doesn’t say which windows are private: take those pages out.",
                        helpTopic: "Save What’s Open", showsStatus: false) {
            TextField("Name", text: $model.name, prompt: Text("Name of the scene"))
                .textFieldStyle(.roundedBorder)
                .focused($nameFocused)
                .frame(maxWidth: 240)
            Spacer(minLength: AOMSpace.x2)
            Button("Read Again") { model.read() }.disabled(model.isReading)
            AOMSaveButton("Save Scene", missing: missing) { save() }
        } content: {
            if model.found == nil {
                ProgressView("Looking at what is open…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                list
            }
        }
        .frame(minWidth: 520, minHeight: 360)
        .onAppear { if model.found == nil { model.read() } }
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("save-open.list", ["items": model.items.count])
#endif
    }

    private var missing: [AOMSaveButton.Missing] {
        guard let scene = model.scene, !model.isReading else { return [.init(message: "Wait until everything is read.")] }
        return scene.problems.map { problem in .init(message: problem) { if model.name.aomIsBlank { nameFocused = true } } }
    }

    private func save() {
        guard let scene = model.scene, !model.isReading else { return }
        if let problem = store.save(scene) {
            GestureHUD.shared.show(title: "Scene Not Saved", detail: problem, kind: .failure)
            return
        }
        GestureHUD.shared.show(title: "Saved “\(scene.name)”", detail: "Run it from Window Tiling › Scenes or by its name in the launcher.")
        close()
    }

    private var list: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: AOMSpace.x4) {
                if let problems = model.found?.problems, !problems.isEmpty {
                    AOMNotice(.warning, problems.count == 1 ? "One thing couldn’t be read" : "\(problems.count) things couldn’t be read",
                              detail: problems.joined(separator: "\n")) {
                        Button("Open System Settings") { NSWorkspace.shared.open(FilesFinder.automationSettingsURL) }
                        Button("Read Again") { model.read() }
                    }
                }
                ForEach(groups, id: \.title) { group in
                    AOMSection(group.title, detail: "\(group.items.filter { !model.isOff($0) }.count) of \(group.items.count)") {
                        LazyVStack(spacing: 0) {
                            ForEach(group.items) { item in
                                if item.id != group.items.first?.id { AOMRowDivider() }
                                row(item)
                            }
                        }
                    }
                }
            }
        }
        .scrollIndicators(.aomQuiet)
    }

    private var groups: [(title: String, items: [SaveOpenModel.Item])] {
        func some(_ title: String, _ fits: (SaveOpenModel.Item.Kind) -> Bool) -> (title: String, items: [SaveOpenModel.Item]) {
            (title, model.items.filter { fits($0.kind) })
        }
        return [some("Apps and Windows") { if case .app = $0 { true } else { false } },
                some("Browser Tabs") { if case .page = $0 { true } else { false } },
                some("Finder Folders") { $0 == .folder },
                some("Documents") { if case .file = $0 { true } else { false } },
                some("Terminal Folders") { if case .terminal = $0 { true } else { false } }].filter { !$0.items.isEmpty }
    }

    private func row(_ item: SaveOpenModel.Item) -> some View {
        let isOff = model.isOff(item)
        return Toggle(isOn: Binding(get: { !isOff }, set: { _ in model.toggle(item) })) {
            HStack(spacing: AOMSpace.x2) {
                Group {
                    if let icon = AOMIconCache.app(item.bundleID) { Image(nsImage: icon).resizable() } else {
                        // The names stay in one line under each other.
                        Image(systemName: "app.dashed").foregroundStyle(AOMColor.textGuide)
                    }
                }
                .frame(width: 18, height: 18).accessibilityHidden(true)
                Text(item.title).aomText(AOMFont.body, isOff ? AOMColor.textGuide : AOMColor.text).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: AOMSpace.x2)
                Text(item.detail).aomText(AOMFont.callout, AOMColor.textGuide).lineLimit(1).truncationMode(.middle)
            }
        }
        .toggleStyle(.checkbox)
        // Its app is left out, and it with it.
        .disabled(isOff && !model.left.contains(item.id))
        .padding(.horizontal, AOMSpace.rowInset)
        .frame(maxWidth: .infinity, minHeight: AOMSize.rowSingle, alignment: .leading)
        .help(item.detail)
    }
}

extension AOMFileToolsLauncher {
    static func saveWhatsOpen() {
        AOMToolWindows.shared.show(SaveOpenView.window, title: "Save What’s Open", size: NSSize(width: 640, height: 600),
                                   minSize: NSSize(width: 520, height: 360), autosave: "AOMSaveOpenWindow") {
            SaveOpenView(model: SaveOpenModel()) { AOMToolWindows.shared.close(SaveOpenView.window) }
        }
    }
}
