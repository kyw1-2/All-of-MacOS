import AOMCore
import AppKit

/// 7.28 (DeepSeek roadmap-16 §2.3, Hookmark): two-way links between the
/// things you work on — a PDF, a mail message, a web page, a folder. "Link
/// Current Item" marks the item in front; run it on a second item and the
/// two are linked both ways. "Show Linked Items" lists what the item in
/// front is linked to and opens any of them.
///
/// Items are read with the same resolver as "Copy Link to Current Item"
/// (PaletteLinkResolver). Files keep a bookmark as well as their path, so a
/// link survives a move or a rename. Stored in Application Support, JSON.
@MainActor
final class ItemLinks: ObservableObject {
    static let shared = ItemLinks()
    /// How long a marked item waits for its partner.
    static let markLifetime: TimeInterval = 180

    struct Item: Codable, Identifiable, Equatable {
        var id: UUID
        var title: String
        var url: String
        var bookmark: Data?
        var added: Date
    }

    struct Link: Codable, Equatable, Identifiable {
        var a: UUID
        var b: UUID
        var created: Date
        /// Not stored: two items are linked once.
        var id: String { a.uuidString + b.uuidString }
        func involves(_ id: UUID) -> Bool { a == id || b == id }
        func other(_ id: UUID) -> UUID? { a == id ? b : (b == id ? a : nil) }
    }

    struct Library: Codable, Equatable {
        var items: [Item] = []
        var links: [Link] = []
    }

    @Published private(set) var library = Library() { didSet { index = nil } }
    /// The items linked to each item, by `key`. Made when first asked for after
    /// the library changed.
    private var index: [String: [Item]]?
    @Published private(set) var marked: (item: Item, at: Date)?
    @Published private(set) var related: [Item] = []
    @Published private(set) var relatedTitle = ""
    /// The item the Linked Items window is about.
    private var relatedTo: URL?

    private let fileURL: URL
    private var blocked: String?
    var reportFailure: (String) -> Void = { detail in
        GestureHUD.shared.show(title: "Links Not Saved", detail: detail, icon: "link", kind: .failure)
    }

    init(fileURL: URL? = nil) {
        self.fileURL = fileURL ?? AOMSupportDirectory.file("Links/links.json")
        load()
    }

    // MARK: Pure

