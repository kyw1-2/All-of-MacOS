import AOMCore
import AppKit
import QuickLook
import Combine
import SwiftUI
import UniformTypeIdentifiers

/// What the disk says of the shelf's files. 9.2 (re-review 10-13): read away from
/// the main thread, when the shelf opens or changes and when the pointer comes
/// in. Each row the pointer passed had every file on the shelf asked about anew.
struct FilesShelfFacts: Equatable {
    struct File: Equatable {
        var exists = true
        var name: String
        var isFolder = false
    }

    private(set) var files: [String: File] = [:]

    /// What is known of `item`; until it was read, a file of its name that is there.
    subscript(_ item: FilesShelfItem) -> File {
        files[item.path] ?? File(name: (item.path as NSString).lastPathComponent)
    }

    /// From the cache once the file was read.
    func icon(_ item: FilesShelfItem) -> NSImage {
        files[item.path] == nil ? NSWorkspace.shared.icon(for: .data) : AOMIconCache.file(item.path)
    }

    static func read(_ paths: [String]) async -> FilesShelfFacts {
        var facts = FilesShelfFacts()
        for path in paths where !Task.isCancelled {
            let exists = FileManager.default.fileExists(atPath: path)
            let kind = exists ? try? URL(fileURLWithPath: path).resourceValues(forKeys: [.isDirectoryKey, .isPackageKey]) : nil
            if exists { _ = AOMIconCache.file(path) }
            facts.files[path] = File(exists: exists, name: FileManager.default.displayName(atPath: path),
                                     isFolder: kind?.isDirectory == true && kind?.isPackage != true)
        }
        return facts
    }
}

/// The Drop Shelf's transient state: selection, drop highlight, progress and
/// the last message (with Undo when the action can be undone).
@MainActor
final class FilesShelfViewModel: ObservableObject {
    struct Message: Equatable {
        var text: String
        var tone: AOMTone
        var undoTitle: String?
        var id = UUID()
    }

    @Published var selection: Set<UUID> = []
    /// 7.12 (NEW-1): each shelf keeps its own selection while another is shown.
    var selections: [UUID: Set<UUID>] = [:]
    /// The shelf `selection` belongs to.
    var selectionShelf: UUID?
    @Published var isTargeted = false
    @Published var progress: String?
    @Published var message: Message?
    @Published var quickLookURL: URL?
    var quickLookURLs: [URL] = []
    var undo: (() -> Void)?
    var cancelProgress: (() -> Void)?
    private var messageReset: DispatchWorkItem?
    @Published private(set) var facts = FilesShelfFacts()
    private var reading: Task<Void, Never>?

    func readFacts(of items: [FilesShelfItem]) {
        reading?.cancel()
        let paths = items.map(\.path)
        reading = Task(priority: .userInitiated) { [weak self] in
            let facts = await FilesShelfFacts.read(paths)
            guard let self, !Task.isCancelled, facts != self.facts else { return }
            self.facts = facts
        }
    }

    func show(_ text: String, tone: AOMTone = .success, undoTitle: String? = nil, undo: (() -> Void)? = nil) {
        messageReset?.cancel()
        let message = Message(text: text, tone: tone, undoTitle: undo == nil ? nil : (undoTitle ?? "Undo"))
        self.message = message
        self.undo = undo
        let seconds = undo != nil ? AOMMotion.undoToastSeconds : (tone == .danger ? 8 : AOMMotion.toastSeconds)
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                if self?.message?.id == message.id { self?.message = nil; self?.undo = nil }
            }
        }
        messageReset = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }
}

/// The Drop Shelf: a floating panel that holds files on their way somewhere
/// else. Shaking the pointer during a file drag, the hotkey, the status menu
/// and Workspace open it. It never takes focus when it appears; clicking an
/// item makes it key for Space (Quick Look), Delete and ⌘A.
@MainActor
final class FilesShelfPanelController: NSObject {
    static let shared = FilesShelfPanelController()

    static let width: CGFloat = 320
    /// 7.14 (Codex 7.13): every drop still receiving promised files. The
    /// status row sums them, so one drop timing out or finishing doesn't
    /// clear "Receiving…" while another is still coming in.
    private var receiving: [FilesReceiveBatch] = []

    /// 9.3.1: what else goes on, the newest last. The first of two copies to end,
    /// or a drop that had come in, took the status row away while another went
    /// on, and with it Cancel and the rule that a shelf at work stays.
    private var working: [(id: UUID, text: String, cancel: () -> Void)] = []

    private func begin(_ text: String, cancel: @escaping () -> Void) -> UUID {
        let id = UUID()
        working.append((id, text, cancel))
        showProgress()
        return id
    }

    private func end(_ id: UUID) {
        working.removeAll { $0.id == id }
        showProgress()
    }

    private func showProgress() {
        receiving.removeAll { $0.gaveUp || $0.finished >= $0.total }
        let total = receiving.reduce(0) { $0 + $1.total }
        let finished = receiving.reduce(0) { $0 + $1.finished }
        let receives: String? = receiving.isEmpty ? nil : total == 1 ? "Receiving…" : "Receiving \(finished) of \(total)…"
        model.cancelProgress = working.last?.cancel
        model.progress = working.last?.text ?? receives
    }

