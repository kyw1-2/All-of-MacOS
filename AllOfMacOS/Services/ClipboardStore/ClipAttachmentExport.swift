import AOMCore
import AppKit
import Combine
import Darwin
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Explicitly creates a fresh attachment, never a paste operation. The intent
/// retains only the library item identity, version and lifetime, not its bytes.
enum ClipAttachmentFormat: String, CaseIterable, Identifiable, Sendable {
    case text, markdown, png, jpeg
    var id: Self { self }
    var title: String {
        switch self {
        case .text: "Plain text (UTF-8)"
        case .markdown: "Markdown (UTF-8)"
        case .png: "PNG"
        case .jpeg: "JPEG"
        }
    }
    var suffix: String {
        switch self { case .text: "txt"; case .markdown: "md"; case .png: "png"; case .jpeg: "jpg" }
    }
    var type: UTType {
        switch self { case .text: .plainText; case .markdown: UTType("net.daringfireball.markdown") ?? .plainText; case .png: .png; case .jpeg: .jpeg }
    }
    var image: Bool { self == .png || self == .jpeg }
}

enum ClipAttachmentExport {
    static let maximumItems = 16
    static let maximumBytes = 32 << 20
    static let maximumPixels = 40_000_000

    enum Failure: LocalizedError, Equatable {
        case changed, privateClip, unsupported, tooLarge, existing, cannotWrite
        var errorDescription: String? {
            switch self {
            case .changed: "The clipboard selection changed or the review closed. Choose it again."
            case .privateClip: "Protected, hidden, one-time or potentially secret clipboard items cannot become attachments."
            case .unsupported: "This clipboard item or image format cannot be exported."
            case .tooLarge: "The attachment exceeds the size limit."
            case .existing: "A file already has that name. Choose another name."
            case .cannotWrite: "The attachment could not be saved."
            }
        }
    }

    static func formats(_ entry: ClipboardEntry) -> [ClipAttachmentFormat] {
        guard entry.fileURLs.isEmpty else { return [] }
        if entry.kind == .image { return [.png, .jpeg] }
        if entry.kind == .text, entry.text != nil { return [.text, .markdown] }
        if entry.kind == .link, entry.text != nil { return [.text] }
        return []
    }

    /// Generic names do not expose clipboard contents to a file receiver
    /// before it has accepted the drag. No path separators or hidden leaves.
    static func filename(_ format: ClipAttachmentFormat, index: Int, count: Int) -> String {
        (format.image ? "Clipboard Image" : "Clipboard Text") + (count > 1 ? " \(index + 1)" : "") + "." + format.suffix
    }

    static func validLeaf(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && !name.hasPrefix(".") &&
        !name.contains("/") && !name.contains(":") && !name.contains("\\") &&
        name.utf8.count <= 240 && !name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
    }

    static func allows(_ entry: ClipboardEntry, locked: Set<UUID>, hidden: Bool, excluded: Bool, at now: Date) -> Bool {
        guard !hidden, !excluded, !entry.pastesOnce, !entry.hasExpired(at: now),
              entry.pinboardIDs.isDisjoint(with: locked), !formats(entry).isEmpty,
              entry.items.allSatisfy({ Set($0.keys).isDisjoint(with: AOMPasteboardPrivacy.markerTypes) }),
              entry.byteCount <= maximumBytes else { return false }
        return true
    }

