import AOMCore
import AppKit
import CoreAudio
import Combine
import Darwin

/// Uninstall App's review inside the launcher: the same checks, scan and
/// default ticks as System Tools (`CleanupTools`), drawn in the panel.
@MainActor
final class PaletteUninstallFlow: ObservableObject {
    enum Phase: Equatable {
        case checking
        /// This copy is open; AOM asks it to quit the normal way first.
        case needsQuit(String)
        case quitting(String)
        case scanning
        case review
        case moving
        case done(CleanupTools.TrashOutcome)
        case failed(title: String, detail: String)
    }

    let app: URL
    let name: String
    @Published private(set) var phase: Phase = .checking
    @Published private(set) var review: CleanupTools.UninstallReview?
    @Published private(set) var selected: Set<String> = []
    /// ~/Library folders that exist but could not be read (6.8, Codex
    /// review): reported as "not checked", never as "nothing there".
    @Published private(set) var unreadable: [String] = []

    /// 6.8 (Codex review U2): the last result, kept outside the screen so a
    /// move that finishes after the panel closed is still shown — on the
    /// Uninstall App screen and in a HUD.
    struct Recent: Equatable {
        let app: URL
        let name: String
        let outcome: CleanupTools.TrashOutcome
        let date: Date
    }
    static private(set) var recent: Recent? {
        didSet { recentDidChange.send() }
    }
    /// The Uninstall App screen redraws when a result lands while it is open.
    static let recentDidChange = PassthroughSubject<Void, Never>()
    private var bundleID: String?
    private var generation = 0
    private let library: URL

    init(app: URL, library: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library")) {
        self.app = app
        self.name = app.deletingPathExtension().lastPathComponent
        self.library = library
    }

    var candidates: [CleanupCandidate] { review?.items ?? [] }
    var chosen: [CleanupCandidate] { candidates.filter { selected.contains($0.id) } }
    var selectedSize: Int64 { chosen.reduce(0) { $0 + $1.size } }

    func isNameOnly(_ candidate: CleanupCandidate) -> Bool { review?.nameOnly.contains(candidate.id) == true }

    /// Ends whatever is in flight: a late scan or quit check is dropped.
    func cancel() { generation &+= 1 }