    /// One queue for promised files, a few at a time.
    private static let promiseQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.qualityOfService = .userInitiated
        queue.maxConcurrentOperationCount = 4
        return queue
    }()
    let store: FilesShelfStore
    let model = FilesShelfViewModel()
    private var panel: FilesShelfWindow?
    private var picks = AOMListSelection<UUID>()
    /// 7.37 (C3): this showing's place in AOMOverlayCoordinator.
    private var overlay = AOMOverlayCoordinator.Slot()
    /// 7.13 (GPT F17): each show or hide; a fade-out that finishes after the
    /// shelf was shown again must not take it off screen.
    private var presentation = 0
    private var compressHandle: FilesProcess.Handle?
    private var storeChanges: AnyCancellable?
    private var modelChanges: AnyCancellable?

    init(store: FilesShelfStore? = nil) {
        let store = store ?? .shared
        self.store = store
        super.init()
        storeChanges = store.$items
            .receive(on: DispatchQueue.main)
            .sink { [weak self] items in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.followActiveShelf()
                    let ids = Set(items.map(\.id))
                    if !self.model.selection.isSubset(of: ids) { self.model.selection.formIntersection(ids) }
                    if self.panel?.isVisible == true { self.model.readFacts(of: items) }
                    self.resize()
                    FilesModule.publishStatus()
                }
            }
        // The message row takes room only while it shows something.
        modelChanges = model.$message.map { $0 != nil }
            .combineLatest(model.$progress.map { $0 != nil })
            .removeDuplicates { $0 == $1 }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.resize() } }
    }

    /// 7.12 (preview only): three shelves, the pinned one with a missing file.
    static func previewSample() {
        guard PresetManager.isUIPreview else { return }
        let store = FilesShelfStore.shared
        let folder = FilesStorage.directory.appendingPathComponent("Sample", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        func file(_ name: String) -> URL {
            let url = folder.appendingPathComponent(name)
            if !FileManager.default.fileExists(atPath: url.path) { FileManager.default.createFile(atPath: url.path, contents: Data("AOM".utf8)) }
            return url
        }
        let talk = store.createShelf(named: "발표 준비")
        store.add([file("발표 슬라이드 v3.key"), file("데모 영상.mov")], to: talk.id)
        let submit = store.createShelf(named: "제출 자료")
        let missing = folder.appendingPathComponent("견적.pdf")
        store.add([file("제안서 최종.pdf"), file("첨부1 예산표.xlsx"), missing, file("회사 소개서.pdf")], to: submit.id)
        store.togglePinned(submit.id)
        shared.show(shelf: submit.id)
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { shared.compress() }
    }

    /// The active shelf changed: its own selection comes back (7.12, NEW-1).
    private func followActiveShelf() {
        let active = store.activeID
        guard model.selectionShelf != active else { return }
        if let previous = model.selectionShelf { model.selections[previous] = model.selection }
        model.selectionShelf = active
        model.selection = model.selections[active] ?? []
        model.quickLookURL = nil
    }

    /// Opens a shelf by id (the launcher's shelf rows).
    func show(shelf id: UUID) {
        store.activate(id)
        followActiveShelf()
        show()
    }

    func switchTo(_ id: UUID) {
        guard id != store.activeID else { return }
        store.activate(id)
        followActiveShelf()
    }

    func createShelf(named name: String) {
        if let previous = model.selectionShelf { model.selections[previous] = model.selection }
        let shelf = store.createShelf(named: name)
        model.selectionShelf = shelf.id
        model.selection = []
        model.show("Made the shelf “\(shelf.name)”")
    }

    /// Deletes a shelf. Received files only it names go to the Trash;
    /// files of yours stay where they are. Undo brings both back.
    func deleteShelf(_ id: UUID) {
        guard store.shelves.count > 1, let shelf = store.shelf(id),
              let review = reviewRemoval(shelf.items, shelfID: id, deletingShelf: true),
              store.shelf(id) == shelf else { return }
        let received = review.urls
        guard let entry = store.deleteShelf(id) else {
            model.show("The last shelf can't be deleted — Clear Shelf empties it", tone: .neutral)
            return
        }
        model.selections[id] = nil
        followActiveShelf()
        let text = received.isEmpty ? "Deleted “\(shelf.name)”"
            : "Deleted “\(shelf.name)” and moved \(Self.count(received.count)) AOM received to the Trash"
        guard !received.isEmpty else {
            model.show(text, undoTitle: "Undo") { [weak self] in self?.store.restoreShelf(entry); self?.followActiveShelf() }
            return
        }
        Task { [self] in
            let trash = await trashReceived(review)
            // 7.13 (GPT F18): the message counts what really went to the Trash.
            let shown = Self.trashSummary(trash.failures, moved: trash.trashed.count,
                                          success: "Deleted “\(shelf.name)” and moved \(Self.count(trash.trashed.count)) AOM received to the Trash")
            model.show(shown.text, tone: shown.tone, undoTitle: "Undo") { [weak self] in
                Task {
                    let back = await FilesFileActions.moveBack(trash.trashed)
                    guard let self else { return }
                    // 7.14 (Codex 7.13 S1): a file that couldn't go back (its old
                    // place is taken) is pointed at where it really is — the
                    // Trash — as Remove's Undo does; a row whose file is gone is dropped.
                    var restored = entry
                    let kept = Self.itemsToRestore(entry.shelf.items.enumerated().map { ($0.offset, $0.element) },
                                                   trashed: trash.trashed, putBack: back)
                    restored.shelf.items = kept.map(\.item)
                    self.store.restoreShelf(restored)
                    self.followActiveShelf()
                    let dropped = entry.shelf.items.count - kept.count
                    if let failure = back.failures.first {
                        let others = back.failures.count > 1 ? " (and \(back.failures.count - 1) more)" : ""
                        self.model.show("Restored “\(entry.shelf.name)”. “\(failure.url.lastPathComponent)”\(others) stayed in the Trash because \(failure.reason)"
                                        + (dropped > 0 ? "; \(Self.count(dropped)) no longer exist" : ""), tone: .danger)
                    } else if dropped > 0 {
                        self.model.show("Restored “\(entry.shelf.name)” without \(Self.count(dropped)) that no longer exist", tone: .neutral)
                    }
                }
            }
        }
    }

    /// "Also Add to": the selection (or the whole shelf) on another shelf too.
    func addSelection(to target: UUID) {
        let ids = model.selection.isEmpty ? Set(store.items.map(\.id)) : model.selection
        let added = store.copy(ids, to: target)
        guard let name = store.shelf(target)?.name, !added.isEmpty else { return }
        model.show("Added \(Self.count(added.count)) to “\(name)”")
    }

    /// Opens the shelf beside `point` (screen coordinates), or beside the
    /// pointer. It appears without taking focus.
    func show(at point: NSPoint? = nil) {
        // 7.0: one floating surface at a time.
        AOMOverlayCoordinator.shared.present(.dropShelf, dismiss: { [weak self] in
            self?.overlay.release()
            guard let panel = self?.panel, panel.isVisible else { return }
            panel.allowsKey = false
            panel.orderOut(nil)
            self?.takeContentAway()
        }) { [weak self] in self?.overlay.hold($0) }
        let panel = self.panel ?? makePanel()
        self.panel = panel
        putContent(in: panel)
        model.readFacts(of: store.items)
        let size = CGSize(width: Self.width, height: currentHeight)
        let origin = point ?? NSEvent.mouseLocation
        let frame = FilesScreenGeometry.frame(at: origin, size: size, visibleFrames: NSScreen.screens.map(\.visibleFrame))
        panel.setFrame(frame, display: true)
        presentation &+= 1
        if !panel.isVisible {
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { context in
                context.duration = AOMMotion.systemReduceMotion ? 0.08 : 0.16
                panel.animator().alphaValue = 1
            }
        } else {
            panel.orderFrontRegardless()
            // Shown again while it was fading out: back to full opacity.
            if panel.alphaValue < 1 {
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = AOMMotion.systemReduceMotion ? 0.04 : 0.1
                    panel.animator().alphaValue = 1
                }
            }
        }
        NSAccessibility.post(element: panel, notification: .created)
    }

    func hide() {
        guard let panel, panel.isVisible else { overlay.release(); return }
        panel.allowsKey = false
        presentation &+= 1
        let ticket = presentation
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = AOMMotion.systemReduceMotion ? 0.06 : 0.12
            panel.animator().alphaValue = 0
        }, completionHandler: {
            MainActor.assumeIsolated {
                guard FilesShelfPanelController.shared.presentation == ticket else { return }
                panel.orderOut(nil)
                FilesShelfPanelController.shared.takeContentAway()
                // 7.37 (C3): the showing ends after the fade (a reopen
                // during it keeps the showing).
                FilesShelfPanelController.shared.overlay.release()
            }
        })
    }

    /// The person clicked into the shelf: it becomes key (without
    /// activating AOM) so its keys work.
    func takeFocus() {
        guard let panel else { return }
        panel.allowsKey = true
        panel.makeKey()
    }

    static func height(count: Int, showsProgress: Bool, showsMessage: Bool) -> CGFloat {
        let list = count == 0 ? 132 : CGFloat(min(max(count, 2), 6)) * FilesShelfView.rowHeight + AOMSpace.x2
        return 48 + list + (showsProgress ? 40 : 0) + (showsMessage ? 40 : 0) + 52
    }

    private var currentHeight: CGFloat {
        Self.height(count: store.items.count, showsProgress: model.progress != nil, showsMessage: model.message != nil)
    }

    private func resize() {
        guard let panel else { return }
        var frame = panel.frame
        let height = currentHeight
        guard abs(frame.height - height) > 0.5 else { return }
        // Keep the top edge fixed unless growing there would hide the actions.
        frame.origin.y += frame.height - height
        frame.size.height = height
        if let visible = panel.screen?.visibleFrame {
            frame.size.height = min(frame.height, visible.height)
            frame.origin.y = max(visible.minY, min(frame.minY, visible.maxY - frame.height))
        }
        panel.setFrame(frame, display: true, animate: false)
    }

    private func makePanel() -> FilesShelfWindow {
        let panel = FilesShelfWindow(size: CGSize(width: Self.width, height: currentHeight), label: "Drop Shelf")
        panel.isMovableByWindowBackground = true
        panel.onEscape = { [weak self] in self?.hide() }
        panel.onKey = { [weak self] event in self?.handleKey(event) ?? false }
        let container = FilesShelfDropView()
        container.onTargeted = { [weak self] in self?.model.isTargeted = $0 }
        container.onDrop = { [weak self] urls, promises in self?.receive(urls: urls, promises: promises) ?? false }
        panel.contentView = container
        return panel
    }

    /// The shelf's view is there only while it shows (9.2): put away, it was
    /// drawn again at each change of the shelf.
    private weak var content: NSView?

    private func takeContentAway() {
        model.quickLookURL = nil
        // A file still being dragged out of the shelf comes from this view.
        guard NSEvent.pressedMouseButtons == 0 else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                MainActor.assumeIsolated {
                    if self?.panel?.isVisible == false { self?.takeContentAway() }
                }
            }
            return
        }
        content?.removeFromSuperview()
    }

    private func putContent(in panel: NSPanel) {
        guard content == nil, let container = panel.contentView else { return }
        let hosting = FilesHostingView(rootView: FilesShelfView(controller: self, store: store, model: model))
        content = hosting
        hosting.sizingOptions = []
        hosting.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(hosting)
        NSLayoutConstraint.activate([
            hosting.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            hosting.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            hosting.topAnchor.constraint(equalTo: container.topAnchor),
            hosting.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
    }

    // MARK: Drops

    /// Files keep their place: the shelf stores where they are. Promised
    /// files (an image from Safari) are written into the module's Received
    /// folder first.
    private func receive(urls: [URL], promises: [NSFilePromiseReceiver]) -> Bool {
        // 7.12 (NEW-1): files that arrive late belong to the shelf they were dropped on.
        let shelfID = store.activeID
        let added = store.add(urls)
        if !added.isEmpty { model.selection = Set(added.map(\.id)) }
        guard !promises.isEmpty else { return !added.isEmpty }
        let destination = FilesStorage.receivedFolder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        } catch {
            model.show("Couldn't receive the files because \(FilesFileActions.reason(error))", tone: .danger)
            return !added.isEmpty
        }
        // 7.3: the first promise to arrive cleared "Receiving…" and selected
        // only its file. The row now counts them in, and when the last one is
        // done every file of the drop is selected and failures are summed up.
        let total = promises.reduce(0) { $0 + max(1, $1.fileNames.count) }
        let batch = FilesReceiveBatch(total: total, alreadyAdded: added.map(\.id))
        receiving.append(batch)
        showProgress()
        let queue = Self.promiseQueue
        // 7.13 (Gemini 7.12.1 #13): an app that never delivers can't leave
        // "Receiving…" up for good (it blocks Compress and the auto-hide).
        // Files that still come later are added quietly.
        DispatchQueue.main.asyncAfter(deadline: .now() + 120) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, batch.finished < batch.total, !batch.gaveUp else { return }
                batch.gaveUp = true
                self.showProgress()
                self.model.show("Received \(batch.received.count) of \(batch.total) — the app that sent the rest hasn't delivered them", tone: .danger)
            }
        }
        for promise in promises {
            promise.receivePromisedFiles(atDestination: destination, options: [:], operationQueue: queue) { url, error in
                AOMMain.async {
                    let controller = FilesShelfPanelController.shared
                    if let error { batch.failures.append(.init(url: url, reason: FilesFileActions.reason(error))) } else { batch.arrived.append(url) }
                    batch.finished += 1
                    if batch.finished >= batch.total {
                        controller.takeIn(batch, to: shelfID)
                    } else if !batch.isWaiting {
                        batch.isWaiting = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                            MainActor.assumeIsolated {
                                batch.isWaiting = false
                                controller.takeIn(batch, to: shelfID)
                            }
                        }
                    }
                }
            }
        }
        return true
    }

    /// Puts what has arrived on the shelf. 9.2 (re-review 10-28): files that come
    /// within a fifth of a second go together. Each was a change of its own that
    /// went through the whole shelf, drew it and saved it.
    private func takeIn(_ batch: FilesReceiveBatch, to shelfID: UUID) {
        if !batch.arrived.isEmpty {
            batch.received += store.add(batch.arrived, received: true, to: shelfID).map(\.id)
            batch.arrived = []
        }
        guard !batch.gaveUp, !batch.isDone else { return }
        showProgress()
        guard batch.finished >= batch.total else { return }
        batch.isDone = true
        if store.activeID == shelfID {
            model.selection = Set(batch.alreadyAdded + batch.received)
        } else {
            model.selections[shelfID] = Set(batch.alreadyAdded + batch.received)
        }
        if let failure = batch.failures.first {
            let others = batch.failures.count > 1 ? " (and \(batch.failures.count - 1) more)" : ""
            model.show("Received \(batch.received.count) of \(batch.total). Couldn't receive “\(failure.url.lastPathComponent)”\(others) because \(failure.reason)", tone: .danger)
        }
        FilesActivityLog.shared.record("Received \(batch.received.count) of \(batch.total) promised files", tool: "Drop Shelf",
                                       files: store.items(Set(batch.received), in: shelfID).map(\.url), failures: batch.failures)
    }

    // MARK: Actions (on the selection, or every item when nothing is selected)

    /// 7.12 (Codex FIX-2): what an action asked for, missing files included,
    /// taken when the action starts. The selection, or every item when
    /// nothing is selected.
    var requestedItems: [FilesShelfItem] {
        model.selection.isEmpty ? store.items : store.items(model.selection)
    }

    /// The requested items whose files are still there.
    var targetItems: [FilesShelfItem] { requestedItems.filter(\.exists) }

    var targetURLs: [URL] { targetItems.map(\.url) }

    /// The same as far as is known, for what only shows.
    var knownTargets: [FilesShelfItem] { requestedItems.filter { model.facts[$0].exists } }

    func airDrop() {
        let urls = targetURLs
        guard !urls.isEmpty else { return }
        if !FilesFileActions.airDrop(urls) { model.show("Couldn't send with AirDrop because it isn't available", tone: .danger) }
    }

    func quickLook() {
        let urls = targetURLs
        guard let first = urls.first else { return }
        model.quickLookURLs = urls
        model.quickLookURL = model.quickLookURL == nil ? first : nil
    }

    func moveTo() { transfer(move: true) }
    func copyTo() { transfer(move: false) }

    private func transfer(move: Bool) {
        let items = requestedItems
        guard !items.isEmpty else { return }
        guard items.contains(where: \.exists) else {
            model.show(Self.allMissingMessage(items, verb: move ? "move" : "copy"), tone: .danger)
            return
        }
        guard !PresetManager.isUIPreview else { return }
        // 9.6.2: the shelf they are on; another can be in front by the answer.
        let shelfID = store.activeID
        let open = AOMFilePicker.open(files: false, folders: true, multiple: false, createsFolders: true,
                                      message: move ? "Move \(Self.count(items.count)) to:" : "Copy \(Self.count(items.count)) to:",
                                      prompt: move ? "Move" : "Copy")
        AOMOverlayActivation.begin(open) { [weak self] response in
            guard response == .OK, let folder = open.url else { return }
            MainActor.assumeIsolated { self?.runTransfer(items, to: folder, move: move, of: shelfID) }
        }
    }

    /// One shelf item's move, kept for Undo by the item's id (a path can
    /// name a different shelf item by then).
    struct ShelfMove: Equatable {
        var itemID: UUID
        var move: FilesTransfer.Move
    }

    func runTransfer(_ items: [FilesShelfItem], to folder: URL, move: Bool, of shelf: UUID? = nil) {
        let stop = AOMCancelFlag()
        let work = begin(move ? "Moving…" : "Copying…", cancel: { stop.set() })
        let shelfID = shelf ?? store.activeID
        Task { [self] in
            let result = await FilesFileActions.transfer(items.map(\.url), to: folder, move: move, isCancelled: { stop.isSet })
            end(work)
            let folderName = FileManager.default.displayName(atPath: folder.path)
            guard move else {
                let copies = store.add(result.done.map(\.to), to: shelfID)
                if store.activeID == shelfID { model.selection = Set(copies.map(\.id)) }
                let (text, tone) = Self.transferMessage(result, move: false, total: items.count, folderName: folderName)
                model.show(text, tone: tone)
                FilesActivityLog.shared.record(text, tool: "Drop Shelf", files: result.done.map(\.to), failures: result.failures)
                return
            }
            var moves: [ShelfMove] = []
            var relocations: [(UUID, URL)] = []
            // 7.3: items looked up in a map and saved once (7.2.3 searched and
            // saved shelf.json once per file).
            let byPath = Dictionary(items.map { (FilesPath.key($0.path), $0) }, uniquingKeysWith: { first, _ in first })
            for done in result.done {
                guard let item = byPath[FilesPath.key(done.from.path)] else { continue }
                relocations.append((item.id, done.to))
                if done.from != done.to { moves.append(ShelfMove(itemID: item.id, move: done)) }
            }
            store.relocate(relocations)
            let (text, tone) = Self.transferMessage(result, move: true, total: items.count, folderName: folderName)
            FilesActivityLog.shared.record(text, tool: "Drop Shelf", files: result.done.map(\.to), failures: result.failures,
                                           undo: moves.isEmpty ? nil : { [weak self] in self?.undoMove(moves) })
            // 7.2.3 (audit B10): a failure no longer drops the Undo of the
            // files that did move.
            guard !moves.isEmpty else {
                model.show(text, tone: tone)
                return
            }
            model.show(text, tone: tone, undoTitle: "Undo") {
                self.undoMove(moves)
            }
        }
    }

    /// "Moved 3 items to Desktop", or which file failed and why, after how
    /// many of the others went.
    static func transferMessage(_ result: FilesTransfer, move: Bool, total: Int, folderName: String) -> (text: String, tone: AOMTone) {
        let verb = move ? "move" : "copy"
        let past = move ? "Moved" : "Copied"
        if result.isStopped {
            return (result.done.isEmpty ? "Stopped. Nothing was \(past.lowercased())."
                : "Stopped. \(past) \(result.done.count) of \(count(total)) to \(folderName).", .neutral)
        }
        guard let failure = result.failures.first else {
            return ("\(past) \(count(result.done.count)) to \(folderName)", .success)
        }
        let others = result.failures.count > 1 ? " (and \(result.failures.count - 1) more)" : ""
        let why = "Couldn't \(verb) “\(failure.url.lastPathComponent)”\(others) because \(failure.reason)"
        guard !result.done.isEmpty else { return (why, .danger) }
        return ("\(past) \(result.done.count) of \(count(total)) to \(folderName). \(why)", .danger)
    }

    /// 7.12 (FIX-2): every requested file is gone, so nothing is made.
    static func allMissingMessage(_ items: [FilesShelfItem], verb: String) -> String {
        guard items.count > 1 else { return "Couldn't \(verb) “\(items.first?.name ?? "")” because it's no longer where the shelf saw it" }
        return "Couldn't \(verb) — none of the \(items.count) files are where the shelf saw them"
    }

    /// 7.12 (FIX-2): "“견적.pdf” is missing — 1 of 4" (it fits the 320 pt panel).
    static func missingMessage(_ missing: [FilesShelfItem], of total: Int) -> String {
        guard let first = missing.first else { return "" }
        let others = missing.count > 1 ? " +\(missing.count - 1)" : ""
        return "“\(first.name)”\(others) missing — \(missing.count) of \(total)"
    }

    private func undoMove(_ moves: [ShelfMove]) {
        Task {
            let result = await FilesFileActions.moveBack(moves.map(\.move))
            let byPath = Dictionary(moves.map { (FilesPath.key($0.move.to.path), $0) }, uniquingKeysWith: { first, _ in first })
            store.relocate(result.done.compactMap { done in byPath[FilesPath.key(done.from.path)].map { ($0.itemID, done.to) } })
            FilesActivityLog.shared.record("Moved \(Self.count(result.done.count)) back", tool: "Drop Shelf",
                                           files: result.done.map(\.to), failures: result.failures)
            if let failure = result.failures.first {
                // The shelf item keeps naming the file where it really is.
                let entry = moves.first { FilesPath.key($0.move.to.path) == FilesPath.key(failure.url.path) }
                let stillThere = entry.map { Self.isStill($0.move) } ?? false
                let still = stillThere ? ". It's still in \(FileManager.default.displayName(atPath: failure.url.deletingLastPathComponent().path))" : ""
                let others = result.failures.count > 1 ? " (and \(result.failures.count - 1) more)" : ""
                let moved = result.done.isEmpty ? "" : "Moved \(Self.count(result.done.count)) back. "
                model.show("\(moved)Couldn't move “\(failure.url.lastPathComponent)”\(others) back because \(failure.reason)\(still)", tone: .danger)
            } else {
                model.show("Moved \(Self.count(result.done.count)) back")
            }
        }
    }

    func compress() {
        let requested = requestedItems
        guard !requested.isEmpty, compressHandle == nil else { return }
        let present = requested.filter(\.exists)
        guard !present.isEmpty else {
            model.show(Self.allMissingMessage(requested, verb: "compress"), tone: .danger)
            return
        }
        let missing = requested.filter { !$0.exists }
        guard missing.isEmpty else {
            // Asked first: the ZIP would silently hold fewer files than chosen.
            model.show(Self.missingMessage(missing, of: requested.count), tone: .danger,
                       undoTitle: "Zip the Other \(present.count)") { [weak self] in
                self?.compress(present.map(\.url))
            }
            return
        }
        compress(present.map(\.url))
    }

    func compress(_ urls: [URL]) {
        guard !urls.isEmpty, compressHandle == nil else { return }
        let shelfID = store.activeID
        let handle = FilesProcess.Handle()
        compressHandle = handle
        let work = begin("Compressing \(Self.count(urls.count))…", cancel: { handle.cancel() })
        Task {
            defer {
                compressHandle = nil
                end(work)
            }
            do {
                let archive = try await FilesFileActions.compress(urls, handle: handle)
                // 9.3.1: the ZIP of a received file is made beside it, in AOM's own
                // folder, so it goes to the Trash with its row as that file does.
                // Taken off as if it were the person's, it stayed there unseen.
                let isInside = FolderRulesSafety.isInside(archive, FilesStorage.receivedFolder)
                let added = store.add([archive], received: isInside, to: shelfID)
                if store.activeID == shelfID { model.selection = Set(added.map(\.id)) }
                model.show("Compressed \(Self.count(urls.count)) into \(archive.lastPathComponent)")
            } catch {
                if handle.isCancelled { model.show("Compressing stopped", tone: .neutral); return }
                model.show("Couldn't compress because \(error.localizedDescription)", tone: .danger)
            }
        }
    }

    /// One review for Delete, Clear, a row's minus button, VoiceOver and
    /// Delete Shelf. Only AOM's last reference to a received file can trash it.
    struct ReceivedReview: Equatable, Sendable {
        let urls: [URL]
        let identities: [URL: String]

        init?(urls: [URL]) {
            var identities: [URL: String] = [:]
            for url in urls {
                guard let identity = FolderRulesSafety.identity(url), !AOMPathPolicy.isSymlink(url) else { return nil }
                identities[url] = identity
            }
            self.urls = urls
            self.identities = identities
        }

        func stillMatches(_ url: URL, in folder: URL) -> Bool {
            guard let expected = identities[url] else { return false }
            return FolderRulesSafety.isInside(url, folder) && FolderRulesSafety.identity(url) == expected
        }
    }

    private func receivedFiles(_ items: [FilesShelfItem], shelfID: UUID) -> [URL] {
        let received = items.filter(\.received)
        guard !received.isEmpty else { return [] }
        let otherPaths = Set(store.library.shelves.filter { $0.id != shelfID }
            .flatMap { $0.items.map { FilesPath.key($0.path) } })
        return Self.receivedToTrash(received.filter { !otherPaths.contains(FilesPath.key($0.path)) },
                                    receivedFolder: FilesStorage.receivedFolder)
    }

    private func reviewRemoval(_ items: [FilesShelfItem], shelfID: UUID, deletingShelf: Bool = false) -> ReceivedReview? {
        guard store.activeID == shelfID, let shelf = store.shelf(shelfID),
              let review = ReceivedReview(urls: receivedFiles(items, shelfID: shelfID)) else { return nil }
        guard !review.urls.isEmpty else { return review }
        let files = review.urls.count == 1 ? "1 received file" : "\(review.urls.count) received files"
        let title = deletingShelf ? "Delete “\(shelf.name)” and move \(files) to the Trash?"
            : "Remove \(Self.count(items.count)) from “\(shelf.name)” and move \(files) to the Trash?"
        let names = review.urls.prefix(3).map(\.lastPathComponent).joined(separator: ", ")
        let more = review.urls.count > 3 ? " and \(review.urls.count - 3) more" : ""
        guard AOMDelete.ask(.several, title, "\(names)\(more). Other files stay where they are.", button: "Move to Trash") else { return nil }
        guard store.activeID == shelfID, store.shelf(shelfID) == shelf,
              ReceivedReview(urls: receivedFiles(items, shelfID: shelfID)) == review else {
            model.show("The shelf changed. Review the items again.", tone: .neutral)
            return nil
        }
        return review
    }

    private func trashReceived(_ review: ReceivedReview) async -> (trashed: [FilesTransfer.Move], failures: [FilesTransfer.Failure]) {
        await FilesFileActions.trash(review.urls) { [store] url in
            guard review.stillMatches(url, in: FilesStorage.receivedFolder) else { return false }
            let key = FilesPath.key(url.path)
            return !store.library.shelves.contains { $0.items.contains { FilesPath.key($0.path) == key } }
        }
    }

    /// The page and the floating panel share this operation's undo, not
    /// whichever action happens to occupy the panel when the button is clicked.
    private func showRemoval(_ text: String, tone: AOMTone = .success, page: AOMToastModel?, undo: @escaping () -> Void) {
        var performed = false
        let once = {
            guard !performed else { return }
            performed = true
            undo()
        }
        model.show(text, tone: tone, undoTitle: "Undo", undo: once)
        page?.show(text, tone: tone, action: once)
    }

    /// No selection is never an implicit Clear Shelf.
    func remove(_ targets: Set<UUID>, page: AOMToastModel? = nil) {
        guard !targets.isEmpty else { return }
        let shelfID = store.activeID
        let items = store.items(targets)
        guard items.count == targets.count,
              let review = reviewRemoval(items, shelfID: shelfID) else { return }
        let removed = store.remove(targets, from: shelfID)
        guard !removed.isEmpty else { return }
        model.selection.subtract(targets)
        let text = store.items.isEmpty && removed.count > 1 ? "Cleared the shelf" : "Removed \(Self.count(removed.count))"
        guard !review.urls.isEmpty else {
            showRemoval(text, page: page) { [weak self] in self?.store.restore(removed, to: shelfID) }
            return
        }
        Task { [self] in
            let trash = await trashReceived(review)
            // 7.13 (Gemini 7.12.1 #14): a file the Trash refused is named, not hidden.
            let shown = Self.trashSummary(trash.failures, moved: trash.trashed.count,
                                          success: "\(text) and moved \(Self.count(trash.trashed.count)) AOM received to the Trash")
            showRemoval(shown.text, tone: shown.tone, page: page) { [weak self] in
                guard let self else { return }
                Task {
                    let back = await FilesFileActions.moveBack(trash.trashed)
                    self.store.restore(Self.itemsToRestore(removed, trashed: trash.trashed, putBack: back), to: shelfID)
                    if let failure = back.failures.first {
                        let others = back.failures.count > 1 ? " (and \(back.failures.count - 1) more)" : ""
                        self.model.show("Couldn't put “\(failure.url.lastPathComponent)”\(others) back because \(failure.reason)", tone: .danger)
                    }
                }
            }
        }
    }

    /// Pure: the message after received files went to the Trash.
    static func trashSummary(_ failures: [FilesTransfer.Failure], moved: Int,
                                         success: String) -> (text: String, tone: AOMTone) {
        guard let failure = failures.first else { return (success, .success) }
        let others = failures.count > 1 ? " (and \(failures.count - 1) more)" : ""
        return ("\(success.components(separatedBy: " and moved").first ?? success) — moved \(count(moved)) to the Trash; couldn't move “\(failure.url.lastPathComponent)”\(others) because \(failure.reason)",
                .danger)
    }

    /// Pure: the received items whose files are still inside AOM's Received folder.
    nonisolated static func receivedToTrash(_ items: [FilesShelfItem], receivedFolder: URL) -> [URL] {
        items.filter(\.received).map(\.url).filter { url in
            FileManager.default.fileExists(atPath: url.path) && FolderRulesSafety.isInside(url, receivedFolder)
        }
    }

    /// The move is still undone-able: its file is at `to` and is the one
    /// that was moved there.
    nonisolated static func isStill(_ move: FilesTransfer.Move) -> Bool {
        guard FolderRulesSafety.exists(move.to.path) else { return false }
        return move.identity == nil || FolderRulesSafety.identity(move.to) == move.identity
    }

    /// What Undo of a removal puts back on the shelf (7.2.3, audit B10). An
    /// item whose received file came back out of the Trash returns as it
    /// was; one whose file couldn't (its old place was taken) names the
    /// file in the Trash instead of whatever took its name; one whose file
    /// is gone stays off.
    nonisolated static func itemsToRestore(_ removed: [(index: Int, item: FilesShelfItem)], trashed: [FilesTransfer.Move],
                                           putBack: FilesTransfer,
                                           pathKey: (String) -> String = { FilesPath.key($0) }) -> [(index: Int, item: FilesShelfItem)] {
        guard !removed.isEmpty, !trashed.isEmpty else { return removed }
        // Resolving a path can consult the file system. Index one Undo only,
        // retaining the first move for each source just as first(where:) did.
        // A single removal can scan directly without allocating either index.
        let indexed = removed.count > 1
        var firstMove: [String: FilesTransfer.Move] = [:]
        var returned = Set<String>()
        if indexed {
            firstMove.reserveCapacity(trashed.count)
            for move in trashed {
                let source = pathKey(move.from.path)
                if firstMove[source] == nil { firstMove[source] = move }
            }
            returned.reserveCapacity(putBack.done.count)
            for move in putBack.done { returned.insert(pathKey(move.from.path)) }
        }
        return removed.compactMap { entry in
            let source = pathKey(entry.item.path)
            let match = indexed ? firstMove[source] : trashed.first { pathKey($0.from.path) == source }
            guard let move = match else { return entry }
            if !putBack.done.isEmpty {
                let trashPath = pathKey(move.to.path)
                let restored = indexed ? returned.contains(trashPath) : putBack.done.contains { pathKey($0.from.path) == trashPath }
                if restored { return entry }
            }
            // Never cache the live identity check, including repeated rows.
            guard isStill(move) else { return nil }
            var item = entry.item
            item.path = pathKey(move.to.path)
            return (entry.index, item)
        }
    }

    /// No disk probes while drawing menus. The action checks live references
    /// and file identities and asks about the exact number going to the Trash.
    func removalTitle(_ base: String, ids: Set<UUID>) -> String {
        store.items.contains { ids.contains($0.id) && $0.received } ? "\(base)…" : base
    }

    func clearUnpinned(_ reviewed: Set<UUID>, page: AOMToastModel? = nil) {
        guard reviewed == Set(store.items.filter { !$0.isPinned }.map(\.id)) else { return }
        remove(reviewed, page: page)
    }

    func selectAll() { choose { $0.chooseAll(in: $1) } }

    /// The rules of every list (`AOMListSelection`), after whatever else has
    /// changed the selection meanwhile: a drop, an undo, another shelf.
    private func choose(_ change: (inout AOMListSelection<UUID>, [UUID]) -> Void) {
        let order = store.items.map(\.id)
        picks.adopt(model.selection, in: order)
        picks.reconcile(with: order)
        change(&picks, order)
        if model.selection != picks.chosen { model.selection = picks.chosen }
    }

    /// What can be done to `item`, or to all the chosen ones when it is one of
    /// them; nil: to what the shelf's own buttons are about, the chosen ones or
    /// the whole shelf.
    func actionList(_ item: FilesShelfItem? = nil) -> FileActionList {
        let isAlone = item.map { !model.selection.contains($0.id) } ?? false
        let items = isAlone ? [item].compactMap { $0 } : requestedItems
        let ids = Set(items.map(\.id))
        /// The panel's own work is about what is chosen, so that it can be seen.
        func aimed(_ run: @escaping @MainActor () -> Void) -> @MainActor () -> Void {
            { [weak self] in
                if isAlone { self?.model.selection = ids }
                run()
            }
        }
        let isBusy = model.progress != nil, arePinned = !items.isEmpty && items.allSatisfy(\.isPinned)
        // Taken when the list is made: what the menu was opened on.
        let submission = self.submission(items), isWholeShelf = !isAlone && model.selection.isEmpty && items.count > 1
        return FileActionList(
            urls: items.map(\.url), exist: items.contains { model.facts[$0].exists },
            folders: Set(items.filter { model.facts[$0].isFolder }.map(\.url)),
            page: .init(
                quickLook: { [weak self] _ in aimed { self?.quickLook() }() },
                share: { [weak self] in AOMShare.show($0, in: self?.panel) },
                airDrop: aimed { [weak self] in self?.airDrop() },
                makeZip: isBusy ? nil : aimed { [weak self] in self?.compress() },
                compress: { urls in Task { _ = await ShareUpload.compressFiles(urls) } },
                moveTo: aimed { [weak self] in self?.moveTo() },
                copyTo: aimed { [weak self] in self?.copyTo() },
                opensTools: true,
                check: (isWholeShelf ? "Check Submission of All \(items.count.formatted())…" : nil, { [weak self] in
                    AOMFileToolsLauncher.checkSubmission(submission) { self.map { $0.submission($0.requestedItems) } }
                }),
                reminds: true,
                pin: (arePinned, { [weak self] in
                    for item in items where item.isPinned == arePinned { self?.store.toggleItemPin(item.id) }
                }),
                remove: (removalTitle(ids.count == 1 ? "Remove from Shelf" : "Remove \(ids.count.formatted()) from Shelf", ids: ids),
                         { [weak self] in self?.remove(ids) }),
                say: { [weak self] in self?.model.show($0, tone: $1) }),
            live: { [weak self] in
                guard let now = self?.store.items(ids), now.count == ids.count else { return nil }
                // Those that are still there; of one that isn't, its path.
                let there = now.filter(\.exists)
                return (there.isEmpty ? now : there).map(\.url)
            })
    }

    /// 9.7: these files as they stand on the shelf, those that are gone too.
    private func submission(_ items: [FilesShelfItem]) -> SubmissionCheck.Snapshot {
        .init(shelfID: store.activeID, items: items.map { .init(id: $0.id, url: $0.url) })
    }

    /// Under the list of what is chosen: what is for the shelf itself.
    func shelfActions() -> [AOMBarAction] {
        let loose = Set(store.items.filter { !$0.isPinned }.map(\.id))
        var clear = AOMBarAction.choice(removalTitle(loose.count == store.items.count ? "Clear Shelf" : "Clear Unpinned Items", ids: loose),
                                        id: "clear", symbol: "xmark.bin") { [weak self] in self?.clearUnpinned(loose) }
        clear.isEnabled = !loose.isEmpty
        let choosesNone = model.selection.isEmpty
        return [.choice(choosesNone ? "Select All" : "Deselect All", id: "all", symbol: "checkmark.circle", startsGroup: true) { [weak self] in
            if choosesNone { self?.selectAll() } else { self?.model.selection = [] }
        }, clear]
    }

    /// Click, ⌘-click (toggle) and ⇧-click (range) like the Finder.
    func select(_ item: FilesShelfItem, modifiers: NSEvent.ModifierFlags) {
        choose { $0.click(item.id, command: modifiers.contains(.command), shift: modifiers.contains(.shift), in: $1) }
        takeFocus()
    }

    /// The URLs a drag from `item` carries: the selection when the item is
    /// part of it, else the item alone.
    /// 7.3 (Yoink's "hide after dragging out", off unless chosen in Files
    /// settings): the shelf goes once its files were dropped somewhere,
    /// never while it is receiving, moving or undoing.
    func dragEnded(delivered: Bool) {
        guard delivered, FilesSettings.shared.hideShelfAfterDragOut, model.progress == nil else { return }
        hide()
    }

    func dragURLs(from item: FilesShelfItem) -> [URL] {
        if model.selection.contains(item.id), model.selection.count > 1 {
            return store.items(model.selection).filter(\.exists).map(\.url)
        }
        return item.exists ? [item.url] : []
    }

    func handleKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        switch event.keyCode {
        case 125, 126:                                                          // ↓, ↑
            guard flags.subtracting(.shift).isEmpty, !store.items.isEmpty else { return false }
            let down = event.keyCode == 125
            choose { picks, order in
                let at = picks.cursor.flatMap(order.firstIndex(of:))
                let next = at.map { $0 + (down ? 1 : -1) } ?? (down ? 0 : order.count - 1)
                picks.move(to: order[min(max(0, next), order.count - 1)], extending: flags == .shift, in: order)
            }
            return true
        case 49 where flags.isEmpty, 16 where flags == .command: quickLook(); return true // Space, ⌘Y
        case 51, 117:                                                            // Delete, Forward Delete
            guard flags.isEmpty || flags == .command else { return false }
            guard !event.isARepeat, !model.selection.isEmpty else { return true }
            remove(model.selection)
            return true
        case 0 where flags == .command: selectAll(); return true                 // ⌘A
        case 8 where flags == .command:                                           // ⌘C
            let requested = requestedItems
            let urls = requested.filter(\.exists).map(\.url)
            guard !urls.isEmpty, urls.count == requested.count else {
                model.show("Select available files to copy. The clipboard hasn't changed.", tone: .neutral)
                return true
            }
            if !FilesFileActions.copyFiles(urls) { model.show("Couldn't copy the files.", tone: .danger) }
            return true
        case 6 where flags == .command:                                           // ⌘Z
            guard model.message?.undoTitle == "Undo", let undo = model.undo else { return true }
            // Taken before it runs, as the button does: one ⌘Z, one undo.
            model.undo = nil; model.message = nil
            undo(); return true
        case 13 where flags == .command: hide(); return true                     // ⌘W
        default: return false
        }
    }

    static func count(_ n: Int) -> String { n == 1 ? "1 item" : "\(n) items" }
}

