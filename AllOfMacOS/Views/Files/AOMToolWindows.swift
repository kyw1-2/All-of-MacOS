import AOMCore
import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// 7.5: the windows the file tools open (ZIP contents, Compare, Archives…). Each is an ordinary window, so several can be open
/// beside the app; asking for one that is open brings it forward.
@MainActor
final class AOMToolWindows: NSObject, NSWindowDelegate {
    static let shared = AOMToolWindows()
    private var windows: [String: NSWindow] = [:]

    /// Opens `content` in a window keyed by `key` (a file path, or a new id
    /// for one more window of the kind).
    /// `bridgesToolbar`: the content's `.toolbar` items (a page's search and
    /// buttons) go into the window's toolbar.
    func show<Content: View>(_ key: String, title: String, size: NSSize, minSize: NSSize, autosave: String,
                             bridgesToolbar: Bool = false, @ViewBuilder content: () -> Content) {
        if let window = windows[key] {
            AOMOverlayActivation.present(window)
            return
        }
        let hosting = NSHostingController(rootView: content().modifier(AOMToolWindowRoot(hasToolbar: bridgesToolbar)))
        if bridgesToolbar { hosting.sceneBridgingOptions = [.toolbars] }
        let window = NSWindow(contentViewController: hosting)
        window.title = title
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        // One ground from the title down; the system's strip is another grey with a line under it.
        window.titlebarAppearsTransparent = !bridgesToolbar
        window.backgroundColor = AOMThemePalette.dynamic(.canvas)
        window.setContentSize(size)
        window.minSize = minSize
        window.isReleasedWhenClosed = false
        // A saved frame wins; otherwise centred, or offset from a window of the tools already open.
        let restored = window.setFrameUsingName(autosave)
        window.setFrameAutosaveName(autosave)
        if !restored, let last = windows.values.first {
            window.setFrameTopLeftPoint(NSPoint(x: last.frame.minX + 24, y: last.frame.maxY - 24))
        } else if !restored {
            window.center()
        } else {
            // 9.3.1: windows of one kind share the frame that is kept. A second
            // ZIP or comparison came up exactly over the first.
            let own = NSPoint(x: window.frame.minX, y: window.frame.maxY)
            let place = Self.free(own, among: windows.values.map { NSPoint(x: $0.frame.minX, y: $0.frame.maxY) })
            if place != own { window.setFrameTopLeftPoint(place) }
        }
        window.delegate = self
        windows[key] = window
        AOMOverlayActivation.present(window)
    }

    /// Pure: the top left corner for a window that would lie over one of `others`.
    static func free(_ corner: NSPoint, among others: [NSPoint]) -> NSPoint {
        var place = corner
        while others.contains(where: { abs($0.x - place.x) < 12 && abs($0.y - place.y) < 12 }) {
            place.x += 24
            place.y -= 24
        }
        return place
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow,
              let key = windows.first(where: { $0.value === window })?.key else { return }
        windows[key] = nil
        // 7.29 (audit §2.4): the SwiftUI tree goes with the window even if
        // AppKit keeps the closed window a moment longer.
        DispatchQueue.main.async { window.contentViewController = nil }
    }

    func close(_ key: String) { windows[key]?.close() }

    /// 9.4: open and not covered all over, so what keeps itself up to date rests
    /// while nobody can see it.
    func isSeen(_ key: String) -> Bool { windows[key]?.occlusionState.contains(.visible) ?? false }

    /// Brings the window forward when it is open.
    func focus(_ key: String) -> Bool {
        guard let window = windows[key] else { return false }
        AOMOverlayActivation.present(window)
        return true
    }
}

/// A tool window's content on the page's ground with the page's buttons; with
/// a toolbar in the window its items keep the system's.
private struct AOMToolWindowRoot: ViewModifier {
    let hasToolbar: Bool

    func body(content: Content) -> some View {
        Group {
            if hasToolbar { content } else { content.aomButtonDefaults() }
        }
        .background(AOMColor.canvas)
    }
}

/// A flag one thread sets and another reads (Stop buttons).
final class AOMCancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isSet: Bool { lock.lock(); defer { lock.unlock() }; return value }
    func set() { lock.lock(); value = true; lock.unlock() }
}

/// 7.5: how the file tools open their windows, from the Files page, the
/// shelf and the launcher alike.
@MainActor
enum AOMFileToolsLauncher {
    static func pick(_ message: String, types: [String], multiple: Bool = false, directories: Bool = false) -> [URL]? {
        pick(message, contentTypes: types.compactMap { UTType(filenameExtension: $0) }, multiple: multiple,
             files: !directories, folders: directories)
    }

    /// 7.30 (modularization): the one open panel the file tools use — files,
    /// folders or both, by content type. Archives, Convert Media and Compare
    /// Files built their own.
    static func pick(_ message: String, contentTypes: [UTType], multiple: Bool = false,
                     files: Bool = true, folders: Bool = false) -> [URL]? {
        let panel = AOMFilePicker.open(files: files, folders: folders, multiple: multiple, message: message)
        if !contentTypes.isEmpty { panel.allowedContentTypes = contentTypes }
        guard AOMOverlayActivation.runModal(panel) == .OK, !panel.urls.isEmpty else { return nil }
        return panel.urls
    }

