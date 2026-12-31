import AOMCore
import Foundation

struct ClipboardPasteEvent: Codable, Equatable, Hashable {
    var entryID: UUID
    var itemClass: ClipboardItemClass
    var sourceBundleID: String?
    var destinationBundleID: String?
    var destinationKind: ClipboardDestinationKind
    var date: Date
}

/// Seals the paste log at rest. Production reuses the clipboard archive's
/// Keychain-held AES-GCM key; isolated test/preview logs stay plaintext in
/// their throwaway directory, and tests may inject a reversible cipher to
/// exercise the encrypted path deterministically.
struct PasteLogCipher: @unchecked Sendable {
    let isEncrypted: Bool
    let seal: (Data) throws -> Data
    let open: (Data) throws -> Data

    static let keychain = PasteLogCipher(isEncrypted: true,
                                         seal: ClipboardArchiveEncryption.encrypt,
                                         open: ClipboardArchiveEncryption.decrypt)
    static let plaintext = PasteLogCipher(isEncrypted: false, seal: { $0 }, open: { $0 })
}

/// Local, capped log of what was pasted where. Production keeps it encrypted
/// (`paste-events-v2.encrypted`) beside the clipboard archive; isolated
/// test/preview runs keep a plaintext `paste-events.json` in their throwaway
/// directory.
///
/// Writes are serialised through one debounced task on a single serial queue
/// with a monotonic revision, so a burst of pastes cannot let an older
/// snapshot land after a newer one, and `erase()` cannot be resurrected by an
/// in-flight write. A Keychain failure never falls back to plaintext: the
/// encrypted file is left untouched and `lastError` is set.
@MainActor
final class ClipboardPasteLog {
    static let limit = 2_000
    private(set) var events: [ClipboardPasteEvent] = []
    private(set) var lastError: String?

    let directory: URL
    private let primaryURL: URL
    private let cipher: PasteLogCipher
    private let saveDelay: UInt64
    private let queue = DispatchQueue(label: "com.kyw.allofmacos.clipboard-paste-log", qos: .utility)
    private let writeRevision = PasteLogRevision()
    /// Testing seams, `nil` in production. `willPersist` runs on the main actor
    /// just before a snapshot is handed to the serial write queue; `didPersist`
    /// runs after that queue block has finished, whether it wrote or was
    /// discarded as stale.
    private let willPersist: (@Sendable () async -> Void)?
    private let didPersist: (@Sendable () async -> Void)?
    private var saveTask: Task<Void, Never>?
    /// Blocked when an existing encrypted log could not be opened, so a
    /// Keychain or decode failure cannot overwrite the only copy.
    private var writable = true
    private var loadingTask: Task<Void, Never>?
    private var isLoading = false
    private var loadGeneration = UUID()

    init(directory: URL, cipher: PasteLogCipher? = nil, saveDelay: UInt64 = 800_000_000,
         willPersist: (@Sendable () async -> Void)? = nil,
         didPersist: (@Sendable () async -> Void)? = nil) {
        self.directory = directory
        let isolated = PresetManager.isRunningTests || PresetManager.isUIPreview
        let interactiveKeychain = cipher == nil && !isolated
        let cipher = cipher ?? (isolated ? .plaintext : .keychain)
        self.cipher = cipher
        self.primaryURL = directory.appendingPathComponent(cipher.isEncrypted ? "paste-events-v2.encrypted" : "paste-events.json")
        self.saveDelay = saveDelay
        self.willPersist = willPersist
        self.didPersist = didPersist
        if interactiveKeychain {
            // SecItemCopyMatching may display SecurityAgent and block until the
            // user authenticates. Never block the main run loop/gesture engine.
            isLoading = true
            let primary = primaryURL, generation = loadGeneration
            loadingTask = Task { [weak self] in
                guard let self else { return }
                let snapshot = await self.onQueue { Self.readSnapshot(primary: primary, cipher: cipher) }
                guard !Task.isCancelled, self.loadGeneration == generation else { return }
                self.apply(snapshot)
            }
        } else {
            // Isolated/injected ciphers cannot present a system prompt.
            apply(Self.readSnapshot(primary: primaryURL, cipher: cipher))
        }
    }

    deinit { saveTask?.cancel(); loadingTask?.cancel() }

    private struct LoadSnapshot {
        var events: [ClipboardPasteEvent] = []
        var writable = true
        var warning: String?
    }

    nonisolated private static func readSnapshot(primary: URL, cipher: PasteLogCipher) -> LoadSnapshot {
        var snapshot = LoadSnapshot()
        guard FileManager.default.fileExists(atPath: primary.path) else { return snapshot }
        do {
            let bytes = try Data(contentsOf: primary)
            snapshot.events = Array(try JSONDecoder().decode([ClipboardPasteEvent].self, from: cipher.open(bytes)).suffix(2_000))
        } catch {
            snapshot.writable = false
            snapshot.warning = (error as? ClipboardArchiveEncryption.Failure)?.localizedDescription
                ?? "The paste log could not be read; it was left unchanged."
        }
        return snapshot
    }