/// The shelf's window: routes its keys to the controller.
final class FilesShelfWindow: FilesFloatingPanel {
    var onKey: ((NSEvent) -> Bool)?

    override func keyDown(with event: NSEvent) {
        if onKey?(event) != true { super.keyDown(with: event) }
    }
}

/// The shelf's drop target: Finder files and promised files (an image or a
/// PDF dragged out of Safari or Mail). Drops are taken as copies, so the
/// source app never removes anything.
final class FilesShelfDropView: NSView {
    var onTargeted: ((Bool) -> Void)?
    var onDrop: (([URL], [NSFilePromiseReceiver]) -> Bool)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL] + NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) })
    }

    required init?(coder: NSCoder) { fatalError("FilesShelfDropView is created in code") }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard accepts(sender) else { return [] }
        onTargeted?(true)
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { accepts(sender) ? .copy : [] }
    override func draggingExited(_ sender: NSDraggingInfo?) { onTargeted?(false) }
    override func draggingEnded(_ sender: NSDraggingInfo) { onTargeted?(false) }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        onTargeted?(false)
        // Drags that start on the shelf itself don't come back onto it.
        if let source = sender.draggingSource as? NSView, source.window === window { return false }
        // 7.3 (Codex 7.2.3 report): one file URL in the drag made 7.2.3 skip
        // every promise in it, so a mixed drop (Finder files and an image
        // from Safari) lost the promised ones. Each dragged item is read on
        // its own — as a file URL when it has one, else as a promise — so an
        // item that offers both is taken once.
        var urls: [URL] = []
        var promises: [NSFilePromiseReceiver] = []
        sender.enumerateDraggingItems(options: [], for: nil, classes: [NSURL.self, NSFilePromiseReceiver.self],
                                      searchOptions: [.urlReadingFileURLsOnly: true]) { item, _, _ in
            if let url = item.item as? URL { urls.append(url) }
            else if let promise = item.item as? NSFilePromiseReceiver { promises.append(promise) }
        }
        return onDrop?(urls, promises) ?? false
    }

    private func accepts(_ sender: NSDraggingInfo) -> Bool {
        if let source = sender.draggingSource as? NSView, source.window === window { return false }
        let types = sender.draggingPasteboard.types ?? []
        let promiseTypes = Set(NSFilePromiseReceiver.readableDraggedTypes)
        return types.contains(.fileURL) || types.contains { promiseTypes.contains($0.rawValue) }
    }
}

