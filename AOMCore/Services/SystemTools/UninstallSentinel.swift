import Foundation

/// 8.17 (utility spec v2, U06): Uninstall Sentinel. When an app lands in the
/// Trash from outside AOM (Finder, Launchpad, another tool), AOM can offer —
/// once, quietly — to review what that app left in ~/Library. This type holds
/// only the decisions: which Trash entries are new apps, whether one should be
/// offered, and the "Recently Trashed" record. It never moves a file; the
/// review it leads to starts with nothing checked.
///
/// After AppCleaner's SmartDelete (a login-item service that watches the Trash,
/// `PrefsController::smartDeleteService`, Ghidra id 34) and Pearcleaner's
/// Sentinel (R54), with Hazel's App Sweep (R38) for the review-first offer.
/// R54 also reports false positives from wide scans, so AOM reuses its own
/// uninstaller matcher (bundle-ID matches; name-only matches marked) and
/// checks nothing for you.
public enum UninstallSentinel {
    /// Off until the user turns it on (System Tools › Uninstall).
    public static let enabledKey = "AOMUninstallSentinelEnabled"
    public static let stateKey = "AOMUninstallSentinelState"
    /// One offer per app in this window.
    public static let repeatWindow: TimeInterval = 24 * 60 * 60
    /// An app AOM's own uninstaller moved is never offered again in this window.
    public static let ownUninstallWindow: TimeInterval = 24 * 60 * 60
    public static let recentLimit = 20
    /// How long a new bundle must keep the same size before it is read
    /// (a Finder move is instant; a copy from another volume is not).
    public static let settleDelay: TimeInterval = 0.8

    /// What happened to one trashed app, newest first in `State.recent`.
    public struct Offer: Codable, Equatable, Identifiable {
        public enum Outcome: String, Codable, Equatable {
            /// The card was shown and is waiting (or was closed with Not Now).
            case offered
            /// Review was opened.
            case reviewed
            case notNow
            /// The user chose Ignore <App>; that bundle ID is never offered again.
            case ignored
            /// Not offered: nothing of the app was left in ~/Library.
            case nothingLeft
            /// Not offered: the bundle's code signature could not be checked.
            case unsigned
        }

        public var id: String { bundleID + "|" + trashedPath }
        public let bundleID: String
        public let name: String
        public let trashedPath: String
        public let date: Date
        public var fileCount: Int
        public var bytes: Int64
        public var outcome: Outcome

        public init(bundleID: String, name: String, trashedPath: String, date: Date,
                    fileCount: Int, bytes: Int64, outcome: Outcome) {
            self.bundleID = bundleID; self.name = name; self.trashedPath = trashedPath; self.date = date
            self.fileCount = fileCount; self.bytes = bytes; self.outcome = outcome
        }

        /// "42 related files (83 MB)".
        public var summary: String {
            let files = fileCount == 1 ? "1 related file" : "\(fileCount) related files"
            return "\(files) (\(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)))"
        }
    }

    public struct State: Codable, Equatable {
        public var recent: [Offer] = []
        public var ignored: Set<String> = []
        public var lastOffered: [String: Date] = [:]
        public var uninstalledByAOM: [String: Date] = [:]

        public init() {}

        public static func load(_ defaults: UserDefaults = .standard) -> State {
            guard let data = defaults.data(forKey: stateKey),
                  let state = try? JSONDecoder().decode(State.self, from: data) else { return State() }
            return state
        }

