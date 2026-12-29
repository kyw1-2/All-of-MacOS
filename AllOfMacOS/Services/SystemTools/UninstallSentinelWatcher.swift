import AOMCore
import AppKit
import Combine
import Security
import SwiftUI

/// 8.17 (utility spec v2, U06): Uninstall Sentinel. Off until turned on in
/// System Tools › Uninstall. While on, AOM watches ~/.Trash (one vnode
/// source, no polling) and, when an app lands there from outside AOM, asks
/// once on a floating card whether to review what it left in ~/Library.
/// Review opens the uninstaller's review with nothing checked. Nothing moves
/// unless the user checks rows and chooses Move to Trash there.
@MainActor
final class UninstallSentinelWatcher: ObservableObject {
    static let shared = UninstallSentinelWatcher()

    @Published private(set) var status: UninstallSentinel.WatchStatus = .off
    @Published private(set) var state = UninstallSentinel.State.load()

    private var source: DispatchSourceFileSystemObject?
    private var known: Set<String> = []
    private var settle: DispatchWorkItem?
    private var queue: [UninstallSentinel.Offer] = []
    private var shown: UninstallSentinel.Offer?
    private var panel: FolderRulesFloatingPanel?
    private let work = DispatchQueue(label: "com.kyw.allofmacos.uninstall-sentinel", qos: .utility)

    static var trashFolder: URL {
        FileManager.default.urls(for: .trashDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash", isDirectory: true)
    }

    var isEnabled: Bool { UserDefaults.standard.bool(forKey: UninstallSentinel.enabledKey) }

    func setEnabled(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: UninstallSentinel.enabledKey)
        refresh()
    }

    /// Starts or stops the watcher to match the setting. When off, no file
    /// descriptor is open and nothing runs.
    func refresh() {
        guard isEnabled, !PresetManager.isUIPreview, !AOMSupportDirectory.isRunningTests else { stop(); status = .off; return }
        guard source == nil else { return }
        start()
    }

    func noteUninstalledByAOM(_ bundleID: String) {
        state.uninstalledByAOM[bundleID] = Date()
        state.save()
    }

    // MARK: - Watching