/// The shelf's content.
struct FilesShelfView: View {
    static let rowHeight: CGFloat = 44
    let controller: FilesShelfPanelController
    @ObservedObject var store: FilesShelfStore
    @ObservedObject var model: FilesShelfViewModel

    var body: some View {
        VStack(spacing: 0) {
            header
            AOMDivider()
            // 7.3: a shelf.json that couldn't be read is kept, never replaced.
            if let problem = store.problem {
                AOMNotice(problem.blocksSaving ? .error : .warning, problem.title, detail: problem.detail) {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([problem.file]) }
                }
                .padding(AOMSpace.x2)
            }
            content
            // 9.3.1: both. What came of one thing, and its Undo, wasn't seen while
            // another went on.
            if let progress = model.progress { progressRow(progress) }
            if let message = model.message { messageRow(message) }
            AOMDivider()
            actions
        }
        .frame(width: FilesShelfPanelController.width)
        .frame(maxHeight: .infinity, alignment: .top)
        .aomDropTarget(model.isTargeted, radius: AOMRadius.panel)
        .aomFloatingSurface(.panel)
        .quickLookPreview($model.quickLookURL, in: model.quickLookURLs)
        // A file may have been moved or deleted since.
        .onHover { inside in if inside { model.readFacts(of: store.items) } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Drop Shelf, \(FilesShelfPanelController.count(store.items.count))")
    }