    func start() {
        generation &+= 1
        phase = .checking
        let identity: (id: String, name: String)
        do { identity = try CleanupTools.uninstallIdentity(for: app) } catch {
            phase = .failed(title: "Can't Uninstall \(name)", detail: error.localizedDescription)
            return
        }
        bundleID = identity.id
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: identity.id).filter { !$0.isTerminated }
        guard !running.isEmpty else { scan(); return }
        let target = PaletteAppControl.installedKey(app)
        if let other = running.first(where: { Self.isOtherCopy(location: Self.location(of: $0), target: target) }) {
            let place = Self.location(of: other).map { (($0 as NSString).deletingLastPathComponent as NSString).abbreviatingWithTildeInPath } ?? "another folder"
            phase = .failed(title: "Another Copy Is Running",
                            detail: "\(identity.name) from \(place) is open and shares this app's data. Quit that copy first. Nothing was moved.")
            return
        }
        phase = .needsQuit(running.first?.localizedName ?? identity.name)
    }

    /// Where a running instance lives: its bundle, or the bundle around its
    /// executable when LaunchServices gives no bundle URL; nil when neither is known.
    static func location(of running: NSRunningApplication) -> String? {
        location(bundleURL: running.bundleURL, executableURL: running.executableURL)
    }

    /// Pure: `…/X.app/Contents/MacOS/X` → `…/X.app`.
    nonisolated static func location(bundleURL: URL?, executableURL: URL?) -> String? {
        if let bundleURL { return PaletteAppControl.installedKey(bundleURL) }
        guard let executableURL else { return nil }
        let bundle = executableURL.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        guard bundle.pathExtension == "app" else { return nil }
        return PaletteAppControl.installedKey(bundle)
    }

    /// Pure: a copy known to live somewhere else. An instance whose place
    /// can't be read is this app's own (same bundle id): it is asked to
    /// quit the normal way, never reported as a second copy "in another folder".
    nonisolated static func isOtherCopy(location: String?, target: String) -> Bool {
        guard let location else { return false }
        return location != target
    }

    /// The normal quit (the app can still ask to save), then the scan.
    func quitAndReview() {
        guard case .needsQuit(let shown) = phase, let bundleID else { return }
        let target = PaletteAppControl.installedKey(app)
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .filter { !$0.isTerminated && !Self.isOtherCopy(location: Self.location(of: $0), target: target) }
        running.forEach { $0.askToQuit() }
        phase = .quitting(shown)
        let ticket = generation
        waitForQuit(running, name: shown, ticket: ticket, triesLeft: 20)
    }

    private func waitForQuit(_ apps: [NSRunningApplication], name: String, ticket: Int, triesLeft: Int) {
        guard ticket == generation else { return }
        if apps.allSatisfy(\.isTerminated) { scan(); return }
        guard triesLeft > 0 else {
            phase = .failed(title: "\(name) Didn't Quit",
                            detail: "\(name) is still open. Answer its save dialog if it shows one, then try again. Nothing was moved.")
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.waitForQuit(apps, name: name, ticket: ticket, triesLeft: triesLeft - 1)
        }
    }

    private func scan() {
        phase = .scanning
        let ticket = generation
        let app = self.app, library = self.library
        Task.detached(priority: .userInitiated) {
            let result = Result { try CleanupTools.uninstallReview(for: app, library: library) }
            await MainActor.run { [weak self] in
                guard let self, ticket == self.generation else { return }
                switch result {
                case .success(let review):
                    self.unreadable = review.unreadable
                    self.review = review
                    self.selected = review.preselected
                    self.phase = .review
                case .failure(let error):
                    self.phase = .failed(title: "Can't Review \(self.name)", detail: error.localizedDescription)
                }
            }
        }
    }

    /// The exact targets shown for confirmation. Changing the ticked list,
    /// restarting the scan, or leaving the flow invalidates an old answer.
    struct TrashSelection: Equatable {
        let app: URL
        let items: [CleanupCandidate]
        let revision: Int

        var includesApp: Bool { items.contains { $0.url.standardizedFileURL == app.standardizedFileURL } }
        var leftovers: Int { items.count - (includesApp ? 1 : 0) }
        var totalSize: Int64 { items.reduce(0) { $0 + $1.size } }

        /// Pass only the frozen, reviewed targets to the move operation.
        func performIfCurrent(_ current: TrashSelection?, move: ([CleanupCandidate]) -> Void) {
            guard let current, self == current else { return }
            move(items)
        }
    }

    nonisolated static func trashSelection(phase: Phase, app: URL, chosen: [CleanupCandidate], revision: Int) -> TrashSelection? {
        guard phase == .review, !chosen.isEmpty else { return nil }
        return TrashSelection(app: app, items: chosen, revision: revision)
    }

    var trashSelection: TrashSelection? {
        Self.trashSelection(phase: phase, app: app, chosen: chosen, revision: generation)
    }

    func toggle(_ id: String) {
        guard phase == .review else { return }
        if selected.contains(id) { selected.remove(id) } else { selected.insert(id) }
    }

    func selectAll() { if phase == .review { selected = Set(candidates.map(\.id)) } }
    func selectNone() { if phase == .review { selected = [] } }

    func confirmTrash(_ selection: TrashSelection) {
        guard let review else { return }
        selection.performIfCurrent(trashSelection) { chosen in
            moveReviewedItems(chosen, review: review, includesApp: selection.includesApp)
        }
    }

    /// Moves the reviewed items once, checking the same app identity and
    /// whether it is running again right before anything moves.
    private func moveReviewedItems(_ chosen: [CleanupCandidate], review: CleanupTools.UninstallReview, includesApp: Bool) {
        phase = .moving
        let ticket = generation
        let app = self.app, name = self.name
        // 8.17 (U06): an app AOM itself removes is never offered again by the Trash watcher.
        if includesApp { UninstallSentinelWatcher.shared.noteUninstalledByAOM(review.bundleID) }
        Task.detached(priority: .userInitiated) {
            let result = Result { () throws -> CleanupTools.TrashOutcome in
                let isRunning: (String) -> Bool = {
                    NSRunningApplication.runningApplications(withBundleIdentifier: $0).contains { !$0.isTerminated }
                }
                if includesApp || FileManager.default.fileExists(atPath: app.path) {
                    _ = try CleanupTools.checkUninstallTarget(app, expectedID: review.bundleID, isRunning: isRunning)
                } else if isRunning(review.bundleID) {
                    // A retry after the app itself already went: its data
                    // still must not move while a copy of it runs.
                    throw CleanupTools.UninstallRefusal.running(name)
                }
                // 9.3.1: its data goes only once the app itself has gone. macOS
                // keeps an App Store app where it is, and lost it its data here.
                return CleanupTools.moveToTrash(app: app, andItsFiles: chosen)
            }
            // 7.37 (F3): a moved app leaves the launcher at once.
            let gone = !FileManager.default.fileExists(atPath: app.path)
            await MainActor.run { [weak self] in
                PaletteApplications.invalidate(removing: gone ? app : nil)
                switch result {
                case .success(let outcome):
                    PaletteUninstallFlow.recent = Recent(app: app, name: name, outcome: outcome, date: Date())
                    GestureLog.shared.logFromAnyThread("Uninstall \(name) from the launcher: \(outcome.summary)", level: .action)
                    guard let self, ticket == self.generation else {
                        // The screen closed meanwhile: the result still shows.
                        GestureHUD.shared.show(title: Self.title(for: outcome, app: app, name: name), detail: outcome.summary)
                        return
                    }
                    self.phase = .done(outcome)
                case .failure(let error):
                    guard let self, ticket == self.generation else {
                        GestureHUD.shared.show(title: "Nothing Was Moved", detail: error.localizedDescription)
                        return
                    }
                    self.phase = .failed(title: "Nothing Was Moved", detail: error.localizedDescription)
                }
            }
        }
    }

    /// Pure (Codex review U1): the result names the app only when the app
    /// itself was moved; leftovers alone keep the app installed.
    nonisolated static func title(for outcome: CleanupTools.TrashOutcome, app: URL, name: String) -> String {
        let appMoved = outcome.moved.contains { $0.standardizedFileURL == app.standardizedFileURL }
        let count = outcome.moved.count
        if outcome.moved.isEmpty { return "Nothing Was Moved" }
        if !outcome.failures.isEmpty { return "\(count) Moved, \(outcome.failures.count) Stayed" }
        if appMoved { return "\(name) Is in the Trash" }
        return "\(count) Leftover\(count == 1 ? "" : "s") in the Trash · \(name) Stays Installed"
    }

    /// The items that did not move and still exist, ticked for another try
    /// (Codex review U3). Items already moved are never moved twice.
    func retryFailed() {
        guard case .done(let outcome) = phase, let review else { return }
        let moved = Set(outcome.moved.map(\.standardizedFileURL))
        let remaining = chosen.filter { !moved.contains($0.url.standardizedFileURL) && FileManager.default.fileExists(atPath: $0.url.path) }
        guard !remaining.isEmpty else { return }
        generation &+= 1
        // The list itself shrinks to what is left: nothing already in the
        // Trash stays listed (unticked) as if it were still here.
        let ids = Set(remaining.map(\.id))
        self.review = CleanupTools.UninstallReview(bundleID: review.bundleID, items: remaining, preselected: ids,
                                                   nameOnly: review.nameOnly.intersection(ids), unreadable: review.unreadable)
        selected = ids
        phase = .review
    }

    var canRetry: Bool {
        guard case .done(let outcome) = phase else { return false }
        return !outcome.failures.isEmpty
    }
}
