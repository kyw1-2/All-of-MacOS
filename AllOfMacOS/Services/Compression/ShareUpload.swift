import AOMCore
import AppKit
import Darwin
import UniformTypeIdentifiers

/// Automatic uploads also depend on the folder and link policy, which can
/// change without requiring a new Keychain entry.
struct RemoteUploadScope: Equatable {
    private let id: UUID
    private let account: RemoteCredentialScope
    private let folder: Data
    private let publicBase: Data?
    private let linkDays: Int?

    init(_ connection: RemoteConnection) {
        id = connection.id
        account = RemoteCredentialScope(connection)
        folder = Data(connection.rootPath.utf8)
        publicBase = connection.publicBaseURL.map { Data($0.utf8) }
        linkDays = connection.signedLinkDays
    }

    func isSelected(_ choice: String?, in profiles: [RemoteConnection]) -> Bool {
        guard choice == id.uuidString else { return false }
        let matches = profiles.filter { $0.id == id }
        return matches.count == 1 && self == RemoteUploadScope(matches[0])
    }
}

enum ShareUpload {
    static let captureDestinationKey = "AOMCaptureShareConnection"
    static let clipboardEnabledKey = "AOMCompressClipboardImages"
    static let imageFormatKey = "AOMCompressionImageFormat"

    enum Failure: LocalizedError {
        case missingDestination, invalidPublicURL
        var errorDescription: String? {
            switch self {
            case .missingDestination: "Choose an upload destination in Files → Remote & Sync."
            case .invalidPublicURL: "Set a valid HTTPS public base URL or enable S3 signed links for this connection."
            }
        }
    }

    static func publicURL(base: String, relativePath: String) -> URL? {
        guard var url = URLComponents(string: base), url.scheme?.lowercased() == "https",
              url.host?.isEmpty == false, url.user == nil, url.password == nil,
              url.query == nil, url.fragment == nil else { return nil }
        let parts = relativePath.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else { return nil }
        let prefix = url.percentEncodedPath.hasSuffix("/") ? url.percentEncodedPath : url.percentEncodedPath + "/"
        url.percentEncodedPath = prefix + parts.map { S3Signer.encode(String($0)) }.joined(separator: "/")
        return url.url
    }

    /// Where a file goes, under a name nobody can guess, and the link to it.
    static func target(_ name: String, connection: RemoteConnection, folder: String? = nil,
                       client: any RemoteClient) throws -> (path: String, link: URL) {
        let root = RemotePath.folder(RemotePath.start(connection.rootPath))
        let destination = folder.map { RemotePath.folder($0) } ?? root
        guard destination.hasPrefix(root) else { throw Failure.invalidPublicURL }
        let path = RemotePath.join(destination, String(UUID().uuidString.prefix(12)) + "-" + name)
        let relative = String(path.dropFirst(root.count))
        let link: URL
        if let days = connection.signedLinkDays, days > 0, let s3 = client as? S3Client,
           let signed = s3.shareURL(path: path, seconds: min(days, 7) * 86_400) {
            link = signed
        } else if let base = connection.publicBaseURL, let url = publicURL(base: base, relativePath: relative) {
            link = url
        } else if connection.signedLinkDays == nil, let s3 = client as? S3Client,
                  s3.endpoint.scheme?.lowercased() == "https" {
            link = s3.url(key: String(path.drop(while: { $0 == "/" })))
        } else {
            throw Failure.invalidPublicURL
        }
        return (path, link)
    }

    static func upload(_ file: URL, connection: RemoteConnection) async throws -> URL {
        let client = try RemoteClients.make(connection)
        let target = try target(file.lastPathComponent, connection: connection, client: client)
        try await client.upload(file, to: target.path)
        return target.link
    }

    @MainActor
    static func afterCapture(_ capture: CaptureResult) {
        guard !PresetManager.isUIPreview, !PresetManager.isRunningTests,
              let id = UserDefaults.standard.string(forKey: captureDestinationKey), !id.isEmpty else { return }
        guard let destination = RemoteFilesModel.shared.connections.first(where: { $0.id.uuidString == id }) else {
            GestureHUD.shared.show(title: "Capture Upload Failed", detail: Failure.missingDestination.localizedDescription)
            return
        }
        Task {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            do {
                let file = try await ScreenCaptureService.shared.writeToDiskAsync(capture, directory: directory)
                // Encoding can outlive the user's choice. Recheck immediately
                // before submitting; this does not revoke a transfer in progress.
                guard RemoteUploadScope(destination).isSelected(
                    UserDefaults.standard.string(forKey: captureDestinationKey),
                    in: RemoteFilesModel.shared.connections) else { return }
                let link = try await upload(file, connection: destination)
                _ = TextActionPasteboard.copy(link.absoluteString)
                GestureHUD.shared.show(title: "Capture Link Copied", detail: "Link on the clipboard")
            } catch {
                GestureHUD.shared.show(title: "Capture Upload Failed", detail: ConnectFailureReason.describe(error))
            }
        }
    }

