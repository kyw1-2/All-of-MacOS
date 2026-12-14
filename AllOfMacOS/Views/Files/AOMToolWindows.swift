import AOMCore
import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// 7.5: the windows the file tools open (ZIP contents, Compare PDFs,
/// Compare Folders). Each is an ordinary window, so several can be open
/// beside the app; asking for one that is open brings it forward.
@MainActor
final class AOMToolWindows: NSObject, NSWindowDelegate {
    static let shared = AOMToolWindows()
    private var windows: [String: NSWindow] = [:]

    /// Opens `content` in a window keyed by `key` (a file path, or a new id
    /// for one more window of the kind).
    func show<Content: View>(_ key: String, title: String, size: NSSize, minSize: NSSize, autosave: String,
                             @ViewBuilder content: () -> Content) {
        if let window = windows[key] {
            AOMOverlayActivation.activateForOverlay()
            window.makeKeyAndOrderFront(nil)
            return
        }
        let hosting = NSHostingController(rootView: content().background(AOMColor.canvas))
        let window = NSWindow(contentViewController: hosting)
        window.title = title
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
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
        }
        window.delegate = self
        windows[key] = window
        AOMOverlayActivation.activateForOverlay()
        window.makeKeyAndOrderFront(nil)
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

    /// Brings the window forward when it is open.
    func focus(_ key: String) -> Bool {
        guard let window = windows[key] else { return false }
        AOMOverlayActivation.activateForOverlay()
        window.makeKeyAndOrderFront(nil)
        return true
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
        let panel = NSOpenPanel()
        panel.message = message
        panel.allowsMultipleSelection = multiple
        panel.canChooseDirectories = folders
        panel.canChooseFiles = files
        if !contentTypes.isEmpty { panel.allowedContentTypes = contentTypes }
        AOMOverlayActivation.activateForOverlay()
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return nil }
        return panel.urls
    }

    /// Extract from ZIP: the archive's entries to search and pick from.
    static func openZip(_ url: URL? = nil) {
        guard let archive = url ?? pick("Choose a ZIP archive; pick the files you need from it.", types: ["zip"])?.first else { return }
        guard !AOMToolWindows.shared.focus("zip:" + archive.path) else { return }
        ZipExtractModel.sweepOldPreviews()
        let model = ZipExtractModel(archive: archive)
        AOMToolWindows.shared.show("zip:" + archive.path, title: archive.lastPathComponent, size: NSSize(width: 760, height: 560),
                                   minSize: NSSize(width: 560, height: 380), autosave: "AOMZipWindow") {
            ZipExtractView(model: model)
        }
        model.load()
    }

    /// Compare PDFs: two PDFs side by side. With fewer than two given, the rest are asked for.
    static func comparePDFs(_ urls: [URL] = []) {
        var files = Array(urls.prefix(2))
        if files.count < 2 {
            guard let picked = pick(files.isEmpty ? "Choose two PDFs to read side by side (⌘-click the second)." : "Choose the PDF to compare with \(files[0].lastPathComponent).",
                                    types: ["pdf"], multiple: files.isEmpty) else { return }
            files += picked
        }
        showPDFComparison(files)
    }

    private static func showPDFComparison(_ files: [URL]) {
        let model = PDFCompareModel()
        if let first = files.first { model.open(first, side: .left) }
        if files.count > 1 { model.open(files[1], side: .right) }
        AOMToolWindows.shared.show("pdf:" + UUID().uuidString, title: "Compare PDFs", size: NSSize(width: 1180, height: 780),
                                   minSize: NSSize(width: 760, height: 480), autosave: "AOMPDFCompareWindow") {
            PDFCompareView(model: model)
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
        case "compare": compareFiles(urls)
        case "twofactor":
            AOMToolWindows.shared.show("twofactor-preview", title: "2FA Codes", size: NSSize(width: 520, height: 580),
                                       minSize: NSSize(width: 440, height: 420), autosave: "AOMTwoFactorPreview") {
                TwoFactorView(vault: TwoFactorVault.previewSample())
            }
        case "pdfs": comparePDFs(urls)
        case "pdf-empty": showPDFComparison([])
        case "cheat-empty": GestureHUD.shared.showCheatSheet(triggers: [], bundleID: "com.apple.Safari")
        case "folders": compareFolders(urls)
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

    /// Compare Folders: what one folder has that the other doesn't.
    /// 7.23: the two-pane browser; one window, brought forward when open.
    static func dualPane() {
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

    static func compareFolders(_ urls: [URL] = []) {
        let model = FolderCompareModel()
        model.left = urls.first
        model.right = urls.count > 1 ? urls[1] : nil
        AOMToolWindows.shared.show("folders:" + UUID().uuidString, title: "Compare Folders", size: NSSize(width: 960, height: 640),
                                   minSize: NSSize(width: 680, height: 420), autosave: "AOMFolderCompareWindow") {
            FolderCompareView(model: model)
        }
        if model.left != nil, model.right != nil { model.compare() }
    }
}