    /// Extract from ZIP: the archive's entries to search and pick from.
    static func openZip(_ url: URL? = nil) {
        guard let archive = url ?? pick("Choose a ZIP archive; pick the files you need from it.", types: ["zip"])?.first else { return }
        guard !AOMToolWindows.shared.focus("zip:" + archive.path) else { return }
        ZipExtractModel.sweepOldPreviews()
        if let working = ZipExtractModel.working[archive] { return show(working) }
        let model = ZipExtractModel(archive: archive)
        show(model)
        model.load()
    }

    static func show(_ model: ZipExtractModel) {
        AOMToolWindows.shared.show("zip:" + model.archive.path, title: model.archive.lastPathComponent, size: NSSize(width: 760, height: 560),
                                   minSize: NSSize(width: 640, height: 420), autosave: "AOMZipWindow") {
            ZipExtractView(model: model)
        }
    }

    /// UI preview only: opens one tool on the files named.
    static func preview(_ value: String) {
        let parts = value.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return }
        let urls = parts[1].split(separator: "|").map { URL(fileURLWithPath: String($0)) }
        switch parts[0] {
        case "zip": openZip(urls.first)
        // 7.30: the four tool windows of the design pass, with sample files.
        case "archives": archives(urls.first)
        case "convert": convertMedia(urls)
        case "fit": fitToSize(urls)
#if DEBUG || AOM_INTERNAL_PREVIEWS
        case "submission": submissionSample(parts[1])
        case "receipts": receiptSample()
        case "reminder": FileReminders.pick(.file(URL(fileURLWithPath: "/Sample Files/계약서_초안_검토용.pdf")))
        case "quote":
            CopyWithSource.ask("Good tools disappear into the work.\n좋은 도구는 일 속으로 사라진다.",
                               source: parts[1] == "unknown" ? nil : QuoteSource(title: "디자인 메모", address: "https://example.org/notes", whole: "https://example.org/notes?id=42"), as: .markdown)
#endif
        case "compare": compareFiles(urls)
        case "twofactor":
            AOMToolWindows.shared.show("twofactor-preview", title: "2FA Codes", size: NSSize(width: 520, height: 580),
                                       minSize: NSSize(width: 440, height: 420), autosave: "AOMTwoFactorPreview") {
                TwoFactorView(vault: TwoFactorVault.previewSample())
            }
        case "pdfs": comparePDFs(urls)
        case "pdf-empty": comparePDFs()
        case "cheat-empty": GestureHUD.shared.showCheatSheet(triggers: [], bundleID: "com.apple.Safari")
        case "folders": compareFolders(urls)
        // 9.3 (U1): left, right; real drops of sample files, one that ends, one
        // with an item that is gone and one whose names are taken.
        case "panes":
            guard urls.count == 2, let files = try? FilesPaneModel.list(urls[0]).get().map(\.url), files.count > 5 else { return }
            FilesDualPaneStore.save(urls[0], side: "left")
            FilesDualPaneStore.save(urls[1], side: "right")
            dualPane()
            let queue = FilesTransferQueue.shared
            queue.add(files.suffix(2) + [urls[0].appendingPathComponent("Moved away.txt")], to: urls[1], move: false)
            queue.add(Array(files.prefix(3)), to: urls[1], move: true)
        case "storageMap":
            guard let root = urls.first else { return }
            let model = StorageMapModel(root: root)
            AOMToolWindows.shared.show("map", title: "Storage Map", size: NSSize(width: 1000, height: 640),
                                       minSize: NSSize(width: 700, height: 420), autosave: "AOMStorageMapPreview") {
                StorageMapView(model: model, onClose: {}).padding(AOMSpace.x4)
            }
            model.start()
        default: break
        }
    }

    /// 7.23: the two-pane browser; one window, brought forward when open.
    static func dualPane() {
        FilesTransferQueue.shared.open = { dualPane() }
        AOMToolWindows.shared.show("dualpane", title: "Two-Pane Browser", size: NSSize(width: 980, height: 620),
                                   minSize: NSSize(width: 640, height: 420), autosave: "AOMFilesDualPane") {
            FilesDualPaneView()
        }
    }

    /// 7.25: WebDAV / S3 / SFTP connections and a previewed sync.
    static func remoteFiles() {
        AOMToolWindows.shared.show("remote", title: "Remote & Sync", size: NSSize(width: 980, height: 680),
                                   minSize: NSSize(width: 760, height: 520), autosave: "AOMRemoteFiles") {
            RemoteFilesView(model: RemoteFilesModel.shared)
        }
    }

    /// 7.25: the System Tools sheets in windows of their own, for the launcher.
    static func backups() {
        AOMToolWindows.shared.show("backups", title: "Backups", size: NSSize(width: 640, height: 460),
                                   minSize: NSSize(width: 560, height: 360), autosave: "AOMBackupsWindow") {
            BackupSheet(model: BackupModel.shared)
        }
    }

    static func hotspotSaver() {
        AOMToolWindows.shared.show("hotspot", title: "Hotspot Saver", size: NSSize(width: 540, height: 600),
                                   minSize: NSSize(width: 480, height: 480), autosave: "AOMHotspotSaverWindow") {
            HotspotSaverSheet(model: HotspotSaver.shared)
        }
    }
}