    /// The form two URLs are compared in: files by standardized path,
    /// web pages without their #fragment, everything else as written.
    nonisolated static func key(_ url: URL) -> String {
        if url.isFileURL { return "file://" + url.standardizedFileURL.resolvingSymlinksInPath().path }
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url.absoluteString }
        if parts.scheme == "http" || parts.scheme == "https" {
            parts.fragment = nil
            parts.host = parts.host?.lowercased()
        }
        return parts.string ?? url.absoluteString
    }

    /// Adds `a`—`b` unless they are the same item or already linked.
    nonisolated static func linking(_ library: Library, _ a: Item, _ b: Item, now: Date = Date()) -> Library {
        var result = library
        var ids: [UUID] = []
        for item in [a, b] {
            if let existing = result.items.first(where: { key(string: $0.url) == key(string: item.url) }) {
                ids.append(existing.id)
            } else {
                result.items.append(item)
                ids.append(item.id)
            }
        }
        guard ids[0] != ids[1],
              !result.links.contains(where: { $0.involves(ids[0]) && $0.involves(ids[1]) }) else { return result }
        result.links.append(Link(a: ids[0], b: ids[1], created: now))
        return result
    }

    /// The items linked to the one at `url`, newest link first.
    /// 7.29 (DeepSeek D9): a file found under its stored path, or — moved or
    /// renamed since — through its bookmark (`resolve`, tried only for file
    /// items when no path matches).
    nonisolated static func related(to url: URL, in library: Library,
                                    resolve: (Item) -> URL? = { _ in nil }) -> [Item] {
        let target = key(url)
        let direct = library.items.first(where: { key(string: $0.url) == target })
        let moved = direct == nil && url.isFileURL
            ? library.items.first(where: { $0.bookmark != nil && resolve($0).map { key($0) } == target }) : nil
        guard let item = direct ?? moved else { return [] }
        return library.links.filter { $0.involves(item.id) }
            .sorted { $0.created > $1.created }
            .compactMap { link in link.other(item.id).flatMap { id in library.items.first { $0.id == id } } }
    }

    /// The same as `related(to:in:)` for every item at once.
    nonisolated static func index(_ library: Library) -> [String: [Item]] {
        let items = Dictionary(library.items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var linked: [UUID: [Item]] = [:]
        for link in library.links.sorted(by: { $0.created > $1.created }) {
            for id in Set([link.a, link.b]) {
                if let other = link.other(id).flatMap({ items[$0] }) { linked[id, default: []].append(other) }
            }
        }
        return Dictionary(library.items.compactMap { item in linked[item.id].map { (key(string: item.url), $0) } },
                          uniquingKeysWith: { first, _ in first })
    }

    /// What a row marks and its menu lists. 9.2 (re-review 10-41): every row
    /// followed the links of each item's path, twice, each time it was drawn.
    func linked(to url: URL) -> [Item] {
        guard !library.links.isEmpty else { return [] }
        let index = self.index ?? Self.index(library)
        self.index = index
        return index[Self.key(url)] ?? []
    }

    /// Removes the link and any item no longer linked to anything.
    nonisolated static func unlinking(_ library: Library, _ a: UUID, _ b: UUID) -> Library {
        var result = library
        result.links.removeAll { $0.involves(a) && $0.involves(b) }
        let used = Set(result.links.flatMap { [$0.a, $0.b] })
        result.items.removeAll { !used.contains($0.id) }
        return result
    }

    nonisolated static func key(string: String) -> String { URL(string: string).map { key($0) } ?? string }

    // MARK: Commands

    /// Marks the item in front, or links it to the item marked before.
    func linkCurrentItem() {
        Task {
            guard let item = await Self.currentItem() else { return }
            if let marked, Date().timeIntervalSince(marked.at) < Self.markLifetime,
               Self.key(string: marked.item.url) != Self.key(string: item.url) {
                guard save(Self.linking(library, marked.item, item)) else { return }
                self.marked = nil
                refreshRelated()
                GestureHUD.shared.show(title: "Linked", detail: "\(marked.item.title) ↔ \(item.title)", icon: "link")
            } else {
                marked = (item, Date())
                GestureHUD.shared.show(title: "Marked \(item.title)",
                                       detail: "Go to the other item and run Link Current Item again.", icon: "link.badge.plus")
            }
        }
    }

    /// 7.31 (7.28 §6a): the link a note or a document can hold to come back
    /// to an item and what it is linked to — `aom://link?id=<uuid>`.
    nonisolated static func deepLink(for id: UUID) -> String { "aom://link?id=\(id.uuidString)" }

    /// Opens the Linked Items window for one saved item (from its deep link).
    func showRelated(to id: UUID) {
        guard let item = item(id), let url = URL(string: item.url) else {
            GestureHUD.shared.show(title: "Link not found", detail: "That item isn't in Linked Items any more.", icon: "link")
            return
        }
        follow(url, title: item.title)
        AOMFileToolsLauncher.linkedItems()
    }

    /// Opens the Linked Items window for a file (a Files row's menu).
    func showRelated(toFile url: URL) {
        follow(url, title: url.lastPathComponent)
        AOMFileToolsLauncher.linkedItems()
    }

    /// Opens the Linked Items window for the item in front.
    func showRelatedToCurrentItem() {
        Task {
            guard let item = await Self.currentItem(), let url = URL(string: item.url) else { return }
            follow(url, title: item.title)
            AOMFileToolsLauncher.linkedItems()
        }
    }

    /// What the window lists: the items linked to the one at `url`.
    func follow(_ url: URL, title: String) {
        relatedTo = url
        relatedTitle = title
        refreshRelated()
    }

    /// 9.3.1: looked up again when the links change. A link made or removed
    /// while the window was open left it as it was, or took away an item that
    /// was still linked.
    private func refreshRelated() {
        guard let relatedTo else { return }
        related = Self.related(to: relatedTo, in: library) { Self.resolveBookmark($0) }
    }

    func open(_ item: Item) {
        if let bookmark = item.bookmark {
            var stale = false
            if let url = try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI], relativeTo: nil, bookmarkDataIsStale: &stale) {
                NSWorkspace.shared.open(url)
                if stale || url.absoluteString != item.url { refresh(item, to: url) }
                return
            }
        }
        guard let url = URL(string: item.url) else { return }
        if url.isFileURL, !FileManager.default.fileExists(atPath: url.path) {
            GestureHUD.shared.show(title: "Item Not Found", detail: "\(item.title) was moved or deleted.", icon: "questionmark.folder")
            return
        }
        NSWorkspace.shared.open(url)
    }

    nonisolated static func resolveBookmark(_ item: Item) -> URL? {
        guard let bookmark = item.bookmark else { return nil }
        var stale = false
        return try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting], relativeTo: nil,
                        bookmarkDataIsStale: &stale)
    }

    func unlink(_ a: UUID, _ b: UUID) {
        if save(Self.unlinking(library, a, b)) { refreshRelated() }
    }

    func item(_ id: UUID) -> Item? { library.items.first { $0.id == id } }

    func follow(_ moves: [FilesTransfer.Move]) {
        func destination(_ url: URL) -> URL {
            moves.reduce(url) { $1.destination(for: $0) ?? $0 }
        }
        func moved(_ item: Item) -> Item {
            guard let url = URL(string: item.url), url.isFileURL else { return item }
            let next = destination(url)
            guard next.path != url.path else { return item }
            var result = item
            result.url = next.absoluteString
            if result.title == url.lastPathComponent { result.title = next.lastPathComponent }
            result.bookmark = try? next.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
            return result
        }
        if let marked { self.marked = (moved(marked.item), marked.at) }
        var next = library
        next.items = library.items.map(moved)
        if next != library, !save(next) { return }
        if let relatedTo, relatedTo.isFileURL {
            let target = destination(relatedTo)
            if relatedTitle == relatedTo.lastPathComponent { relatedTitle = target.lastPathComponent }
            self.relatedTo = target
        }
        refreshRelated()
    }

    private func refresh(_ item: Item, to url: URL) {
        guard let index = library.items.firstIndex(where: { $0.id == item.id }) else { return }
        var next = library
        next.items[index].url = url.absoluteString
        do { next.items[index].bookmark = try url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) }
        catch { reportFailure(error.localizedDescription); return }
        guard save(next) else { return }
        if let relatedTo, Self.key(relatedTo) == Self.key(string: item.url) { self.relatedTo = url }
        refreshRelated()
    }

    /// The front app's current item, as "Copy Link to Current Item" reads it.
    private static func currentItem() async -> Item? {
        let own = ProcessInfo.processInfo.processIdentifier
        let front = NSWorkspace.shared.frontmostApplication
        // 9.3.1: the button in the Linked Items window has AOM in front, and
        // always said to switch to the app with the item. It means the app
        // that was in front before.
        guard let app = front?.processIdentifier == own ? AppActivationHistory.shared.previousApp() : front,
              app.processIdentifier != own else {
            GestureHUD.shared.show(title: "No Item in Front", detail: "Switch to the app with the item first.", icon: "link")
            return nil
        }
        let outcome = await PaletteLinkResolver.resolve(pid: app.processIdentifier, bundleID: app.bundleIdentifier,
                                                        appName: app.localizedName ?? "App", appURL: app.bundleURL)
        guard let link = outcome.links.first else {
            GestureHUD.shared.show(title: "Nothing to Link", detail: outcome.note ?? "The app has no current item.", icon: "link")
            return nil
        }
        let bookmark = link.url.isFileURL ? try? link.url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) : nil
        return Item(id: UUID(), title: link.title, url: link.url.absoluteString, bookmark: bookmark, added: Date())
    }

    // MARK: Persistence

    private func load() {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let loaded = AOMCheckedFile.load(fileURL, owner: "Linked Items") { try decoder.decode(Library.self, from: $0) }
        if let value = loaded.value { library = value }
        if let problem = loaded.problem("Linked Items"), problem.blocksSaving { blocked = problem.detail }
    }

    /// False, and said, when the links could not be written.
    @discardableResult
    private func save(_ next: Library) -> Bool {
        if let blocked { reportFailure(blocked); return false }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        do {
            try AOMAtomicFileStore.write(try encoder.encode(next), to: fileURL)
            library = next
            return true
        } catch {
            reportFailure(error.localizedDescription)
            return false
        }
    }
}
