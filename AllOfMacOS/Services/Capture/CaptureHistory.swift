import AOMCore
import Foundation
import AppKit
import CoreGraphics
import CryptoKit
import ImageIO
import UniformTypeIdentifiers
import os

private let historyLog = AOMApp.log("capture-history")

/// One capture kept in the session history.
///
/// The pixels are resident while the entry is within the history's byte budget
/// and are lazily re-read from the managed PNG once evicted, so the overlay and
/// the annotate editor still get full fidelity on demand. A capture with no
/// managed PNG yet (the user chose "Do Nothing", or the async write is still in
/// flight) stays resident and is never evictable, so nothing is lost.
final class CaptureHistoryEntry: Identifiable {
    let id: UUID
    let kind: CaptureKind
    let capturedAt: Date
    let windowTitle: String?
    /// The file on disk, once one has been written. Nil until then.
    /// 7.53.7 (A22): setting it records which file that is.
    var fileURL: URL? {
        didSet {
            fileIdentity = fileURL.flatMap { Self.facts($0.path)?.identity }
            cachedCopy = nil
            copyRevision &+= 1
        }
    }
    /// A later rule may already have moved the intermediate name again.
    /// Carry the identity observed at commit, never adopt a new occupant.
    fileprivate func follow(_ moves: [FilesTransfer.Move]) -> Bool {
        guard var url = fileURL, var identity = fileIdentity else { return false }
        var changed = false
        for step in moves {
            guard let move = step.matching(url.path), let next = move.destination(for: url) else { continue }
            if next.path == move.to.path {
                guard move.sourceIdentity == identity, let made = move.identity else { continue }
                identity = made
            }
            url = next
            changed = true
        }
        guard changed else { return false }
        fileURL = url
        fileIdentity = identity
        return true
    }

    /// The saved file's device and inode when it was saved, so a different
    /// file put at the same path isn't taken for the copy.
    private(set) var fileIdentity: String?
    var isPinned: Bool = false

    /// 7.53.6 (Astra 7.53.5 review): a saved capture whose file was deleted
    /// in Finder still has a `fileURL`; the history copy is then the only
    /// one. Lists, badges and remove warnings read this, not `fileURL`.
    enum SavedCopy: Equatable {
        /// The file it was saved to is there.
        case external
        /// It was saved, but that file is gone: only the history copy is left.
        case missing
        /// Never saved to a file.
        case unsaved
        /// 7.53.7 (A22): something is at the path but it can't be shown to be
        /// the saved copy — another file put there, an empty file, a folder,
        /// or a disk that isn't connected. Treated like the last copy.
        case unverified
    }

    /// 7.53.7 (A23): the state as of the current generation. Lists and
    /// badges read this, so drawing doesn't stat every file each frame; the
    /// generation moves when AOM comes back to the front (a file may have
    /// been deleted in Finder meanwhile); a new file association resets it.
    var savedCopy: SavedCopy {
        if let cachedCopy, cachedCopy.generation == Self.copyGeneration { return cachedCopy.value }
        return currentSavedCopy
    }

    /// A path-only legacy record can still name its old folder, but must not
    /// authorize reading a replacement file or removing the only history copy.
    var currentSavedCopy: SavedCopy {
        var value = Self.savedCopy(fileURL, recorded: fileIdentity, facts: Self.facts, volumeMounted: Self.volumeIsMounted)
        if value == .external, let fileURL,
           fileIdentity == nil || !fileURL.isFileURL
            || (kind == .videoRecording && fileURL.pathExtension.lowercased() != "mp4")
            || !FileManager.default.isReadableFile(atPath: fileURL.path) {
            value = .unverified
        }
        if let cachedCopy, cachedCopy.generation == Self.copyGeneration, cachedCopy.value != value {
            copyRevision &+= 1
        }
        cachedCopy = (Self.copyGeneration, value)
        return value
    }

    /// Drawing may reuse the generation cache. Never send that URL from a
    /// captured closure: recheck the saved file at the actual action boundary.
    var savedCaptureURL: URL? { savedCopy == .external ? fileURL : nil }
    var currentCaptureURL: URL? { currentSavedCopy == .external ? fileURL : nil }

    /// Invalidate just this gallery source when a command discovers a moved
    /// file. Other rows can keep their cached facts until the next activation.
    private(set) var copyRevision = 0
    private var cachedCopy: (generation: Int, value: SavedCopy)?
    /// Bumped by `CaptureHistory` on activation (main thread only).
    static var copyGeneration = 0

    /// What lstat says about a path: device and inode, a plain file, its size.
    struct FileFacts: Equatable {
        var identity: String
        var isRegularFile: Bool
        var size: Int64
    }

    static func facts(_ path: String) -> FileFacts? {
        var status = stat()
        guard lstat(path, &status) == 0 else { return nil }
        return FileFacts(identity: "\(status.st_dev):\(status.st_ino)",
                         isRegularFile: status.st_mode & S_IFMT == S_IFREG, size: Int64(status.st_size))
    }

    /// A path on /Volumes/<name> is unknowable while that disk is away.
    static func volumeIsMounted(_ path: String) -> Bool {
        let parts = (path as NSString).pathComponents
        guard parts.count > 2, parts[1] == "Volumes" else { return true }
        return FileManager.default.fileExists(atPath: "/Volumes/" + parts[2])
    }

    /// Pure: the copy's state from the path, the identity recorded at save
    /// (nil for captures saved before 7.53.7) and what is there now.
    static func savedCopy(_ file: URL?, recorded: String?, facts: (String) -> FileFacts?,
                          volumeMounted: (String) -> Bool = { _ in true }) -> SavedCopy {
        guard let file else { return .unsaved }
        guard let now = facts(file.path) else { return volumeMounted(file.path) ? .missing : .unverified }
        guard now.isRegularFile, now.size > 0 else { return .unverified }
        if let recorded, recorded != now.identity { return .unverified }
        return .external
    }

    /// 7.53.6 form, kept for callers that only know whether the path exists.
    static func savedCopy(_ file: URL?, exists: (String) -> Bool) -> SavedCopy {
        guard let file else { return .unsaved }
        return exists(file.path) ? .external : .missing
    }

    /// Whether a file outside history holds this capture now.
    var hasExternalCopy: Bool { savedCopy == .external }

    /// The capture's size in points, as it was on screen.
    ///
    /// This is recorded at capture time rather than derived from the pixel size,
    /// because the editor and the pin window size themselves in points and a
    /// derived value would be wrong for any capture that is not 1x or 2x.
    private(set) var pointSize: CGSize
    /// The backing scale the capture was taken at.
    private(set) var scale: CGFloat
    /// Pixel dimensions kept as metadata so the history UI can size a card
    /// without decoding the bitmap.
    private(set) var pixelWidth: Int
    private(set) var pixelHeight: Int