    private func start() {
        let folder = Self.trashFolder
        guard let names = Self.listing(folder) else {
            status = .trashUnreadable
            return
        }
        known = Set(names)
        let fd = open(folder.path, O_EVTONLY)
        guard fd >= 0 else {
            status = errno == EPERM || errno == EACCES ? .trashUnreadable
                : .failed("the Trash folder couldn't be opened (error \(errno)).")
            return
        }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete],
                                                               queue: .main)
        source.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.trashChanged() } }
        source.setCancelHandler { close(fd) }
        source.resume()
        self.source = source
        status = .watching
    }

    private func stop() {
        settle?.cancel()
        settle = nil
        source?.cancel()
        source = nil
        known = []
    }

    /// nil when macOS keeps the folder private (no Full Disk Access).
    nonisolated static func listing(_ folder: URL) -> [String]? {
        try? FileManager.default.contentsOfDirectory(atPath: folder.path)
    }

    /// Events come in bursts while Finder moves a bundle; look once it settles.
    private func trashChanged() {
        settle?.cancel()
        let item = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.look() } }
        settle = item
        DispatchQueue.main.asyncAfter(deadline: .now() + UninstallSentinel.settleDelay, execute: item)
    }

    private func look() {
        let folder = Self.trashFolder
        guard let names = Self.listing(folder) else { status = .trashUnreadable; return }
        // 9.3.1: readable again (Full Disk Access came back), and said so.
        if status != .watching { status = .watching }
        let fresh = UninstallSentinel.newApps(known: known, current: names)
        known = Set(names)
        for name in fresh { examine(folder.appendingPathComponent(name, isDirectory: true)) }
    }

    /// Reads the bundle, checks it and counts its leftovers off the main thread.
    private func examine(_ app: URL) {
        let bundleID = Bundle(url: app)?.bundleIdentifier
        if let skip = UninstallSentinel.skipReason(bundleID: bundleID, path: app.path, state: state) {
            AOMApp.log("UninstallSentinel").info("Not offered (\(String(describing: skip), privacy: .public))")
            return
        }
        guard let bundleID else { return }
        let library = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library", isDirectory: true)
        work.async {
            let name = (try? CleanupTools.uninstallIdentity(for: app).name) ?? app.deletingPathExtension().lastPathComponent
            let scan = CleanupTools.leftoverScan(bundleID: bundleID, appName: name, library: library)
            let bytes = scan.matches.reduce(Int64(0)) { $0 + $1.candidate.size }
            // 9.2 (re-review 11-26): checking the signature reads the whole
            // app, gigabytes for some; not for one that left nothing.
            let outcome: UninstallSentinel.Offer.Outcome = scan.matches.isEmpty ? .nothingLeft : Self.signatureIsValid(app) ? .offered : .unsigned
            let offer = UninstallSentinel.Offer(bundleID: bundleID, name: name, trashedPath: app.path, date: Date(),
                                                fileCount: scan.matches.count, bytes: bytes, outcome: outcome)
            DispatchQueue.main.async { MainActor.assumeIsolated { self.offer(offer) } }
        }
    }

    /// A bundle whose code signature doesn't hold is recorded, never offered.
    nonisolated static func signatureIsValid(_ app: URL) -> Bool {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code else { return false }
        return SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSCheckAllArchitectures), nil) == errSecSuccess
    }

    private func offer(_ offer: UninstallSentinel.Offer) {
        // Checked again: the user may have ignored the app while it was scanned.
        guard UninstallSentinel.skipReason(bundleID: offer.bundleID, path: offer.trashedPath, state: state) == nil else { return }
        state.record(offer)
        state.save()
        guard offer.outcome == .offered else { return }
        queue.append(offer)
        showNext()
    }

    // MARK: - The card

    private func showNext() {
        guard shown == nil else { return }
        guard let next = queue.first else {
            if let panel { AOMHUDWindow.dismiss(panel) }
            // 9.3.1: the next card makes its own; this one was kept, with its
            // view, for an app somebody deletes in some weeks.
            panel = nil
            return
        }
        queue.removeFirst()
        shown = next
        let card = UninstallSentinelCard(offer: next) { [weak self] choice in self?.answer(next, choice) }
        let hosting = NSHostingView(rootView: AnyView(card))
        let size = hosting.fittingSize
        let panel = self.panel ?? FolderRulesFloatingPanel(size: size)
        panel.title = "Uninstall"
        self.panel = panel
        panel.contentView = hosting
        panel.setContentSize(size)
        if let screen = NSScreen.underPointer {
            let frame = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: frame.maxX - size.width - AOMSpace.x4, y: frame.maxY - size.height - AOMSpace.x4))
        }
        AOMHUDWindow.present(panel)
        let question = UninstallSentinel.question(for: next)
        NSAccessibility.post(element: panel, notification: .announcementRequested,
                             userInfo: [.announcement: question.title + ". " + question.detail,
                                        .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    enum Choice { case review, notNow, ignore }

    private func answer(_ offer: UninstallSentinel.Offer, _ choice: Choice) {
        switch choice {
        case .review:
            state.setOutcome(.reviewed, for: offer.id)
            review(offer)
        case .notNow: state.setOutcome(.notNow, for: offer.id)
        case .ignore: state.setOutcome(.ignored, for: offer.id)
        }
        state.save()
        shown = nil
        showNext()
    }

    /// Opens System Tools with the leftovers review, nothing checked.
    func review(_ offer: UninstallSentinel.Offer) {
        AppDelegate.current?.showMainWindow(on: .tools)
        SystemToolsRequests.shared.requestTrashedAppReview(offer)
    }

    /// Puts an ignored app back on the list it can be offered from.
    func unignore(_ bundleID: String) {
        state.ignored.remove(bundleID)
        state.save()
    }

    func clearRecent() {
        state.recent.removeAll()
        state.save()
    }
}

/// The quiet, one-at-a-time question. It never takes focus from the app in
/// front; closing it is Not Now.
struct UninstallSentinelCard: View {
    let offer: UninstallSentinel.Offer
    let choose: (UninstallSentinelWatcher.Choice) -> Void

    var body: some View {
        let question = UninstallSentinel.question(for: offer)
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            HStack(spacing: AOMSpace.x2) {
                Image(systemName: "trash")
                    .foregroundStyle(AOMColor.textSecondary)
                    .accessibilityHidden(true)
                Text("Uninstall").font(AOMFont.headline).foregroundStyle(AOMColor.text)
                Spacer(minLength: AOMSpace.x2)
                AOMIconButton("xmark", label: "Not Now") { choose(.notNow) }
            }
            Text(question.title)
                .aomText(AOMFont.headline, AOMColor.text)
                .fixedSize(horizontal: false, vertical: true)
            Text(question.detail)
                .aomText(AOMFont.callout, AOMColor.textGuide)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: AOMSpace.x2) {
                Button("Ignore \(offer.name)") { choose(.ignore) }
                    .help("Never offer this app's leftovers again. Turn it back on from System Tools › Uninstall.")
                Spacer(minLength: AOMSpace.x2)
                Button("Not Now") { choose(.notNow) }
                Button("Review…") { choose(.review) }
                    .aomPrimaryButton()
            }
        }
        .padding(AOMSpace.x4)
        .frame(width: 360)
        .aomFloatingSurface(.panel)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Uninstall: \(question.title)")
    }
}
