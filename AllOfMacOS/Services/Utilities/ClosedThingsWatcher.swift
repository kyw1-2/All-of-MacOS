import AOMCore
import AppKit
import ApplicationServices

/// 9.4: "Reopen what you closed". The app in front says when one of its
/// windows closes, macOS when an app quits; between the two nothing is asked.
/// Only windows with a file or a folder count: there is nothing to open for
/// the others. Questions to apps wait on a queue of their own.
@MainActor
final class ClosedThingsWatcher: ObservableObject {
    static let shared = ClosedThingsWatcher()
    @Published private(set) var closed = ClosedThings()

    final class PendingRead: Sendable {
        private let waiting = AOMLocked(false)

        func schedule() -> Bool {
            waiting.withValue { pending in
                guard !pending else { return false }
                pending = true
                return true
            }
        }

        func begin() { waiting.value = false }
    }

    /// One app that was in front, and its windows that were.
    /// What changes of it is `queue`'s own.
    private final class Ear: @unchecked Sendable {
        let pid: pid_t
        let app: ClosedThings.App
        let element: AXUIElement
        let observer: AXObserver
        /// `queue`'s own.
        var windows: [Window] = []
        let read = PendingRead()

        init?(_ running: NSRunningApplication, app: ClosedThings.App, heard: AXObserverCallback) {
            var made: AXObserver?
            guard AXObserverCreate(running.processIdentifier, heard, &made) == .success, let made else { return nil }
            pid = running.processIdentifier
            self.app = app
            element = AOMAX.app(pid)
            observer = made
        }
        deinit { CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes) }
    }

    private struct Window {
        let element: AXUIElement
        var document: URL?
    }

    private var ears: [pid_t: Ear] = [:]
    private var observers: [NSObjectProtocol] = []
    private let queue = DispatchQueue(label: "com.kyw.allofmacos.closed-windows", qos: .utility)
    private static let patience: Float = 0.3

    // MARK: On and off

    func apply() {
        guard EverydaySettings.reopens else { stop(); return }
        guard observers.isEmpty else { return }
        let center = NSWorkspace.shared.notificationCenter
        func on(_ name: Notification.Name, _ act: @escaping @MainActor (ClosedThingsWatcher, NSRunningApplication) -> Void) {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
                MainActor.assumeIsolated { if let self { act(self, app) } }
            })
        }
        on(NSWorkspace.didActivateApplicationNotification) { $0.listen(to: $1) }
        on(NSWorkspace.didLaunchApplicationNotification) { watcher, app in
            if let id = app.bundleIdentifier { watcher.closed.launched(id) }
        }
        on(NSWorkspace.didTerminateApplicationNotification) { $0.quit($1) }
        if let front = NSWorkspace.shared.frontmostApplication { listen(to: front) }
    }

    private func stop() {
        observers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        observers = []
        ears = [:]
        forgetAll()
    }

    private static func describe(_ app: NSRunningApplication) -> ClosedThings.App? {
        guard app.activationPolicy == .regular, let id = app.bundleIdentifier, !AOMApp.isOwn(id), let url = app.bundleURL else { return nil }
        return .init(bundleID: id, name: app.localizedName ?? url.deletingPathExtension().lastPathComponent, url: url)
    }

    // MARK: News

    private func listen(to running: NSRunningApplication) {
        guard AXIsProcessTrusted(), let app = Self.describe(running) else { return }
        if let ear = ears[running.processIdentifier] { look(ear); return }
        guard let ear = Ear(running, app: app, heard: { observer, element, name, _ in
            let name = name as String
            MainActor.assumeIsolated { ClosedThingsWatcher.shared.heard(name, from: element, observer: observer) }
        }) else { return }
        ears[ear.pid] = ear
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(ear.observer), .commonModes)
        queue.async {
            AXUIElementSetMessagingTimeout(ear.element, Self.patience)
            AXObserverAddNotification(ear.observer, ear.element, kAXFocusedWindowChangedNotification as CFString, nil)
        }
        look(ear)
    }

    private func heard(_ name: String, from element: AXUIElement, observer: AXObserver) {
        var pid: pid_t = 0
        guard AXUIElementGetPid(element, &pid) == .success, let ear = ears[pid], ear.observer === observer else { return }
        guard name == kAXUIElementDestroyedNotification else { look(ear); return }
        let revision = generation
        queue.async {
            guard let index = ear.windows.firstIndex(where: { CFEqual($0.element, element) }) else { return }
            let window = ear.windows.remove(at: index)
            guard let document = window.document, !ear.windows.contains(where: { $0.document?.path == document.path }) else { return }
            let time = Date()
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard EverydaySettings.reopens else { return }
                    ClosedThingsWatcher.shared.update(ifCurrent: revision) { $0.closed(document, in: ear.app, at: time) }
                }
            }
        }
    }

    /// The window in front, and the file it shows now: a Finder window goes to
    /// another folder, a document is saved under another name.
    private func look(_ ear: Ear) {
        guard ear.read.schedule() else { return }
        queue.asyncAfter(deadline: .now() + 0.2) { [weak ear] in
            guard let ear else { return }
            ear.read.begin()
            guard let element = AOMAX.element(ear.element, kAXFocusedWindowAttribute) else { return }
            AXUIElementSetMessagingTimeout(element, Self.patience)
            let document = AOMAX.string(element, kAXDocumentAttribute).flatMap(URL.init(string:)).flatMap { $0.isFileURL ? $0 : nil }
            if let index = ear.windows.firstIndex(where: { CFEqual($0.element, element) }) {
                ear.windows[index].document = document
            } else {
                for name in [kAXUIElementDestroyedNotification, kAXTitleChangedNotification] {
                    AXObserverAddNotification(ear.observer, element, name as CFString, nil)
                }
                ear.windows.append(Window(element: element, document: document))
                if ear.windows.count > 60 {
                    let oldest = ear.windows.removeFirst()
                    for name in [kAXUIElementDestroyedNotification, kAXTitleChangedNotification] {
                        AXObserverRemoveNotification(ear.observer, oldest.element, name as CFString)
                    }
                }
            }
            guard let document else { return }
            DispatchQueue.main.async { [weak ear] in
                MainActor.assumeIsolated {
                    let watcher = ClosedThingsWatcher.shared
                    guard let ear, watcher.ears[ear.pid] === ear else { return }
                    watcher.isOpen(document)
                }
            }
        }
    }

    private func isOpen(_ document: URL) {
        guard closed.things.contains(where: { !$0.isApp && $0.documents.first?.path == document.path }) else { return }
        closed.opened(document)
    }

    private func quit(_ running: NSRunningApplication) {
        let ear = ears.removeValue(forKey: running.processIdentifier)
        guard let app = ear?.app ?? Self.describe(running) else { return }
        let time = Date()
        let revision = generation
        // After what its windows said on their way out.
        queue.async {
            let open = ear?.windows.compactMap(\.document) ?? []
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    let watcher = ClosedThingsWatcher.shared
                    guard EverydaySettings.reopens else { return }
                    // A window whose app was gone before it could say so.
                    watcher.update(ifCurrent: revision) { closed in
                        for document in open { closed.closed(document, in: app, at: time) }
                        closed.quit(app, at: time)
                    }
                }
            }
        }
    }

    // MARK: Opening again

    /// The last one; pressed again, the one before it.
    func reopenLast() {
        guard EverydaySettings.reopens else {
            GestureHUD.shared.show(title: "Reopening is off", detail: "Turn it on in Settings › Windows", icon: "arrow.uturn.backward")
            return
        }
        guard let next = closed.things.first else {
            GestureHUD.shared.show(title: "Nothing closed yet", detail: "Windows and apps you close from now on come back here", icon: "arrow.uturn.backward")
            return
        }
        reopen(next.id)
    }

    func reopen(_ id: UUID) {
        // 9.6.2: it leaves the list once it is open, so one that failed can be tried again.
        guard let thing = closed.things.first(where: { $0.id == id }), opening.insert(id).inserted else { return }
        let there = thing.documents.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard thing.isApp || !there.isEmpty else {
            opening.remove(id)
            _ = closed.take(id)
            GestureHUD.shared.show(title: "\(thing.title) is gone", detail: "It was moved or deleted since", icon: "questionmark.folder")
            return
        }
        let how = NSWorkspace.OpenConfiguration()
        let done: (NSRunningApplication?, Error?) -> Void = { _, error in
            DispatchQueue.main.async { MainActor.assumeIsolated {
                let watcher = ClosedThingsWatcher.shared
                watcher.opening.remove(id)
                guard let error else {
                    _ = watcher.closed.take(id)
                    let gone = thing.documents.count - there.count
                    GestureHUD.shared.show(title: thing.title, detail: gone == 0 ? "Opened again" : "Opened again; \(gone) of its files \(gone == 1 ? "is" : "are") gone",
                                           icon: thing.isApp ? "app.badge" : "arrow.uturn.backward")
                    return
                }
                GestureHUD.shared.show(title: "\(thing.title) didn't open", detail: error.localizedDescription, icon: "exclamationmark.triangle")
            } }
        }
        if there.isEmpty {
            NSWorkspace.shared.openApplication(at: thing.app.url, configuration: how, completionHandler: done)
        } else {
            NSWorkspace.shared.open(there.reversed(), withApplicationAt: thing.app.url, configuration: how, completionHandler: done)
        }
    }
    private var opening = Set<UUID>()

    private(set) var generation = 0

    func update(ifCurrent revision: Int, _ change: (inout ClosedThings) -> Void) {
        guard revision == generation else { return }
        change(&closed)
    }

    func forgetAll() {
        generation &+= 1
        if !closed.things.isEmpty { closed.clear() }
    }

    // MARK: Preview

    func showPreviewSample() {
        guard PresetManager.isUIPreview, closed.things.isEmpty else { return }
        let textEdit = ClosedThings.App(bundleID: "com.apple.TextEdit", name: "TextEdit", url: URL(fileURLWithPath: "/System/Applications/TextEdit.app"))
        let finder = ClosedThings.App(bundleID: "com.apple.finder", name: "Finder", url: URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app"))
        let now = Date()
        closed.quit(.init(bundleID: "com.apple.Music", name: "Music", url: URL(fileURLWithPath: "/System/Applications/Music.app")), at: now)
        closed.closed(URL(fileURLWithPath: "/Applications"), in: finder, at: now)
        closed.closed(URL(fileURLWithPath: "/tmp/Lecture notes.txt"), in: textEdit, at: now)
    }
}