    private var header: some View {
        HStack(spacing: AOMSpace.x2) {
            ZStack {
                if store.items.isEmpty {
                    Image(systemName: "tray.and.arrow.down")
                        .aomText(AOMFont.title, AOMColor.textSecondary)
                } else {
                    ForEach(Array(store.items.prefix(3).enumerated().reversed()), id: \.element.id) { index, item in
                        Image(nsImage: model.facts.icon(item))
                            .resizable()
                            .frame(width: 28, height: 28)
                            .offset(x: CGFloat(index) * 4, y: CGFloat(-index) * 3)
                    }
                }
            }
            .frame(width: 40, height: 36)
            .background {
                if !store.items.isEmpty {
                    FilesFileDragSource(urls: { store.items.filter(\.exists).map(\.url) },
                                        onEnd: { controller.dragEnded(delivered: $0) })
                }
            }
            .help(store.items.isEmpty ? "Drop files on the shelf" : "Drag all items out")
            .accessibilityLabel(store.items.isEmpty ? "Empty shelf" : "Drag all \(FilesShelfPanelController.count(store.items.count))")
            VStack(alignment: .leading, spacing: 0) {
                shelfMenu
                Text(subtitle).font(AOMFont.caption).foregroundStyle(AOMColor.textGuide).lineLimit(1)
            }
            Spacer(minLength: AOMSpace.x1)
            AOMIconButton("xmark", label: "Close Drop Shelf") { controller.hide() }
        }
        .padding(.leading, AOMSpace.x3)
        .padding(.trailing, AOMSpace.x2)
        .frame(height: 48)
    }

