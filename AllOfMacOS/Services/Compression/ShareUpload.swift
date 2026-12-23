import AOMCore
import AppKit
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

    static func upload(_ file: URL, connection: RemoteConnection, folder: String? = nil) async throws -> URL {
        let client = try RemoteClients.make(connection)
        let root = connection.rootPath.isEmpty ? "/" : RemotePath.folder(connection.rootPath)
        let destination = folder.map { RemotePath.folder($0) } ?? root
        guard destination.hasPrefix(root) else { throw Failure.invalidPublicURL }
        let filename = String(UUID().uuidString.prefix(12)) + "-" + file.lastPathComponent
        let path = RemotePath.join(destination, filename)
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
        try await client.upload(file, to: path)
        return link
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

    @MainActor
    static func compressFiles(_ files: [URL], to destination: RemoteConnection? = nil, folder: String? = nil) async -> [URL] {
        let raw = UserDefaults.standard.string(forKey: imageFormatKey) ?? ""
        let format = CompressionEngine.ImageFormat(rawValue: raw) ?? .heic
        var results: [URL] = []
        var links: [URL] = []
        var failures: [String] = []
        for file in files {
            do {
                let output = try await CompressionEngine.compressedCopy(of: file, format: format)
                results.append(output)
                if let destination { links.append(try await upload(output, connection: destination, folder: folder)) }
            } catch CompressionEngine.Failure.notSmaller {
                if let destination {
                    do { links.append(try await upload(file, connection: destination, folder: folder)) }
                    catch { failures.append("\(file.lastPathComponent): \(ConnectFailureReason.describe(error))") }
                } else {
                    failures.append("\(file.lastPathComponent): \(CompressionEngine.Failure.notSmaller.localizedDescription)")
                }
            } catch {
                failures.append("\(file.lastPathComponent): \(ConnectFailureReason.describe(error))")
            }
        }
        if !links.isEmpty { TextActionPasteboard.copy(links.map(\.absoluteString).joined(separator: "\n")) }
        GestureHUD.shared.show(title: links.isEmpty ? (results.isEmpty ? "Compression" : "Compressed \(results.count)")
                                : "Copied \(links.count) Upload Link\(links.count == 1 ? "" : "s")",
                               detail: failures.first ?? (!links.isEmpty ? "Links on the clipboard" : results.first?.lastPathComponent ?? ""))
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
        let manager = FileManager.default
        let entries = (try? manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return entries.compactMap { entry in
            guard let date = try? entry.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate else { return nil }
            if now.timeIntervalSince(date) < originalsLifetime { return date.addingTimeInterval(originalsLifetime) }
            try? manager.removeItem(at: entry)
            return nil
        }.min()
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