    /// The managed PNG that holds the current pixels, once one exists. Only
    /// cache-owned files are read back here; user screenshots are not.
    private var cacheURL: URL?
    /// Once a managed image has a record, a later disk access failure isn't
    /// permission to silently drop that record from the index.
    fileprivate var hasCommittedCache: Bool { cacheURL != nil }
    /// 9.3.1: its picture couldn't be written to the history's folder, so it is
    /// in memory only and gone when AOM quits.
    fileprivate(set) var isUnwritten = false
    /// True only while `cacheURL` holds the *current* pixels. An in-place edit
    /// clears it until the replacement PNG has been written, so a stale cache
    /// can never be rehydrated as if it were the edit.
    private var cacheIsCurrent = false
    /// Bumped by every cache write so a late completion cannot mark pixels from
    /// an older edit as current.
    private var cacheGeneration = 0
    private(set) var imageRevision = 0
    @MainActor var preparedDragFile: (revision: Int, url: URL)?
    /// The decoded bitmap, or nil once the memory policy has evicted it. It is
    /// lazily re-read from `cacheURL`, which keeps full fidelity on demand.
    private var residentImage: CGImage?
    /// When the full bitmap was last asked for: the budget lets go of the one
    /// unused longest, not of the capture taken first.
    fileprivate private(set) var lastUsed = ProcessInfo.processInfo.systemUptime
    /// The deterministic location of this entry's managed PNG, assigned by the
    /// owning history. Keeping it independent of `cacheURL` means the file can
    /// still be deleted from `deinit` even if the write that would have set
    /// `cacheURL` never completed (for example the entry was removed mid-write).
    private var managedCacheURL: URL?
    /// Set only for removed entries. The gate owns paths, never pixel buffers.
    private var retirement: CaptureCacheRetirements?
    var isRetired: Bool { retirement != nil }
    /// Called after a lazy rehydration so the owning history can re-apply its
    /// byte budget. Set by `CaptureHistory`; nil for detached entries.
    var onResidencyChange: (() -> Void)?

    /// Full-fidelity pixels. Resident when in memory; otherwise decoded on
    /// demand from the managed PNG and kept until the budget evicts it again.
    var image: CGImage {
        lastUsed = ProcessInfo.processInfo.systemUptime
        if let residentImage { return residentImage }
        if cacheIsCurrent, let cacheURL, let loaded = Self.decode(cacheURL) {
            residentImage = loaded
            onResidencyChange?()
            return loaded
        }
        // Only reachable when the managed PNG is genuinely unavailable: a write
        // that never landed, or a file deleted outside the app. The history
        // never removes a managed PNG while any entry still references it.
        return Self.placeholderImage
    }

    /// `loadImage`, or an error where it has only the one empty pixel to give.
    /// 9.3.1: for whatever copies, saves, reads or changes the capture. The Quick
    /// Access card, a pin and a drag took that pixel for the capture.
    @MainActor
    func readImage() async throws -> CGImage {
        let image = await loadImage()
        guard !Self.isEmpty(image) else { throw CaptureError.unreadable }
        return image
    }

    /// What `image` and `loadImage` give where there is no picture to read.
    static func isEmpty(_ image: CGImage) -> Bool { image === placeholderImage }

    private static let decodeQueue = DispatchQueue(label: "com.kyw.allofmacos.capture-decode", qos: .userInitiated)

    /// Rehydrate evicted captures without decoding a full Retina PNG on the UI
    /// thread. Publish only if an edit did not supersede this disk snapshot.
    @MainActor
    func loadImage() async -> CGImage {
        lastUsed = ProcessInfo.processInfo.systemUptime
        if let residentImage { return residentImage }
        guard cacheIsCurrent, let cacheURL else { return Self.placeholderImage }
        let generation = cacheGeneration
        let loaded: CGImage? = await withCheckedContinuation { continuation in
            Self.decodeQueue.async { continuation.resume(returning: Self.decode(cacheURL)) }
        }
        if generation != cacheGeneration { return await loadImage() }
        if let residentImage { return residentImage }
        guard let loaded else { return Self.placeholderImage }
        residentImage = loaded
        onResidencyChange?()
        return loaded
    }

    /// A resident bitmap may be dropped only when the managed PNG already holds
    /// the current pixels; otherwise dropping it would lose an unsaved capture.
    var canEvictResidentImage: Bool { residentImage != nil && cacheIsCurrent && cacheURL != nil }

    /// Bytes of decoded surface this entry keeps resident (4 bytes per pixel).
    var residentByteCost: Int { residentImage.map { $0.width * $0.height * 4 } ?? 0 }

    var pixelSize: CGSize { CGSize(width: pixelWidth, height: pixelHeight) }

    var displayName: String {
        if let windowTitle, !windowTitle.isEmpty { return windowTitle }
        return kind.displayName
    }

    /// 7.41 (UI/UX review C2): what VoiceOver and the tooltip call one
    /// capture. Thirteen area captures were thirteen "Area" buttons; the
    /// name, the moment it was taken and its size tell them apart.
    var spokenName: String {
        Self.spokenName(name: displayName, kind: kind.displayName, capturedAt: capturedAt,
                        width: pixelWidth, height: pixelHeight)
    }

    /// Consecutive frames are often taken within the same minute.
    var filmstripName: String {
        Self.spokenName(name: displayName, kind: kind.displayName, capturedAt: capturedAt,
                        width: pixelWidth, height: pixelHeight, includingSeconds: true)
    }

    /// "Area capture, Dec 5, 2026, 15:24, 816 × 1170"; a window capture
    /// keeps its title and adds its kind: "Safari, Window, …".
    static func spokenName(name: String, kind: String, capturedAt: Date, width: Int, height: Int,
                           includingSeconds: Bool = false) -> String {
        let what = name == kind ? "\(kind) capture" : "\(name), \(kind)"
        let when = includingSeconds ? capturedAt.aomStampSeconds : capturedAt.aomStamp
        guard width > 0, height > 0 else { return "\(what), \(when)" }
        return "\(what), \(when), \(width) × \(height)"
    }

    /// An actual recording file for video preview/export, never the thumbnail.
    var playableVideoURL: URL? {
        kind == .videoRecording ? currentCaptureURL : nil
    }

    /// This capture as it is now: an edit has a picture of its own.
    var thumbnailKey: String { "\(id.uuidString).\(imageRevision)" }

    /// The small picture at once, for a card that comes up with its capture
    /// still in hand. Everything that lists captures draws
    /// `CaptureThumbnailView`, which never waits for one on the main thread.
    var thumbnail: NSImage {
        let key = thumbnailKey
        if let hit = CaptureThumbnails.cached(key) { return hit }
        let made = residentImage.map(CaptureThumbnails.make(from:))
            ?? (cacheIsCurrent ? cacheURL.flatMap(CaptureThumbnails.make(from:)) : nil) ?? CaptureThumbnails.make(from: image)
        CaptureThumbnails.keep(made, for: key)
        return made
    }