    /// Explicit request only. Bounded block before decoding, no OCR or network.
    /// The new image contains raster pixels, not the original metadata or
    /// editable layers. Animated images are not silently flattened.
    static func payload(_ entry: ClipboardEntry, format: ClipAttachmentFormat) throws -> Data {
        guard formats(entry).contains(format) else { throw Failure.unsupported }
        guard entry.byteCount <= maximumBytes else { throw Failure.tooLarge }
        guard !ClipboardSecretScanner.containsSecret(entry) else { throw Failure.privateClip }
        try Task.checkCancellation()
        if !format.image {
            guard let text = entry.text, text.utf8.count <= maximumBytes else { throw Failure.tooLarge }
            return Data(text.utf8)
        }
        guard let raw = entry.imageData(caching: false), raw.count <= maximumBytes,
              let hinted = entry.imageType, let expected = UTType(hinted),
              let source = CGImageSourceCreateWithData(raw as CFData, nil),
              let detected = CGImageSourceGetType(source), let actual = UTType(detected as String),
              actual.conforms(to: expected), CGImageSourceGetCount(source) == 1,
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let height = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue, width > 0, height > 0 else {
            throw Failure.unsupported
        }
        guard width <= maximumPixels / height else { throw Failure.tooLarge }
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(width, height)
        ] as CFDictionary) else { throw Failure.unsupported }
        try Task.checkCancellation()
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, format.type.identifier as CFString, 1, nil) else {
            throw Failure.unsupported
        }
        CGImageDestinationAddImage(destination, image, format == .jpeg
            ? [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary : nil)
        guard CGImageDestinationFinalize(destination), output.length <= maximumBytes else { throw Failure.tooLarge }
        return output as Data
    }

    /// The temporary leaf is exclusive, same-volume and mode 0600. A cleanup
    /// only touches the exact inode we created. Neither an existing final file
    /// nor a name that appeared while writing may be replaced.
    struct Staged: Sendable {
        let temporary: URL
        let target: URL
        let device: Int32
        let inode: UInt64
        var byteCount: Int64? = nil
        var modifiedSeconds = 0
        var modifiedNanos = 0
        var changedSeconds = 0
        var changedNanos = 0
        func ownsLeaf() -> Bool {
            var info = stat()
            return lstat(temporary.path, &info) == 0 && info.st_dev == device &&
                UInt64(info.st_ino) == inode && info.st_mode & S_IFMT == S_IFREG
        }
        func discard() { if ownsLeaf() { _ = unlink(temporary.path) } }
        func publish() throws {
            var info = stat()
            guard ownsLeaf(), lstat(temporary.path, &info) == 0,
                  info.st_dev == device, UInt64(info.st_ino) == inode,
                  byteCount == info.st_size, info.st_mtimespec.tv_sec == modifiedSeconds,
                  info.st_mtimespec.tv_nsec == modifiedNanos, info.st_ctimespec.tv_sec == changedSeconds,
                  info.st_ctimespec.tv_nsec == changedNanos else { throw Failure.changed }
            do { try AOMFileSlot.nameNew(temporary.path, target.path) }
            catch let error as POSIXError where error.code == .EEXIST { throw Failure.existing }
            catch { throw Failure.cannotWrite }
        }
    }

    static func stage(_ bytes: Data, at target: URL) throws -> Staged {
        guard target.isFileURL, validLeaf(target.lastPathComponent), bytes.count <= maximumBytes else { throw Failure.cannotWrite }
        let temporary = AOMFileSlot(target).staged()
        let fd = open(temporary.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, mode_t(0o600))
        guard fd >= 0 else { throw Failure.cannotWrite }
        defer { close(fd) }
        var file = stat()
        guard fstat(fd, &file) == 0 else { throw Failure.cannotWrite }
        var staged = Staged(temporary: temporary, target: target, device: file.st_dev, inode: UInt64(file.st_ino))
        do {
            try bytes.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) in
                var offset = 0
                while offset < buffer.count {
                    try Task.checkCancellation()
                    let written = Darwin.write(fd, buffer.baseAddress!.advanced(by: offset), min(buffer.count - offset, 1 << 20))
                    if written < 0, errno == EINTR { continue }
                    guard written > 0 else { throw Failure.cannotWrite }
                    offset += written
                }
            }
            guard fsync(fd) == 0, fstat(fd, &file) == 0,
                  file.st_size == Int64(bytes.count), staged.ownsLeaf() else { throw Failure.cannotWrite }
            staged.byteCount = file.st_size
            staged.modifiedSeconds = file.st_mtimespec.tv_sec
            staged.modifiedNanos = file.st_mtimespec.tv_nsec
            staged.changedSeconds = file.st_ctimespec.tv_sec
            staged.changedNanos = file.st_ctimespec.tv_nsec
            try Task.checkCancellation()
            return staged
        } catch { staged.discard(); throw error }
    }
}