    /// 7.12 (Codex NEW-1, Dropover's shelf list): the shelf's name opens
    /// switch, New Shelf, Rename, Pin and Delete.
    private var shelfMenu: some View {
        let active = store.activeShelf
        return Menu {
            Section("Shelves") {
                ForEach(store.shelves) { shelf in
                    Button {
                        controller.switchTo(shelf.id)
                    } label: {
                        let mark = shelf.id == active.id ? "checkmark" : (shelf.pinned ? "pin" : "tray")
                        Label("\(shelf.name) · \(shelf.items.count)", systemImage: mark)
                    }
                }
            }
            Divider()
            Button("New Shelf…") { FilesShelfNaming.ask(title: "New Shelf", prompt: "Name the shelf", value: "") { controller.createShelf(named: $0) } }
            Button("Rename “\(active.name)”…") {
                FilesShelfNaming.ask(title: "Rename Shelf", prompt: "Name the shelf", value: active.name) { store.rename(active.id, to: $0) }
            }
            Button(active.pinned ? "Unpin “\(active.name)”" : "Pin “\(active.name)”") { store.togglePinned(active.id) }
            if store.shelves.count > 1 {
                Menu("Also Add \(model.selection.isEmpty ? "All" : "Selected") To") {
                    ForEach(store.shelves.filter { $0.id != active.id }) { shelf in
                        Button(shelf.name) { controller.addSelection(to: shelf.id) }
                    }
                }
                .disabled(store.items.isEmpty)
                Divider()
                Button(controller.removalTitle("Delete “\(active.name)”", ids: Set(active.items.map(\.id))), role: .destructive) { controller.deleteShelf(active.id) }
                    .disabled(store.shelves.count < 2)
            }
        } label: {
            // One Text with inline symbols: a borderless menu's label draws a
            // single image, so a separate chevron after a pin was dropped.
            let name = store.shelves.count > 1 || active.name != FilesShelfLibrary.defaultName ? active.name : "Drop Shelf"
            (active.pinned ? Text("\(Image(systemName: "pin.fill")) ").font(AOMFont.caption).foregroundColor(AOMColor.textGuide) : Text(""))
                + Text(name).font(AOMFont.headline).foregroundColor(AOMColor.text)
                + Text(" \(Image(systemName: "chevron.down"))").font(AOMFont.badge.weight(.semibold)).foregroundColor(AOMColor.textGuide)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Switch, make, rename, pin or delete shelves")
        .accessibilityLabel("Shelf: \(active.name)")
    }

    private var subtitle: String {
        if store.items.isEmpty { return "Drop files here" }
        if !model.selection.isEmpty { return "\(model.selection.count) of \(store.items.count) selected" }
        return "\(FilesShelfPanelController.count(store.items.count)) · drag the stack to take all"
    }

    @ViewBuilder private var content: some View {
        if store.items.isEmpty {
            VStack(spacing: AOMSpace.x2) {
                Image(systemName: "arrow.down.doc")
                    .font(AOMFont.display)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(model.isTargeted ? AOMColor.accent : AOMColor.textTertiary)
                Text("Drag files here to hold them while you switch apps or desktops.")
                    .aomText(AOMFont.callout, AOMColor.textGuide)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(AOMSpace.x4)
            .frame(maxWidth: .infinity, minHeight: 132)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(store.items) { item in
                            FilesShelfRow(item: item, file: model.facts[item], icon: model.facts.icon(item),
                                          selected: model.selection.contains(item.id), controller: controller)
                                .id(item.id)
                        }
                    }
                    .padding(.vertical, AOMSpace.x1)
                    .padding(.horizontal, AOMSpace.x1)
                }
                .onChange(of: model.selection) { _, selected in
                    if selected.count == 1, let id = selected.first { proxy.scrollTo(id) }
                }
            }
            .frame(maxHeight: .infinity)
        }
    }

    private func progressRow(_ text: String) -> some View {
        HStack(spacing: AOMSpace.x2) {
            ProgressView().controlSize(.small)
            Text(text).font(AOMFont.callout).foregroundStyle(AOMColor.text).lineLimit(1)
            Spacer(minLength: 0)
            if let cancel = model.cancelProgress {
                Button("Cancel", action: cancel).controlSize(.small)
            }
        }
        .padding(.horizontal, AOMSpace.x3)
        .frame(height: 40)
        .accessibilityElement(children: .combine)
    }

    private func messageRow(_ message: FilesShelfViewModel.Message) -> some View {
        HStack(spacing: AOMSpace.x2) {
            Image(systemName: message.tone.symbol)
                .foregroundStyle(message.tone.color)
                .accessibilityHidden(true)
            Text(message.text)
                .aomText(AOMFont.callout, message.tone == .danger ? AOMColor.dangerText : AOMColor.text)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if let title = message.undoTitle {
                Button(title) {
                    // Taken before it runs: what it says stays.
                    let undo = model.undo
                    model.message = nil
                    model.undo = nil
                    undo?()
                }
                .controlSize(.small)
            }
        }
        .padding(.horizontal, AOMSpace.x3)
        .frame(minHeight: 40)
        .accessibilityElement(children: .combine)
    }

    private var actions: some View {
        let list = controller.actionList()
        return HStack(spacing: AOMSpace.x1) {
            ForEach(list.actions(only: [.airDrop, .share, .makeZip, .quickLook])) { action in
                AOMIconButton(action.identity.symbol, label: action.verb == .quickLook ? "Quick Look (Space)" : action.title) { action.run() }
            }
            Spacer(minLength: 0)
            if !store.items.isEmpty {
                AOMActionsButton("Shelf Actions") { controller.actionList().actions + controller.shelfActions() }
            }
        }
        .padding(.horizontal, AOMSpace.x2)
        .frame(height: 52)
    }
}

