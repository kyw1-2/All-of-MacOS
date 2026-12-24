import AOMCore
import AppKit
import UniformTypeIdentifiers

/// The lists people make on the Focus page, in one file
/// (Application Support/AllOfMacOS/Focus/lists.json). They are data, not
/// preferences: Reset Preferences keeps them.
struct FocusLists: Codable, Equatable {
    var version = 1
    var idleRules: [FocusIdleRule] = []

    init() {}

    /// 7.58: the session timer's `distractingApps` is no longer read.
    enum CodingKeys: String, CodingKey { case version, idleRules }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = (try? c.decodeIfPresent(Int.self, forKey: .version)) ?? 1
        // 9.3.1: a rule that can't be read is told, and the file kept, by
        // `loadChecked`. All of them were taken for none, and the next change
        // was saved over them.
        idleRules = try c.decodeIfPresent([FocusIdleRule].self, forKey: .idleRules) ?? []
    }
}

@MainActor
final class FocusListsStore: ObservableObject {
    static let fileName = "lists.json"

    @Published var lists: FocusLists {
        didSet {
            guard lists != oldValue else { return }
            if problem?.blocksSaving != true { FocusStorage.save(lists, named: Self.fileName, in: directory) }
            onChange?(oldValue, lists)
        }
    }
    let directory: URL
    /// Called after every change with the old and new lists.
    var onChange: ((FocusLists, FocusLists) -> Void)?
    /// lists.json couldn't be read (7.2.3, audit B08).
    let problem: FocusDataProblem?

    init(directory: URL) {
        self.directory = directory
        let loaded = FocusStorage.loadChecked(FocusLists.self, named: Self.fileName, in: directory)
        problem = loaded.problem("Your Focus app lists")
        lists = loaded.value ?? FocusLists()
    }

    // MARK: Idle rules

    @discardableResult
    func addIdleRule(for app: FocusAppRef) -> FocusIdleRule? {
        guard !FocusIdlePolicy.isProtected(app.bundleID),
              !lists.idleRules.contains(where: { $0.bundleID == app.bundleID }) else { return nil }
        let rule = FocusIdleRule(bundleID: app.bundleID, name: app.name)
        lists.idleRules.append(rule)
        return rule
    }

    func updateIdleRule(_ rule: FocusIdleRule) {
        guard let index = lists.idleRules.firstIndex(where: { $0.id == rule.id }) else { return }
        lists.idleRules[index] = rule
    }

    func removeIdleRule(_ id: UUID) {
        lists.idleRules.removeAll { $0.id == id }
    }

    func insertIdleRule(_ rule: FocusIdleRule, at index: Int) {
        guard !lists.idleRules.contains(where: { $0.id == rule.id }) else { return }
        lists.idleRules.insert(rule, at: min(max(0, index), lists.idleRules.count))
    }
}

/// App names and icons for bundle identifiers, from the running app or
/// Launch Services. Icons are cached; nothing is read off disk twice.
@MainActor
enum FocusAppCatalog {
    private static var icons: [String: NSImage] = [:]

    static func url(for bundleID: String) -> URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
    }

    static func icon(for bundleID: String) -> NSImage {
        if let cached = icons[bundleID] { return cached }
        let image: NSImage
        if let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first, let icon = running.icon {
            image = icon
        } else if let url = url(for: bundleID) {
            image = NSWorkspace.shared.icon(forFile: url.path)
        } else {
            image = NSWorkspace.shared.icon(for: .applicationBundle)
        }
        if icons.count >= 128 { icons.removeAll() } // 7.27: bounded
        icons[bundleID] = image
        return image
    }

    /// An app bundle chosen in an open panel.
    static func ref(forAppAt url: URL) -> FocusAppRef? {
        guard let bundle = Bundle(url: url), let id = bundle.bundleIdentifier else { return nil }
        let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? url.deletingPathExtension().lastPathComponent
        return FocusAppRef(bundleID: id, name: name)
    }
}