/// A tool-window/drag-scoped authorization. All library and privacy checks
/// are main-actor reads; actual encoding and staging run away from the UI.
@MainActor
final class ClipAttachmentSession: ObservableObject {
    struct Entry: Identifiable {
        let intent: ClipboardLibraryIntent
        let formats: [ClipAttachmentFormat]
        var id: UUID { intent.id }
    }

    let entries: [Entry]
    private weak var store: ClipboardStore?
    private var active = true
    private static var running = 0

    init?(_ selection: [ClipboardEntry], store: ClipboardStore) {
        guard !selection.isEmpty, selection.count <= ClipAttachmentExport.maximumItems,
              selection.allSatisfy({ !ClipAttachmentExport.formats($0).isEmpty }) else { return nil }
        self.entries = selection.map { Entry(intent: .init($0), formats: ClipAttachmentExport.formats($0)) }
        self.store = store
    }

    func invalidate() { active = false }
    func live(_ item: Entry) -> ClipboardEntry? {
        guard active, AOMScreenUse.shared.isInUse, !ScreenLock.isLocked, let store,
              let entry = item.intent.resolve(store.entries.first(where: { $0.id == item.id }), matchingBoards: true),
              ClipAttachmentExport.allows(entry, locked: store.lockedBoardIDs,
                  hidden: ClipboardVeil.hides(entry), excluded: store.settings.excludes(entry.sourceBundleID), at: Date()) else { return nil }
        return entry
    }

    func save(_ item: Entry, format: ClipAttachmentFormat, to target: URL) async throws {
        // File promise receivers may request several files concurrently. Limit
        // actual encoders, not just their delegate queue, to two.
        while Self.running >= 2 {
            guard active else { throw ClipAttachmentExport.Failure.changed }
            try await Task.sleep(for: .milliseconds(50))
        }
        try Task.checkCancellation()
        guard let entry = live(item), item.formats.contains(format) else { throw ClipAttachmentExport.Failure.changed }
        Self.running += 1
        defer { Self.running -= 1 }
        let worker = Task.detached(priority: .userInitiated) { [weak self] in
            let staged = try ClipAttachmentExport.stage(ClipAttachmentExport.payload(entry, format: format), at: target)
            defer { staged.discard() }
            try Task.checkCancellation()
            let coordinator = NSFileCoordinator(filePresenter: nil)
            let result = AOMLocked<Result<Void, Error>?>(nil)
            var coordinationError: NSError?
            coordinator.coordinate(writingItemAt: target, options: [], error: &coordinationError) { coordinated in
                result.value = Result {
                    try Task.checkCancellation()
                    // The receiver's exact destination was approved; refuse
                    // a different coordinated path instead of writing elsewhere.
                    guard coordinated.standardizedFileURL == target.standardizedFileURL else {
                        throw ClipAttachmentExport.Failure.changed
                    }
                    let check = { @MainActor in
                        guard let latest = self?.live(item) else { return false }
                        return latest.recognizedText == entry.recognizedText && latest.title == entry.title
                    }
                    // Coordination and all filesystem operations are off UI.
                    // Read live authorization immediately after coordination,
                    // before publishing, without waiting on a main-actor file write.
                    let allowed = Thread.isMainThread ? MainActor.assumeIsolated(check)
                        : DispatchQueue.main.sync { MainActor.assumeIsolated(check) }
                    guard allowed else { throw ClipAttachmentExport.Failure.changed }
                    try Task.checkCancellation()
                    try staged.publish()
                }
            }
            if let final = result.value { return try final.get() }
            if let coordinationError { throw coordinationError }
            throw ClipAttachmentExport.Failure.cannotWrite
        }
        try await withTaskCancellationHandler(operation: { try await worker.value }, onCancel: { worker.cancel() })
    }
}