/// One file on the shelf. It alone is drawn again when the pointer passes it.
private struct FilesShelfRow: View {
    let item: FilesShelfItem
    let file: FilesShelfFacts.File
    let icon: NSImage
    let selected: Bool
    let controller: FilesShelfPanelController
    @State private var isHovering = false
    @State private var isMenuOpen = false

    // 7.38: the row's content and its menu are methods of their own; as one
    // method the row took 0.31 s to type-check.
    var body: some View {
        content
            .onHover { isHovering = $0 }
            .contentShape(Rectangle())
            .background { FilesFileDragSource(urls: { controller.dragURLs(from: item) }, onEnd: { controller.dragEnded(delivered: $0) }) }
            .onTapGesture {
                // One tap handler: a second click of a double-click opens, so a
                // single click selects at once instead of waiting.
                if NSApp.currentEvent?.clickCount == 2, item.exists { controller.actionList(item).actions(only: [.open]).first?.run() }
                else { controller.select(item, modifiers: NSEvent.modifierFlags) }
            }
            .help(item.path)
            .aomActionMenu(ring: selected ? nil : AOMRadius.control, isOpen: $isMenuOpen) { controller.actionList(item).actions }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(file.name)
            .accessibilityValue([item.isPinned ? "Pinned" : "", selected ? "Selected" : "", exists ? "" : "Original missing"]
                .filter { !$0.isEmpty }.joined(separator: ", "))
            .accessibilityAddTraits(.aomSelected(selected, base: .isButton))
            // 7.40: select and open without the pointer (both were click-only).
            .accessibilityAction(.default) { controller.select(item, modifiers: []) }
            .accessibilityActions { AOMSpokenActions { controller.actionList(item).actions } }
    }