    /// The small picture, made off the main thread if it isn't there yet; nil
    /// when the capture's own file is gone or the asker left.
    @MainActor
    func loadThumbnail() async -> NSImage? {
        let key = thumbnailKey
        if let hit = CaptureThumbnails.cached(key) { return hit }
        let resident = residentImage, file = cacheIsCurrent ? cacheURL : nil
        guard resident != nil || file != nil else { return nil }
        let left = AOMLocked(false)
        let made: NSImage? = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                CaptureThumbnails.queue.addOperation {
                    guard !left.value else { continuation.resume(returning: nil); return }
                    continuation.resume(returning: resident.map(CaptureThumbnails.make(from:)) ?? file.flatMap(CaptureThumbnails.make(from:)))
                }
            }
        } onCancel: { left.value = true }
        guard let made else { return nil }
        CaptureThumbnails.keep(made, for: key)
        // Edited meanwhile: the picture of what it is now.
        return key == thumbnailKey ? made : await loadThumbnail()
    }

    /// Drops the decoded bitmap, keeping the managed PNG for later rehydration.
    func evictResidentImage() {
        guard canEvictResidentImage else { return }
        residentImage = nil
    }

    /// Marks the start of a managed-PNG write and returns its generation.
    func beginCacheWrite() -> Int {
        cacheGeneration += 1
        return cacheGeneration
    }

    /// Marks the managed PNG current only if no newer edit superseded it.
    func markCacheCurrent(url: URL, generation: Int) {
        guard generation == cacheGeneration else { return }
        cacheURL = url
        cacheIsCurrent = true
        isUnwritten = false
    }

    /// Records the managed-PNG path this entry owns. Called by `CaptureHistory`
    /// as soon as the entry is created, so the file has an owner even before
    /// the asynchronous write that would set `cacheURL` completes.
    func assignManagedCache(_ url: URL) {
        managedCacheURL = url
    }

    /// An overlay may still need the full image after removal from the list.
    fileprivate func retireManagedCache(using gate: CaptureCacheRetirements) {
        retirement = gate
    }

    deinit {
        if let retirement, let managedCacheURL { retirement.released(id, at: managedCacheURL) }
    }

    /// Swaps in edited pixels. The on-screen point size follows the new pixel
    /// size at `scale`; the small picture has a new key and is made again.
    /// The managed PNG stays stale until the replacement write lands.
    func replaceImage(_ newImage: CGImage, scale newScale: CGFloat) {
        cacheGeneration += 1
        imageRevision += 1
        residentImage = newImage
        cacheIsCurrent = false
        scale = max(1, newScale)
        pixelWidth = newImage.width
        pixelHeight = newImage.height
        pointSize = CGSize(width: CGFloat(newImage.width) / scale,
                           height: CGFloat(newImage.height) / scale)
    }

    /// `pixelSize`: of the recording that `image` is the small first picture of.
    init(id: UUID = UUID(), image: CGImage, kind: CaptureKind, capturedAt: Date,
         windowTitle: String?, fileURL: URL?,
         pointSize: CGSize? = nil, scale: CGFloat = 1, pixelSize: (width: Int, height: Int)? = nil) {
        self.id = id
        self.kind = kind
        self.capturedAt = capturedAt
        self.windowTitle = windowTitle
        self.fileURL = fileURL
        self.fileIdentity = fileURL.flatMap { Self.facts($0.path)?.identity }
        self.scale = scale
        self.pixelWidth = pixelSize?.width ?? image.width
        self.pixelHeight = pixelSize?.height ?? image.height
        self.pointSize = pointSize ?? CGSize(width: CGFloat(image.width) / max(1, scale),
                                             height: CGFloat(image.height) / max(1, scale))
        self.residentImage = image
    }

    /// Metadata-only entry for a managed PNG already on disk. No pixels are
    /// decoded until `image` (or another full-fidelity consumer) asks for them,
    /// which is what keeps startup from loading the whole history into RAM.
    init(id: UUID, kind: CaptureKind, capturedAt: Date, windowTitle: String?,
         fileURL: URL?, pointSize: CGSize, scale: CGFloat,
         pixelWidth: Int, pixelHeight: Int, cacheURL: URL, fileIdentity: String? = nil) {
        self.id = id
        self.kind = kind
        self.capturedAt = capturedAt
        self.windowTitle = windowTitle
        self.fileURL = fileURL
        // 7.53.7 (A22): the identity saved with the index; none for older
        // records, whose original folder remains available for manual review.
        self.fileIdentity = fileIdentity
        self.scale = scale
        self.pointSize = pointSize
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.cacheURL = cacheURL
        self.managedCacheURL = cacheURL
        self.cacheIsCurrent = true
    }

    private static func decode(_ url: URL) -> CGImage? {
        CGImageSourceCreateWithURL(url as CFURL, nil).flatMap(unpacked)
    }

    /// The first picture of a file with its pixels, not a promise of them.
    /// 9.2: ImageIO unpacks at the first draw unless told otherwise, so a
    /// picture "read off the main thread" was unpacked on it all the same.
    nonisolated static func unpacked(_ source: CGImageSource) -> CGImage? {
        CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
    }

    private static let placeholderImage: CGImage = {
        let context = AOMBitmap.context(width: 1, height: 1, bytesPerRow: 4)!
        return context.makeImage()!
    }()
}

/// Encoding and disk I/O for the capture history run on one serial utility
/// queue, in order, so a capture never stalls the main thread while the HUD or
/// overlay appears. Keeping it at file scope lets a retired entry schedule its
/// managed-PNG deletion on the very same queue from `deinit`; because the queue
/// is serial, a cache write still in flight for that file always lands before
/// the delete runs. Every `CaptureHistory` instance shares it, and opening a
/// history first drains any pending writes.
private let captureHistoryIOQueue = DispatchQueue(
    label: "com.kyw.allofmacos.capture-history-io", qos: .utility)

/// Both the last reader and the on-disk index must release an image. A failed
/// index write leaves the old PNG usable on reopen. A successful retry can
/// finish the removal even when the entry itself has long since gone.
/// One gate per history, with all state confined to captureHistoryIOQueue.
fileprivate final class CaptureCacheRetirements: @unchecked Sendable {
    private var committed: Set<UUID>?
    private var waiting: [UUID: URL] = [:]
    private var receipts: Set<URL> = []

    func track(_ receipt: URL) {
        dispatchPrecondition(condition: .onQueue(captureHistoryIOQueue))
        receipts.insert(receipt)
    }

    func released(_ id: UUID, at url: URL) {
        captureHistoryIOQueue.async { [self] in
            if let committed, !committed.contains(id) {
                _ = unlink(url.path)
            } else {
                waiting[id] = url
            }
        }
    }

    func didCommit(_ ids: Set<UUID>) {
        dispatchPrecondition(condition: .onQueue(captureHistoryIOQueue))
        committed = ids
        for receipt in receipts where !AOMPathPolicy.isSymlink(receipt.deletingLastPathComponent()) { _ = unlink(receipt.path) }
        receipts.removeAll()
        for (id, url) in waiting where !ids.contains(id) {
            _ = unlink(url.path)
            waiting[id] = nil
        }
    }
}