    private static var imageFormat: CompressionEngine.ImageFormat {
        CompressionEngine.ImageFormat(rawValue: UserDefaults.standard.string(forKey: imageFormatKey) ?? "") ?? .heic
    }

    /// The smaller copy, or the file itself where there is none.
    static func compressed(_ file: URL) async throws -> URL {
        do { return try await CompressionEngine.compressedCopy(of: file, format: imageFormat) } catch CompressionEngine.Failure.notSmaller { return file }
    }

    @MainActor
    static func compressFiles(_ files: [URL]) async -> [URL] {
        let format = imageFormat
        var results: [URL] = []
        var failures: [String] = []
        for file in files {
            do { results.append(try await CompressionEngine.compressedCopy(of: file, format: format)) } catch {
                failures.append("\(file.lastPathComponent): \(ConnectFailureReason.describe(error))")
            }
        }
        GestureHUD.shared.show(title: results.isEmpty ? "Compression" : "Compressed \(results.count)",
                               detail: failures.first ?? results.first?.lastPathComponent ?? "")
        return results
    }
}

@MainActor
final class ClipboardImageOptimizer {
    static let shared = ClipboardImageOptimizer()
    nonisolated static let originals = AOMSupportDirectory.folder("Compressed Originals")
    nonisolated static let originalsLifetime: TimeInterval = 7 * 24 * 60 * 60

    /// Only a plain image copy is rewritten. An item that also carries other
    /// flavors (a Keynote shape, a web image's HTML, a file) keeps them all —
    /// replacing it with bare image data would lose what the app copied.
    nonisolated static func isPlainImage(_ types: [String]) -> Bool {
        !types.isEmpty && types.allSatisfy { UTType($0)?.conforms(to: .image) == true }
    }

    /// Says when the next one is old enough; nil when none is left.
    @discardableResult
    nonisolated static func pruneOriginals(now: Date = Date(), in directory: URL = originals) -> Date? {
        let flags = O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW
        let parent = open(directory.deletingLastPathComponent().path, flags)
        guard parent >= 0 else { return nil }
        defer { close(parent) }
        let root = openat(parent, directory.lastPathComponent, flags)
        guard root >= 0 else { return nil }
        guard let stream = fdopendir(root) else { close(root); return nil }
        defer { closedir(stream) }
        var home = stat(), folder = stat()
        guard fstat(parent, &home) == 0, fstat(root, &folder) == 0, home.st_dev == folder.st_dev else { return nil }
        var next: Date?
        while let entry = readdir(stream) {
            let length = Int(entry.pointee.d_namlen)
            let name = withUnsafePointer(to: &entry.pointee.d_name) {
                $0.withMemoryRebound(to: CChar.self, capacity: length + 1) { String(validatingUTF8: $0) }
            }
            var file = stat()
            guard let name, fstatat(root, name, &file, AT_SYMLINK_NOFOLLOW) == 0,
                  file.st_mode & S_IFMT == S_IFREG, file.st_dev == folder.st_dev, file.st_ino == entry.pointee.d_ino else { continue }
            let modified = file.st_mtimespec
            let date = Date(timeIntervalSince1970: Double(modified.tv_sec) + Double(modified.tv_nsec) / 1e9)
            let expiry = date.addingTimeInterval(originalsLifetime)
            if expiry > now {
                next = min(next ?? expiry, expiry)
            } else {
                _ = unlinkat(root, name, 0)
            }
        }
        return next
    }

    private nonisolated static let isPruning = AOMLocked(false)

    /// 9.2 (re-review 04-12): an original is deleted when its week is over,
    /// also with the option turned off. That waited for the next picture.
    nonisolated static func keepPruning(after delay: TimeInterval) {
        guard isPruning.withValue({ let first = !$0; $0 = true; return first }) else { return }
        DispatchQueue.global(qos: .utility).asyncAfter(wallDeadline: .now() + delay) {
            isPruning.value = false
            if let next = pruneOriginals() { keepPruning(after: max(3_600, next.timeIntervalSinceNow)) }
        }
    }