    private func apply(_ snapshot: LoadSnapshot) {
        let pending = events
        isLoading = false
        writable = snapshot.writable
        lastError = snapshot.warning
        // New events can arrive while the Keychain dialog is open. Merge them
        // after the archive and never persist over an archive that failed to load.
        events = Array((snapshot.events + pending).suffix(Self.limit))
        if writable && !pending.isEmpty { scheduleSave() }
    }

    /// Once what was saved has been read.
    func ready() async { await loadingTask?.value }

    func record(_ event: ClipboardPasteEvent) {
        events.append(event)
        if events.count > Self.limit { events.removeFirst(events.count - Self.limit) }
        scheduleSave()
    }

    /// Testing seam: cancel the debounce and write (and await) the current
    /// snapshot, then wait for any queued erase to finish.
    func flush() async {
        await loadingTask?.value
        saveTask?.cancel()
        saveTask = nil
        if !events.isEmpty {
            // Claim a fresh generation so a write already queued by the
            // cancelled debounce cannot land after this one with an equal
            // revision.
            await persist(events, revision: writeRevision.next())
        }
        await barrier()
    }

    var reportEraseFailure: () -> Void = {
        GestureHUD.shared.show(title: "Paste Log Not Erased", detail: "Check storage and permissions, then try again.", kind: .failure)
    }

    func erase() {
        loadGeneration = UUID()
        loadingTask?.cancel()
        loadingTask = nil
        isLoading = false
        writable = true
        lastError = nil
        events.removeAll()
        saveTask?.cancel()
        saveTask = nil
        _ = writeRevision.next()
        let primary = primaryURL
        // Synchronous removal makes the erase visible immediately; the queued
        // copy runs after any in-flight write and deletes a stale resurrection.
        _ = unlink(primary.path)
        let generation = loadGeneration
        queue.async { [weak self] in
            guard unlink(primary.path) != 0, errno != ENOENT else { return }
            AOMMain.async { [weak self] in
                guard let self, self.loadGeneration == generation else { return }
                self.lastError = "The paste log couldn't be erased. Check storage and permissions."
                self.reportEraseFailure()
            }
        }
    }

    private func scheduleSave() {
        guard !isLoading, writable else { return }
        saveTask?.cancel()
        let snapshot = events
        // Claim a fresh revision for this snapshot *before* the debounce runs,
        // so an older in-flight write (which captured an earlier revision)
        // can never land after this newer one.
        let captured = writeRevision.next()
        let delay = saveDelay
        saveTask = Task { [weak self] in
            if delay > 0 { try? await Task.sleep(nanoseconds: delay) }
            guard !Task.isCancelled else { return }
            await self?.persist(snapshot, revision: captured)
        }
    }

    private func persist(_ snapshot: [ClipboardPasteEvent], revision captured: Int) async {
        guard !isLoading, writable else { return }
        await willPersist?()
        let cipher = cipher, primary = primaryURL, directory = directory
        let revisionCounter = writeRevision
        let encrypted = cipher.isEncrypted
        let outcome: Result<Void, Error>? = await onQueue { () -> Result<Void, Error>? in
            guard captured == revisionCounter.current else { return nil }
            do {
                let json = try JSONEncoder().encode(snapshot)
                let payload = encrypted ? try cipher.seal(json) : json
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                // Complete file protection rejects new atomic temporary files
                // on this macOS filesystem (EPERM). AES-GCM protects the payload;
                // atomic replacement and owner-only permissions remain in force.
                try payload.write(to: primary, options: .atomic)
                try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: primary.path)
                return .success(())
            } catch {
                return .failure(error)
            }
        }
        await didPersist?()
        guard let outcome, captured == revisionCounter.current else { return } // superseded by a newer write or an erase
        switch outcome {
        case .success:
            lastError = nil
        case .failure(let error):
            // A Keychain failure must never be "repaired" with a plaintext file.
            lastError = (error as? ClipboardArchiveEncryption.Failure)?.localizedDescription
                ?? error.localizedDescription
        }
    }

    private func barrier() async {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume() }
        }
    }

    private func onQueue<T>(_ work: @escaping () -> T) async -> T {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: work()) }
        }
    }
}

/// Thread-safe monotonic counter shared with the serial write queue so a
/// superseded snapshot can be discarded at execution time.
private final class PasteLogRevision: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    var current: Int { lock.lock(); defer { lock.unlock() }; return value }
    func next() -> Int { lock.lock(); defer { lock.unlock() }; value += 1; return value }
}