/// Recent captures are retained across app restarts under Application Support.
///
/// Only cache-owned PNGs and the manifest may be removed. Saved user screenshots
/// and MP4s are *referenced*, never moved, overwritten or deleted by the history.
@MainActor
final class CaptureHistory: ObservableObject {
    static let shared = CaptureHistory(directory: defaultDirectory)

    /// Test hosts and `--aom-ui-preview` runs must never read, trim or delete
    /// the installed app's real history cache.
    static var defaultDirectory: URL {
        AOMSupportDirectory.resolve("CaptureHistory", preview: PresetManager.previewDirectory)
    }

    @Published private(set) var entries: [CaptureHistoryEntry] = []
    private let directory: URL
    private let retirements = CaptureCacheRetirements()
    private var manifestURL: URL { directory.appendingPathComponent("history-v1.json") }
    /// Upper bound on decoded bitmap bytes kept resident across all entries.
    ///
    /// Pinned entries are never *removed* for this budget and their managed
    /// PNGs are never deleted; only their decoded bitmap may be dropped and
    /// lazily rehydrated, which keeps an unbounded pin set from exhausting RAM
    /// while pins stay durable.
    private let residentByteBudget: Int
    /// Cache writes still awaiting their managed PNG and main-actor completion.

    private struct Record: Codable {
        let id: UUID
        let kind: CaptureKind
        let capturedAt: Date
        let windowTitle: String?
        let externalFilePath: String?
        /// 7.53.7 (A22): device and inode of that file when it was saved.
        var externalFileID: String? = nil
        let scale: Double
        let width: Double
        let height: Double
        var isPinned: Bool? = nil
    }

    private static func record(_ entry: CaptureHistoryEntry) -> Record {
        Record(id: entry.id, kind: entry.kind, capturedAt: entry.capturedAt,
               windowTitle: entry.windowTitle, externalFilePath: entry.fileURL?.path,
               externalFileID: entry.fileIdentity, scale: Double(entry.scale),
               width: Double(entry.pointSize.width), height: Double(entry.pointSize.height),
               isPinned: entry.isPinned)
    }

    // Publish before renaming the PNG. A failed index write must not turn a new
    // capture into an orphan, or reconnect edited pixels to the pre-edit file.
    private struct Receipt: Codable {
        let record: Record
        let identity: String
    }

    private var pendingFolder: URL { directory.appendingPathComponent("Pending", isDirectory: true) }

    private func pendingRecords() -> [Record] {
        guard !AOMPathPolicy.isSymlink(pendingFolder),
              let files = try? FileManager.default.contentsOfDirectory(at: pendingFolder, includingPropertiesForKeys: nil) else { return [] }
        return files.compactMap { file -> Record? in
            guard file.pathExtension == "json", CaptureHistoryEntry.facts(file.path)?.isRegularFile == true,
                  let data = try? Data(contentsOf: file), let receipt = try? JSONDecoder().decode(Receipt.self, from: data),
                  file.lastPathComponent == receipt.record.id.uuidString + ".json",
                  let facts = CaptureHistoryEntry.facts(imageURL(for: receipt.record.id).path), facts.isRegularFile,
                  facts.identity == receipt.identity, let source = CGImageSourceCreateWithURL(imageURL(for: receipt.record.id) as CFURL, nil),
                  CGImageSourceGetCount(source) > 0 else { return nil }
            captureHistoryIOQueue.async { [retirements] in retirements.track(file) }
            return receipt.record
        }.sorted { $0.capturedAt > $1.capturedAt }
    }

    /// A capture that was removed doesn't come back from its receipt when the
    /// index couldn't be written: it did at the next launch, and as soon as an
    /// index that couldn't be read was read again (9.17).
    private func dropReceipts(_ ids: Set<UUID>) {
        let folder = pendingFolder
        captureHistoryIOQueue.async {
            guard !AOMPathPolicy.isSymlink(folder) else { return }
            for id in ids { _ = unlink(folder.appendingPathComponent(id.uuidString + ".json").path) }
        }
    }