    private var exists: Bool { file.exists }

    private var content: some View {
        HStack(spacing: AOMSpace.x2) {
            if exists {
                Image(nsImage: icon)
                    .resizable().interpolation(.high)
                    .frame(width: 28, height: 28)
                    .accessibilityHidden(true)
            } else {
                Image(systemName: "exclamationmark.triangle")
                    .foregroundStyle(selected ? Color.white : AOMColor.warningText)
                    .frame(width: 28, height: 28)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(file.name)
                    .aomText(AOMFont.body, selected ? Color.white : AOMColor.text)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(exists ? item.detail : "Original missing")
                    .font(AOMFont.caption)
                    .foregroundStyle(selected ? Color.white.opacity(AOMDim.hover) : (exists ? AOMColor.textGuide : AOMColor.warningText))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 0)
            if item.isPinned {
                Image(systemName: "pin.fill").font(AOMFont.caption)
                    .foregroundStyle(selected ? Color.white : AOMColor.textGuide).accessibilityHidden(true)
            }
            if selected || isHovering || isMenuOpen { buttons }
        }
        .padding(.horizontal, AOMSpace.x2)
        .frame(height: FilesShelfView.rowHeight)
        .background {
            RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous)
                .fill(selected ? AOMColor.selection : .clear)
        }
    }

    /// The two used most; the menu has them all. Of several chosen files they
    /// are about all of them, as the menu is.
    private var buttons: some View {
        AOMRowActions(target: "File", symbols: controller.actionList(item).actions(only: [.quickLook, .removeFromShelf]), isOpen: $isMenuOpen) {
            controller.actionList(item).actions
        }
        .background(AOMColor.raised, in: RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous))
    }
}

extension FilesShelfItem {
    /// Where the file is, or when AOM received it.
    var detail: String {
        if received { return "Received \(AOMRelativeTime.string(added).lowercased())" }
        return FilesPath.abbreviated((path as NSString).deletingLastPathComponent)
    }
}

/// The name sheet for New Shelf and Rename (an alert with a text field,
/// shown with AOM brought forward so it can take typing).
@MainActor
enum FilesShelfNaming {
    static func ask(title: String, prompt: String, value: String, done: @escaping (String) -> Void) {
        guard !PresetManager.isUIPreview else { return }
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = prompt
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.stringValue = value
        field.placeholderString = "제출 자료"
        alert.accessoryView = field
        alert.addButton(withTitle: title == "New Shelf" ? "Make" : "Rename")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        guard AOMOverlayActivation.runModal(alert) == .alertFirstButtonReturn else { return }
        let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty || title == "New Shelf" else { return }
        done(name)
    }
}

/// The promised files of one drop, counted in as they arrive (7.3).
@MainActor
final class FilesReceiveBatch {
    let total: Int
    let alreadyAdded: [UUID]
    var finished = 0
    /// Here, and not on the shelf yet.
    var arrived: [URL] = []
    var isWaiting = false
    var isDone = false
    var received: [UUID] = []
    var failures: [FilesTransfer.Failure] = []
    /// Waited too long; later files are added without touching the status row.
    var gaveUp = false

    init(total: Int, alreadyAdded: [UUID]) {
        self.total = total
        self.alreadyAdded = alreadyAdded
    }
}
