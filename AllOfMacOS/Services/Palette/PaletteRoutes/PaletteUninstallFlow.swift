import AOMCore
import AppKit
import CoreAudio
import Combine
import Darwin

// 7.27: split out of PaletteRoutes.swift (one type per file).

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
    /// 7.43.1 ("Enter, Enter and it's gone"): Return on Move to Trash
    /// before the check and the scan end moves the app when they do.
    @Published private(set) var trashWhenReady = false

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
        trashWhenReady = false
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
        if let other = running.first(where: { $0.bundleURL.map(PaletteAppControl.installedKey) != target }) {
            let place = other.bundleURL.map { ($0.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath } ?? "another folder"
            phase = .failed(title: "Another Copy Is Running",
                            detail: "\(identity.name) from \(place) is open and shares this app's data. Quit that copy first. Nothing was moved.")
            return
        }
        phase = .needsQuit(running.first?.localizedName ?? identity.name)
    }

    /// The normal quit (the app can still ask to save), then the scan.
    func quitAndReview() {
        guard case .needsQuit(let shown) = phase, let bundleID else { return }
        let target = PaletteAppControl.installedKey(app)
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .filter { !$0.isTerminated && $0.bundleURL.map(PaletteAppControl.installedKey) == target }
        running.forEach { $0.terminate() }
        phase = .quitting(shown)
        let ticket = generation
        waitForQuit(running, name: shown, ticket: ticket, triesLeft: 20)
    }

    private func waitForQuit(_ apps: [NSRunningApplication], name: String, ticket: Int, triesLeft: Int) {
        guard ticket == generation else { return }
        if apps.allSatisfy(\.isTerminated) { scan(); return }
        guard triesLeft > 0 else {
            trashWhenReady = false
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
                    if self.trashWhenReady {
                        self.trashWhenReady = false
                        self.trash()
                    }
                case .failure(let error):
                    self.trashWhenReady = false
                    self.phase = .failed(title: "Can't Review \(self.name)", detail: error.localizedDescription)
                }
            }
        }
    }

    /// 7.43.1: the launcher's one Return — the app and its ticked leftovers
    /// go to the Trash now, or as soon as the check and the scan end (an
    /// open app is asked to quit the normal way first). Finder's Put Back
    /// restores everything, so there is no second question.
    func trashNowOrWhenReady() {
        switch Self.trashStep(phase) {
        case .now: trash()
        case .whenReady: trashWhenReady = true
        case .quitThenTrash: trashWhenReady = true; quitAndReview()
        case .nothing: break
        }
    }

    enum TrashStep: Equatable { case now, whenReady, quitThenTrash, nothing }

    /// Pure: what Return on Move to Trash does in each phase.
    nonisolated static func trashStep(_ phase: Phase) -> TrashStep {
        switch phase {
        case .review: return .now
        case .checking, .scanning, .quitting: return .whenReady
        case .needsQuit: return .quitThenTrash
        case .moving, .done, .failed: return .nothing
        }
    }

    func toggle(_ id: String) {
        guard phase == .review else { return }
        if selected.contains(id) { selected.remove(id) } else { selected.insert(id) }
    }

    func selectAll() { if phase == .review { selected = Set(candidates.map(\.id)) } }
    func selectNone() { if phase == .review { selected = [] } }

    /// Moves the ticked items to the Trash once: the app is checked again
    /// (same bundle ID, not running) right before anything moves.
    func trash() {
        guard phase == .review, let review else { return }
        let chosen = self.chosen
        guard !chosen.isEmpty else { return }
        phase = .moving
        let ticket = generation
        let app = self.app, name = self.name
        let includesApp = chosen.contains { $0.url == app }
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
                return CleanupTools.moveToTrash(chosen)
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