        public func save(_ defaults: UserDefaults = .standard) {
            if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: stateKey) }
        }

        /// Keeps the newest `recentLimit` records and drops timestamps older
        /// than the windows they serve.
        public mutating func record(_ offer: Offer, now: Date = Date()) {
            recent.removeAll { $0.id == offer.id }
            recent.insert(offer, at: 0)
            if recent.count > recentLimit { recent.removeLast(recent.count - recentLimit) }
            if offer.outcome == .offered { lastOffered[offer.bundleID] = offer.date }
            lastOffered = lastOffered.filter { now.timeIntervalSince($0.value) < repeatWindow }
            uninstalledByAOM = uninstalledByAOM.filter { now.timeIntervalSince($0.value) < ownUninstallWindow }
        }

        public mutating func setOutcome(_ outcome: Offer.Outcome, for id: String) {
            guard let index = recent.firstIndex(where: { $0.id == id }) else { return }
            recent[index].outcome = outcome
            if outcome == .ignored { ignored.insert(recent[index].bundleID) }
        }
    }

    /// Why a trashed app is not offered (or nil: offer it).
    public enum Skip: Equatable {
        case notAnApp, systemApp, isAOM, ignored, offeredRecently, uninstalledByAOM
    }

    /// Paths of `.app` bundles in `current` that were not in `known`.
    /// Only top-level entries count; the Trash renames a clash ("Foo 2.app").
    public static func newApps(known: Set<String>, current: [String]) -> [String] {
        current.filter { $0.lowercased().hasSuffix(".app") && !known.contains($0) }.sorted()
    }

    public static func skipReason(bundleID: String?, path: String, state: State, now: Date = Date(),
                                  ownBundlePrefix: String = AOMApp.bundleID) -> Skip? {
        guard let bundleID, !bundleID.isEmpty else { return .notAnApp }
        if path.hasPrefix("/System/") || bundleID.hasPrefix("com.apple.") { return .systemApp }
        if bundleID.hasPrefix(ownBundlePrefix) { return .isAOM }
        if state.ignored.contains(bundleID) { return .ignored }
        if let date = state.uninstalledByAOM[bundleID], now.timeIntervalSince(date) < ownUninstallWindow { return .uninstalledByAOM }
        if let date = state.lastOffered[bundleID], now.timeIntervalSince(date) < repeatWindow { return .offeredRecently }
        return nil
    }

    /// The card's question and its line under it.
    public static func question(for offer: Offer) -> (title: String, detail: String) {
        ("\(offer.name) moved to the Trash",
         "It left \(offer.summary) in your Library. Review them? Nothing moves until you check items and choose Move to Trash.")
    }

    /// Where the Trash watcher stands, said on the Uninstall tile's menu.
    public enum WatchStatus: Equatable {
        case off
        case watching
        /// macOS keeps ~/.Trash private without Full Disk Access.
        case trashUnreadable
        /// The folder could not be watched for another reason.
        case failed(String)

        public var line: String {
            switch self {
            case .off: return "Off. AOM doesn't look at the Trash."
            case .watching: return "On. AOM looks at your Trash when something is added to it."
            case .trashUnreadable:
                return "Can't read the Trash: macOS keeps it private until All of MacOS has Full Disk Access (System Settings › Privacy & Security)."
            case .failed(let reason): return "Not watching: \(reason)"
            }
        }
    }
}

// MARK: - The uninstaller's move

extension CleanupTools {
    /// 9.3.1: the app goes first, and its files only when it went. macOS
    /// refuses some apps (one from the App Store belongs to root), and their
    /// data went to the Trash all the same, with the app still there to open
    /// without it. When the app isn't among `items`, they are what was asked for.
    public static func moveToTrash(app: URL, andItsFiles items: [CleanupCandidate],
                                   move: ([CleanupCandidate]) -> TrashOutcome = { CleanupTools.moveToTrash($0) }) -> TrashOutcome {
        let place = app.standardizedFileURL.path
        guard let bundle = items.first(where: { $0.url.standardizedFileURL.path == place }) else { return move(items) }
        let files = items.filter { $0.id != bundle.id }
        var outcome = move([bundle])
        guard outcome.moved.contains(bundle.url) else {
            if !files.isEmpty {
                outcome.failures.append("its \(files.count == 1 ? "file in the Library stays" : "\(files.count) files in the Library stay") with it; move the app to the Trash in Finder, which can ask for a password")
            }
            return outcome
        }
        guard !files.isEmpty else { return outcome }
        let rest = move(files)
        outcome.moved += rest.moved
        outcome.trashed += rest.trashed
        outcome.freed += rest.freed
        outcome.failures += rest.failures
        return outcome
    }
}