    /// 9.2: 64 MB of decoded captures, one 5K screen or a few smaller ones
    /// (7.27: 192 MB); lists have small pictures of their own, and the rest
    /// are read back from their PNGs when shown.
    init(directory: URL, residentByteBudget: Int = 64 * 1_024 * 1_024) {
        self.directory = directory
        self.residentByteBudget = max(0, residentByteBudget)
        if let indexedIDs = load(), partialIndex == nil {
            removeOrphanedImages(keeping: indexedIDs)
        }
        // 7.53.7 (A23): a saved file deleted in Finder while AOM was in the
        // background shows as missing as soon as AOM is in front again.
        activationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshCopies() }
        }
        let pressure = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        pressure.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.releaseImages(unusedFor: 0) } }
        pressure.activate()
        memoryPressure = pressure
    }

    deinit { memoryPressure?.cancel() }

    private var activationObserver: NSObjectProtocol?
    private var memoryPressure: DispatchSourceMemoryPressure?

    /// Saved copies are read again on their next use; views redraw.
    func refreshCopies() {
        CaptureHistoryEntry.copyGeneration &+= 1
        objectWillChange.send()
    }

    /// 7.27: managed PNGs the manifest no longer lists (left by a crash
    /// between a removal and its file deletion) are deleted at launch.
    private func removeOrphanedImages(keeping known: Set<UUID>) {
        let directory = directory, pending = pendingFolder
        captureHistoryIOQueue.async {
            let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey]
            guard let listed = try? FileManager.default.contentsOfDirectory(at: directory,
                      includingPropertiesForKeys: Array(keys)),
                  // A preserved index may still reference captures the rebuild could not read.
                  !listed.contains(where: {
                      $0.lastPathComponent.hasPrefix("history-v1.unreadable-") && $0.pathExtension == "json"
                  }) else { return }
            for file in listed where file.pathExtension == "png" {
                let name = file.deletingPathExtension().lastPathComponent
                guard let id = UUID(uuidString: name), id.uuidString == name, !known.contains(id),
                      !FileManager.default.fileExists(atPath: pending.appendingPathComponent(name + ".json").path),
                      let facts = try? file.resourceValues(forKeys: keys),
                      facts.isRegularFile == true, facts.isSymbolicLink != true else { continue }
                try? FileManager.default.removeItem(at: file)
            }
        }
    }

    private func imageURL(for id: UUID) -> URL { Self.imageURL(for: id, in: directory) }

    private nonisolated static func imageURL(for id: UUID, in directory: URL) -> URL {
        directory.appendingPathComponent(id.uuidString).appendingPathExtension("png")
    }

    /// The record's size when it is sane (finite, positive, under 100,000 px
    /// per side), otherwise the PNG's own pixel size; nil when neither is.
    nonisolated static func validatedSize(width: Double, height: Double, scale: CGFloat, source: CGImageSource)
        -> (points: CGSize, pixelWidth: Int, pixelHeight: Int)? {
        let limit = 100_000.0
        let pw = width * Double(scale), ph = height * Double(scale)
        if width.isFinite, height.isFinite, width > 0, height > 0, pw.isFinite, ph.isFinite, pw < limit, ph < limit {
            return (CGSize(width: width, height: height), Int(pw.rounded()), Int(ph.rounded()))
        }
        guard let own = pixelSize(of: source) else { return nil }
        return (CGSize(width: Double(own.width) / Double(scale), height: Double(own.height) / Double(scale)), own.width, own.height)
    }

    /// As the file's header has it; nothing is unpacked.
    private nonisolated static func pixelSize(of source: CGImageSource) -> (width: Int, height: Int)? {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int, let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0 else { return nil }
        return (width, height)
    }

    /// The size on screen of a picture of so many pixels. `recorded`: what it was
    /// said to be, kept to the fraction where it is this picture's.
    ///
    /// 9.3.1: a scrolling capture was recorded with the area it was scrolled in,
    /// and one that a background preset was drawn round with what is inside. It
    /// showed squashed as a pin and in the large preview, and after the next start
    /// Copy, Save and Share found a picture of another size and refused it.
    nonisolated static func pointSize(_ recorded: CGSize, width: Int, height: Int, scale: CGFloat) -> CGSize {
        let scale = scale.isFinite && scale > 0 ? scale : 1
        let own = CGSize(width: CGFloat(width) / scale, height: CGFloat(height) / scale)
        let isOwn = abs(recorded.width - own.width) * scale <= 1 && abs(recorded.height - own.height) * scale <= 1
        return isOwn ? recorded : own
    }

    /// Where an unreadable manifest is kept, if one was found at launch.
    private(set) var preservedManifestURL: URL?

    /// Rows whose managed image could not be opened are not selectable or
    /// subject to automatic expiry. Retry them at the next normal open.
    private var partialIndex: CapturePartialIndex?
    var unavailableCount: Int { partialIndex?.count ?? 0 }

    /// Only a successfully decoded primary index can authorize orphan cleanup.
    private func load() -> Set<UUID>? {
        captureHistoryIOQueue.sync {}
        let data: Data
        do {
            guard let bytes = try AOMCheckedFile.readIfPresent(manifestURL) else {
                let pending = pendingRecords()
                if !pending.isEmpty { _ = load(from: try JSONEncoder().encode(pending), includingPending: false) }
                return nil
            }
            data = bytes
        } catch {
            // 7.35 (P1-05): an index that exists but can't be read right now
            // (a disk or permission hiccup) is not an empty history: writes
            // wait, and each save first tries to read it again and merge.
            manifestWritesBlocked = true
            manifestUnreadable = true
            directoryObstructed = AOMCheckedFile.parentIsRegularFile(manifestURL)
            GestureLog.shared.logFromAnyThread("Capture history: the index couldn't be read (\(error.localizedDescription)); saving waits until it can.", level: .error)
            return nil
        }
        return load(from: data)
    }

    /// 7.35 (P1-05): reads the index that couldn't be read at launch; the
    /// captures made since are kept, after the older ones are back.
    func retryUnreadableIndex() {
        guard manifestUnreadable else { return }
        let data: Data?
        do { data = try AOMCheckedFile.readIfPresent(manifestURL) }
        catch { return }
        // A repaired directory can be empty, or contain an index to merge.
        // Never infer that an originally unreadable index was empty.
        guard data != nil || directoryObstructed else { return }
        directoryObstructed = false
        manifestUnreadable = false
        manifestWritesBlocked = false
        guard let data else { persistIndex(); return }
        let newer = entries
        entries = []
        _ = load(from: data, retrying: true)
        // Rebuilding from PNGs also finds the new captures, but cannot recover
        // their kind, external file or pin. Publish only the merged snapshot.
        let live = Set(newer.map(\.id))
        entries = (newer + entries.filter { !live.contains($0.id) }).sorted { $0.capturedAt > $1.capturedAt }
        trim()
    }

    private func load(from data: Data, retrying: Bool = false, includingPending: Bool = true) -> Set<UUID>? {
        guard var records = try? JSONDecoder().decode([Record].self, from: data) else {
            // 3.3.1 archive hardening: an unreadable manifest used to load as an
            // empty history, and the next capture overwrote it — every earlier
            // entry, pins included, was gone although its PNG was still here.
            // Keep the bytes under a new name, then rebuild from the cache.
            recoverFromUnreadableManifest(data)
            if !retrying { persistIndex() }
            return nil
        }
        if includingPending {
            let pending = pendingRecords()
            if !pending.isEmpty { records = (pending + records).sorted { $0.capturedAt > $1.capturedAt } }
        }
        // The file name is always derived from the validated UUID and stays in
        // our managed folder, even if manifest text was corrupted. Only the PNG
        // header is read here: pixels are decoded lazily on demand, so startup
        // no longer loads the whole history into RAM.
        // Codex F13: a manifest from a sync conflict or an older crash can
        // repeat a UUID or carry non-finite or huge sizes. The first record
        // of an ID wins (callers build dictionaries keyed by ID), and sizes
        // that would trap the Int conversion are taken from the PNG instead.
        var seenIDs = Set<UUID>()
        for record in records where seenIDs.insert(record.id).inserted {
            let imageFile = imageURL(for: record.id)
            guard let facts = CaptureHistoryEntry.facts(imageFile.path), facts.isRegularFile, facts.size > 0,
                  let source = CGImageSourceCreateWithURL(imageFile as CFURL, nil),
                  CGImageSourceGetCount(source) > 0 else { continue }
            let external = record.externalFilePath.map { URL(fileURLWithPath: $0) }
            let scale = record.scale.isFinite ? min(8, max(1, CGFloat(record.scale))) : 1
            guard var size = Self.validatedSize(width: record.width, height: record.height, scale: scale, source: source) else { continue }
            // 9.3.1: the picture has the last word on its size (see `pointSize`).
            // A recording's is only its small first one.
            if record.kind != .videoRecording, let own = Self.pixelSize(of: source),
               own.width != size.pixelWidth || own.height != size.pixelHeight {
                size = (Self.pointSize(size.points, width: own.width, height: own.height, scale: scale), own.width, own.height)
            }
            let entry = CaptureHistoryEntry(
                id: record.id, kind: record.kind,
                capturedAt: record.capturedAt, windowTitle: record.windowTitle,
                fileURL: external,
                pointSize: size.points,
                scale: scale,
                pixelWidth: size.pixelWidth,
                pixelHeight: size.pixelHeight,
                cacheURL: imageFile, fileIdentity: record.externalFileID)
            entry.isPinned = record.isPinned ?? false
            entry.onResidencyChange = residencyChangeHandler()
            entries.append(entry)
        }
        if seenIDs.count > entries.count {
            partialIndex = CapturePartialIndex(original: data, visible: Set(entries.map(\.id)),
                                               count: seenIDs.count - entries.count)
        }
        if !retrying { trim(persistIfUnchanged: partialIndex == nil) }
        // Include referenced IDs even if a PNG could not be opened at launch.
        return seenIDs
    }

    private func recoverFromUnreadableManifest(_ data: Data) {
        let stamp = ISO8601DateFormatter.string(from: Date(), timeZone: .current,
                                                formatOptions: [.withFullDate, .withTime])
            .replacingOccurrences(of: ":", with: "")
        let preserved = directory.appendingPathComponent("history-v1.unreadable-\(stamp)-\(UUID().uuidString.prefix(6)).json")
        do {
            try data.write(to: preserved, options: .atomic)
            preservedManifestURL = preserved
        } catch {
            // Without a preserved copy, never write over the only one.
            historyLog.error("Unreadable manifest could not be preserved: \(error.localizedDescription, privacy: .public)")
            manifestWritesBlocked = true
            return
        }
        // Each managed PNG is named by its entry's UUID. Kind, title, pins and
        // the external file link lived only in the manifest; the capture date
        // comes from the PNG itself.
        let scale = max(1, NSScreen.main?.backingScaleFactor ?? 2)
        let files = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.creationDateKey], options: [.skipsHiddenFiles])) ?? []
        var rebuilt: [CaptureHistoryEntry] = []
        for listed in files where listed.pathExtension == "png" {
            // Only canonical managed names; the enumerated URL may spell the
            // folder differently (/private/var vs /var), so rebuild it.
            let name = listed.deletingPathExtension().lastPathComponent
            guard let id = UUID(uuidString: name), id.uuidString == name else { continue }
            let file = imageURL(for: id)
            guard let source = CGImageSourceCreateWithURL(file as CFURL, nil), CGImageSourceGetCount(source) > 0,
                  let (width, height) = Self.pixelSize(of: source) else { continue }
            let created = (try? listed.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? Date()
            let entry = CaptureHistoryEntry(
                id: id, kind: .area, capturedAt: created, windowTitle: nil, fileURL: nil,
                pointSize: CGSize(width: CGFloat(width) / scale, height: CGFloat(height) / scale),
                scale: scale, pixelWidth: width, pixelHeight: height, cacheURL: file)
            // Pins lived only in the lost manifest. Every recovered capture
            // is kept pinned, so no later retention pass can delete one the
            // user had pinned; unpinning returns it to normal retention.
            entry.isPinned = true
            entry.onResidencyChange = residencyChangeHandler()
            rebuilt.append(entry)
        }
        entries = rebuilt.sorted { $0.capturedAt > $1.capturedAt }
        let rebuiltCount = entries.count
        historyLog.notice("Rebuilt \(rebuiltCount) entries from the cache (kept pinned); unreadable manifest kept as \(preserved.lastPathComponent, privacy: .public)")
    }

    /// Set when an unreadable manifest could not be preserved: the history
    /// stays usable in memory but never overwrites the original file.
    private var manifestWritesBlocked = false
    /// 7.35 (P1-05): the index exists but couldn't be read yet.
    private var manifestUnreadable = false
    private var directoryObstructed = false
    /// Why the last write of the index failed, nil when it didn't. Told when
    /// that changes: each write was told, and drew the page and Today again.
    @Published private(set) var indexError: String?

    /// A rehydration runs off whatever thread first needs the pixels, so hop
    /// back to the main actor before re-applying the budget.
    private func residencyChangeHandler() -> () -> Void {
        { [weak self] in
            guard let self else { return }
            Task { @MainActor in self.enforceResidentBudget() }
        }
    }

    /// Quit path: writes queued before this call (index saves, cache deletions) reach the disk
    /// before the process exits. applicationWillTerminate runs on the main thread, so the wait is short.
    static func drainPendingWritesForQuit() { captureHistoryIOQueue.sync {} }

    /// Runs `work` after every index and image write queued so far. It can ask
    /// whether the index that is on the disk lists a capture.
    static func afterPendingWrites(_ work: @escaping @Sendable (_ isListed: (UUID) -> Bool) -> Void) {
        captureHistoryIOQueue.async { work { listed.value.contains($0) } }
    }
    private static let listed = AOMLocked<Set<UUID>>([])

    private func persistIndex() {
        if manifestUnreadable { retryUnreadableIndex(); return }
        guard !manifestWritesBlocked else { return }
        let records = entries.map { entry in
            (record: Self.record(entry), committed: entry.hasCommittedCache)
        }
        let directory = directory, manifestURL = manifestURL, partial = partialIndex, retirements = retirements
        captureHistoryIOQueue.async { [weak self] in
            let kept: [Record] = records.compactMap { snapshot in
                if snapshot.committed { return snapshot.record }
                let file = Self.imageURL(for: snapshot.record.id, in: directory)
                return FileManager.default.fileExists(atPath: file.path) ? snapshot.record : nil
            }
            // 7.35 (P1-05): the write's outcome is kept for diagnostics, not dropped.
            var failure: String?
            do {
                let data = try JSONEncoder().encode(kept)
                if let partial {
                    try partial.commit(data, ids: kept.map(\.id), to: manifestURL)
                } else {
                    try data.write(to: manifestURL, options: .atomic)
                }
                let published = Set(kept.map(\.id))
                Self.listed.value = published
                retirements.didCommit(published)
            } catch {
                failure = error.localizedDescription
                GestureLog.shared.logFromAnyThread("Capture history: the index couldn't be saved (\(error.localizedDescription)).", level: .error)
            }
            Task { @MainActor in
                if let self, self.indexError != failure { self.indexError = failure }
            }
        }
    }

    private func cacheImage(_ image: CGImage, id: UUID) {
        let directory = directory, url = imageURL(for: id)
        guard let entry = entries.first(where: { $0.id == id }) else { return }
        let generation = entry.beginCacheWrite(), record = Self.record(entry), pending = pendingFolder
        captureHistoryIOQueue.async { [weak self, retirements] in
            var wrote = false
            // 9.6.2: beside the picture that is there, which stays whole until
            // the new one is; an edit on a full disk left half of either.
            let staged = directory.appendingPathComponent(".\(id.uuidString)-\(generation).partial")
            do {
                guard !AOMPathPolicy.isSymlink(pending) else { throw CocoaError(.fileWriteNoPermission) }
                try FileManager.default.createDirectory(at: pending, withIntermediateDirectories: true)
                if let destination = CGImageDestinationCreateWithURL(staged as CFURL, UTType.png.identifier as CFString, 1, nil) {
                    CGImageDestinationAddImage(destination, image, nil)
                    if CGImageDestinationFinalize(destination), let facts = CaptureHistoryEntry.facts(staged.path), facts.isRegularFile {
                        let receipt = pending.appendingPathComponent(id.uuidString + ".json")
                        try JSONEncoder().encode(Receipt(record: record, identity: facts.identity)).write(to: receipt, options: .atomic)
                        retirements.track(receipt)
                        wrote = rename(staged.path, url.path) == 0
                    }
                }
            } catch {
                historyLog.error("Couldn't save history cache: \(error.localizedDescription, privacy: .public)")
            }
            // Half a picture would pass for one in the index behind it.
            if !wrote { try? FileManager.default.removeItem(at: staged) }
            guard let self else { return }
            Task { @MainActor in
                guard let stored = self.entries.first(where: { $0.id == id }) else { return }
                if wrote {
                    if stored.isUnwritten { self.objectWillChange.send() }
                    stored.markCacheCurrent(url: url, generation: generation)
                    // The index was queued behind this file and has it.
                    self.enforceResidentBudget()
                } else if !stored.isUnwritten {
                    // 9.3.1: on a full disk nobody was told, and the capture was
                    // gone after the next start.
                    GestureLog.shared.logFromAnyThread("Capture history: a capture's picture couldn't be written.", level: .error)
                    self.objectWillChange.send()
                    stored.isUnwritten = true
                }
            }
        }
    }

    /// Captures that are in memory only: writing their picture failed.
    var unwrittenCount: Int { entries.reduce(0) { $0 + ($1.isUnwritten ? 1 : 0) } }

    /// Writes again what couldn't be written, and the index after it.
    func writeAgain() {
        writeUnwritten()
        persistIndex()
    }

    private func writeUnwritten(except new: UUID? = nil) {
        for entry in entries where entry.isUnwritten && entry.id != new { cacheImage(entry.image, id: entry.id) }
    }

    @discardableResult
    func add(_ result: CaptureResult, url: URL?) -> CaptureHistoryEntry {
        let picture = result.image, isVideo = result.kind == .videoRecording
        // A recording is as large as what it recorded, not as its small picture.
        var movie: (width: Int, height: Int)?
        if isVideo, result.pointSize.width * result.scale >= 1, result.pointSize.height * result.scale >= 1 {
            movie = (Int((result.pointSize.width * result.scale).rounded()), Int((result.pointSize.height * result.scale).rounded()))
        }
        let entry = CaptureHistoryEntry(image: picture, kind: result.kind,
                                        capturedAt: result.capturedAt,
                                        windowTitle: result.windowTitle, fileURL: url,
                                        pointSize: isVideo ? result.pointSize
                                            : Self.pointSize(result.pointSize, width: picture.width, height: picture.height, scale: result.scale),
                                        scale: result.scale, pixelSize: movie)
        guard CaptureSettings.historyCapacity > 0 else { return entry }
        entry.assignManagedCache(imageURL(for: entry.id))
        entry.onResidencyChange = residencyChangeHandler()
        entries.insert(entry, at: 0)
        cacheImage(result.image, id: entry.id)
        writeUnwritten(except: entry.id)
        trim() // also queues the index write
        return entry
    }

    /// Applies an in-place edit made from Quick Access. A previously written
    /// file is *detached*, never overwritten: the next Save writes a new file
    /// containing the edited pixels, so user files are never silently changed.
    @discardableResult
    func replaceImage(of entry: CaptureHistoryEntry, with image: CGImage, scale: CGFloat,
                      ifRevision revision: Int? = nil) -> Bool {
        guard revision == nil || revision == entry.imageRevision else { return false }
        entry.replaceImage(image, scale: scale)
        if entry.kind != .videoRecording { entry.fileURL = nil }
        guard let stored = entries.first(where: { $0.id == entry.id }) else { return true }
        if stored !== entry {
            stored.replaceImage(image, scale: scale)
            if stored.kind != .videoRecording { stored.fileURL = nil }
        }
        objectWillChange.send()
        cacheImage(image, id: entry.id)
        persistIndex()
        enforceResidentBudget()
        return true
    }

    /// A preview can outlive the history row. An asynchronous export belongs
    /// to the precise pixels and file association shown when it started.
    struct ExportTarget {
        fileprivate let entry: CaptureHistoryEntry
        fileprivate let revision: Int
        fileprivate let file: URL?
        fileprivate let copyRevision: Int
        fileprivate let wasStored: Bool
    }

    func exportTarget(for entry: CaptureHistoryEntry) -> ExportTarget {
        ExportTarget(entry: entry, revision: entry.imageRevision, file: entry.fileURL,
                     copyRevision: entry.copyRevision, wasStored: entries.contains { $0.id == entry.id })
    }

    /// The file has already been written. Never remove it, overwrite a newer
    /// association, or reinsert a row removed while the encoder was working.
    @discardableResult
    func attachFile(_ url: URL, ifCurrent target: ExportTarget) -> Bool {
        let entry = target.entry
        guard entry.imageRevision == target.revision, entry.fileURL == target.file,
              entry.copyRevision == target.copyRevision else { return false }
        let stored = entries.first { $0.id == entry.id }
        if target.wasStored {
            guard stored === entry else { return false }
            attachFile(url, to: entry.id)
        } else {
            // History can be disabled; a standalone preview is still saveable.
            guard stored == nil else { return false }
            entry.fileURL = url
        }
        return true
    }

    func follow(_ moves: [FilesTransfer.Move]) {
        var changed = false
        for entry in entries where entry.follow(moves) { changed = true }
        guard changed else { return }
        objectWillChange.send()
        persistIndex()
    }

    func attachFile(_ url: URL, to id: UUID) {
        guard let entry = entries.first(where: { $0.id == id }) else { return }
        // Entries are classes. Publishing the array does not observe a change
        // to a member, and the asynchronous index receipt can arrive much later.
        objectWillChange.send()
        entry.fileURL = url
        persistIndex()
    }

    func remove(_ entry: CaptureHistoryEntry) {
        // A delayed overlay receipt may outlive the exact row it showed.
        guard entries.contains(where: { $0 === entry }) else { return }
        removeFromHistory([entry.id])
    }

    /// One archive write for the entire reviewed selection. User files
    /// remain untouched, and open overlays keep their pixels until closed.
    func removeFromHistory(_ ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        let removed = entries.filter { ids.contains($0.id) }
        guard !removed.isEmpty else { return }
        removed.forEach { $0.retireManagedCache(using: retirements) }
        entries.removeAll { ids.contains($0.id) }
        CaptureDragFiles.shared.purge(Set(removed.map(\.id)))
        dropReceipts(Set(removed.map(\.id)))
        persistIndex()
    }

    /// Batch Keep is idempotent; no pin is toggled off and no retention
    /// sweep can remove another selected capture halfway through.
    func keepInHistory(_ ids: Set<UUID>) {
        let pending = entries.filter { ids.contains($0.id) && !$0.isPinned }
        guard !pending.isEmpty else { return }
        objectWillChange.send()
        pending.forEach { $0.isPinned = true }
        persistIndex()
    }

    func removeAll() {
        let removed = entries
        removed.forEach { $0.retireManagedCache(using: retirements) }
        entries.removeAll()
        CaptureDragFiles.shared.purge(Set(removed.map(\.id)))
        dropReceipts(Set(removed.map(\.id)))
        persistIndex()
    }

    /// Pins are explicit user retention choices, never victims of automatic
    /// count or age cleanup. Removing them remains available in the history UI.
    var retentionDays: Int {
        get {
            guard UserDefaults.standard.object(forKey: CaptureSettings.PreferenceKey.historyRetentionDays) != nil else { return 30 }
            return max(0, UserDefaults.standard.integer(forKey: CaptureSettings.PreferenceKey.historyRetentionDays))
        }
        set {
            UserDefaults.standard.set(max(0, newValue), forKey: CaptureSettings.PreferenceKey.historyRetentionDays)
            applyRetention()
            objectWillChange.send()
        }
    }

    func togglePin(_ entry: CaptureHistoryEntry) {
        guard let stored = entries.first(where: { $0.id == entry.id }) else { return }
        objectWillChange.send()
        stored.isPinned.toggle()
        trim()
    }

    func applyRetention() {
        // Opening the shelf is not an edit. Retry incomplete writes, and
        // always publish an actual change in membership from trim().
        trim(persistIfUnchanged: manifestUnreadable || indexError != nil || partialIndex != nil ||
             entries.contains { !$0.hasCommittedCache || $0.isUnwritten })
    }

    private func trim(persistIfUnchanged: Bool = true) {
        let capacity = max(0, CaptureSettings.historyCapacity)
        let cutoff = retentionDays > 0 ? Date().addingTimeInterval(-Double(retentionDays) * 86_400) : .distantPast
        var unpinnedCount = 0
        let discarded = entries.filter { entry in
            guard !entry.isPinned else { return false }
            if entry.capturedAt < cutoff { return true }
            unpinnedCount += 1
            return unpinnedCount > capacity
        }
        let removedIDs = Set(discarded.map(\.id))
        // Tombstone first: the file is deleted only when the last controller
        // still holding a discarded entry lets go, never while it is readable.
        if !removedIDs.isEmpty {
            discarded.forEach { $0.retireManagedCache(using: retirements) }
            entries.removeAll { removedIDs.contains($0.id) }
            CaptureDragFiles.shared.purge(removedIDs)
            dropReceipts(removedIDs)
        }
        enforceResidentBudget()
        if persistIfUnchanged || !removedIDs.isEmpty { persistIndex() }
    }

    /// Total decoded bitmap bytes currently held across all entries.
    var residentPixelBytes: Int { entries.reduce(0) { $0 + $1.residentByteCost } }

    /// Drops decoded bitmaps (longest unused first, unpinned before pinned)
    /// until the resident set fits the byte budget; the one just asked for
    /// stays, however large. Entries, pins and managed PNGs are never removed
    /// here, so nothing is lost and pins stay durable; evicted pixels are
    /// rehydrated on demand.
    private func enforceResidentBudget() {
        releaseWhenIdle()
        var total = residentPixelBytes
        guard total > residentByteBudget else { return }
        let byUse = entries.sorted { $0.lastUsed < $1.lastUsed }
        let current = byUse.last { $0.residentByteCost > 0 }
        for pinnedPass in [false, true] {
            for entry in byUse where entry.isPinned == pinnedPass && entry !== current {
                guard total > residentByteBudget else { return }
                guard entry.canEvictResidentImage else { continue }
                total -= entry.residentByteCost
                entry.evictResidentImage()
            }
        }
    }

    /// Full bitmaps nobody asked for in this many seconds; 0 for all of them.
    /// A window that shows one holds it itself.
    func releaseImages(unusedFor seconds: TimeInterval) {
        let now = ProcessInfo.processInfo.systemUptime
        for entry in entries where now - entry.lastUsed >= seconds { entry.evictResidentImage() }
    }

    static let idleSeconds: TimeInterval = 180
    private var idleRelease: DispatchWorkItem?

    /// Three minutes after the last capture or the last look at one, the full
    /// bitmaps go; they used to stay all day.
    private func releaseWhenIdle() {
        idleRelease?.cancel()
        idleRelease = nil
        guard residentPixelBytes > 0 else { return }
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.releaseImages(unusedFor: Self.idleSeconds)
                // One was looked at in between: its three minutes run too.
                if self.entries.contains(where: \.canEvictResidentImage) { self.releaseWhenIdle() }
            }
        }
        idleRelease = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.idleSeconds, execute: work)
    }

    var mostRecent: CaptureHistoryEntry? { entries.first }
}