    /// The plain image on the clipboard, read off the main thread: it can be 80
    /// MB, and the app it comes from may have to make it first (9.2, re-review 04-13).
    private nonisolated static func plainImage(version: Int) async -> (data: Data, type: String)? {
        await Task.detached(priority: .utility) {
            let board = NSPasteboard(name: .general)
            guard board.changeCount == version, let items = board.pasteboardItems, items.count == 1, let item = items.first,
                  isPlainImage(item.types.map(\.rawValue)),
                  let type = [NSPasteboard.PasteboardType.png, .tiff, .init("public.jpeg")].first(where: { item.types.contains($0) }),
                  let data = item.data(forType: type), (1_000_000...80_000_000).contains(data.count), board.changeCount == version else { return nil }
            return (data, type.rawValue)
        }.value
    }
    private var timer: Timer?
    private var lastChange = 0
    private var pending: Task<Void, Never>?
    private var changeObserver: NSObjectProtocol?
    private var samplingObserver: NSObjectProtocol?

    /// 8.19 perf: while Clipboard History samples the pasteboard (the
    /// default), this listens to its change signal instead of running a
    /// second 0.5 s poll of its own; the timer is only the fallback while the
    /// history is off or stopped.
    func refresh() {
        stop()
        guard !PresetManager.isRunningTests, !PresetManager.isUIPreview else { return }
        Self.keepPruning(after: 90)
        guard UserDefaults.standard.bool(forKey: ShareUpload.clipboardEnabledKey) else { return }
        lastChange = NSPasteboard.general.changeCount
        samplingObserver = NotificationCenter.default.addObserver(
            forName: ClipboardStore.samplingDidChange, object: ClipboardStore.shared, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.followSampler() }
        }
        followSampler()
    }

    private func followSampler() {
        if ClipboardStore.shared.samplesQuickly {
            timer?.invalidate()
            timer = nil
            guard changeObserver == nil else { return }
            changeObserver = NotificationCenter.default.addObserver(
                forName: ClipboardStore.pasteboardDidChange, object: ClipboardStore.shared, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.poll() }
            }
        } else {
            if let changeObserver { NotificationCenter.default.removeObserver(changeObserver) }
            changeObserver = nil
            guard timer == nil else { return }
            let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.poll() }
            }
            timer.tolerance = 0.15
            self.timer = timer
            RunLoop.main.add(timer, forMode: .common)
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        for observer in [changeObserver, samplingObserver].compactMap({ $0 }) {
            NotificationCenter.default.removeObserver(observer)
        }
        changeObserver = nil
        samplingObserver = nil
        pending?.cancel()
        pending = nil
    }

    private static var replacementIsAllowed: Bool {
        !ClipboardStore.shared.paused && !InputSourceBadge.screenIsLocked && AutomationGate.isOn
    }

    private func poll() {
        guard UserDefaults.standard.bool(forKey: ShareUpload.clipboardEnabledKey) else { stop(); return }
        let pasteboard = NSPasteboard.general
        let version = pasteboard.changeCount
        guard version != lastChange else { return }
        lastChange = version
        pending?.cancel()
        guard Self.replacementIsAllowed else { return }
        pending = Task {
            guard let (data, rawType) = await Self.plainImage(version: version), !Task.isCancelled,
                  let result = try? await CompressionEngine.clipboardImage(data),
                  !Task.isCancelled, pasteboard.changeCount == version, Self.replacementIsAllowed else { return }
            let type = NSPasteboard.PasteboardType(rawType)
            let sourceExtension = UTType(rawType)?.preferredFilenameExtension ?? "image"
            let directory = Self.originals
            let saved: URL
            do {
                saved = try await Task.detached(priority: .utility) {
                    Self.keepPruning(after: 60)
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                    let output = directory.appendingPathComponent(UUID().uuidString).appendingPathExtension(sourceExtension)
                    try data.write(to: output, options: .atomic)
                    return output
                }.value
            } catch { return }
            guard !Task.isCancelled, pasteboard.changeCount == version, Self.replacementIsAllowed,
                  UserDefaults.standard.bool(forKey: ShareUpload.clipboardEnabledKey) else {
                try? FileManager.default.removeItem(at: saved)
                return
            }
            let replacement = NSPasteboardItem()
            replacement.setData(result.data, forType: .init(result.type.identifier))
            // 7.27: the original is already in hand (`data`), so it is not
            // snapshotted again (a second copy of up to 80 MB); and the history
            // skips this write, so it does not keep the image twice.
            let releaseHistory = ClipboardStore.shared.beginInternalSuppression()
            defer { releaseHistory() }
            pasteboard.clearContents()
            guard pasteboard.writeObjects([replacement]) else {
                let original = NSPasteboardItem()
                original.setData(data, forType: type)
                pasteboard.clearContents()
                pasteboard.writeObjects([original])
                lastChange = pasteboard.changeCount
                return
            }
            lastChange = pasteboard.changeCount
            let reduction = Int((1 - Double(result.data.count) / Double(data.count)) * 100)
            GestureHUD.shared.show(title: "Clipboard Image Compressed", detail: "\(reduction)% smaller · Original saved")
        }
    }
}