/// A partial load is exceptional. Keep the unavailable metadata in the
/// original index, not a second, unbounded collection of hidden rows. Only
/// visible IDs, a count and a digest survive between writes. All mutations
/// after construction run in order on captureHistoryIOQueue.
private final class CapturePartialIndex: @unchecked Sendable {
    let count: Int
    private var visible: Set<UUID>
    private var expected: SHA256.Digest

    init(original: Data, visible: Set<UUID>, count: Int) {
        self.count = count
        self.visible = visible
        expected = SHA256.hash(data: original)
    }

    func commit(_ data: Data, ids: [UUID], to url: URL) throws {
        dispatchPrecondition(condition: .onQueue(captureHistoryIOQueue))
        typealias Row = [String: Any]
        let previous = try Data(contentsOf: url)
        let changed = CocoaError(.fileWriteUnknown, userInfo: [
            NSLocalizedDescriptionKey: "Capture history changed. Reopen AOM to review it before saving."
        ])
        guard SHA256.hash(data: previous) == expected,
              let old = try JSONSerialization.jsonObject(with: previous) as? [Row],
              let fresh = try JSONSerialization.jsonObject(with: data) as? [Row],
              fresh.count == ids.count, Set(ids).count == ids.count else { throw changed }

        var updates = Dictionary(uniqueKeysWithValues: zip(ids, fresh))
        var existing: [Row] = []
        var seen = Set<UUID>()
        var preserved = 0
        for row in old {
            guard let raw = row["id"] as? String, let id = UUID(uuidString: raw) else { throw changed }
            guard seen.insert(id).inserted else { continue } // first row wins, as in load()
            if visible.contains(id) {
                // Only a previously visible item can have been removed or expired.
                if let update = updates.removeValue(forKey: id) { existing.append(update) }
            } else {
                guard updates[id] == nil else { throw changed }
                existing.append(row) // including pins, external identity and unknown fields
                preserved += 1
            }
        }
        guard preserved == count else { throw changed }
        let merged = ids.compactMap { updates[$0] } + existing
        let bytes = try JSONSerialization.data(withJSONObject: merged)
        try bytes.write(to: url, options: .atomic)
        expected = SHA256.hash(data: bytes)
        visible = Set(ids)
    }
}
