import Foundation

/// 7.29 (audit §2.1): clipboard payloads over `ClipboardStore.blobThreshold`
/// stay in their encrypted blob files instead of in memory. An entry holds
/// a small lazy reference in place of such a payload —
/// `AOMLAZY1:<sha256>:<byte count>` — and the bytes are read, decrypted and
/// checked against the hash only when something needs them (paste, preview,
/// OCR, export), through a small LRU cache. Measured on 7.28.1: 1,362
/// resident payloads, 84 MB, for a 76 MB blob folder.
///
/// The reference is an in-memory form only: `persist` writes the history-v3
/// index form (`AOMBLOB1:<sha256>`) for it, never this one.
public final class ClipboardBlobVault: @unchecked Sendable {
    public static let shared = ClipboardBlobVault()
    public static let lazyPrefix = Data("AOMLAZY1:".utf8)
    /// Decrypted payloads kept for reuse (a few full-size images).
    public static let cacheLimit = 24 << 20

    private let lock = NSLock()
    private var locations: [String: (file: URL, encrypted: Bool)] = [:]
    private var cache: [String: Data] = [:]
    private var order: [String] = []
    private var cachedBytes = 0
    /// 7.30 (memory pass): the cache empties after `idleSeconds` without use
    /// and whenever macOS reports memory pressure. Measured on 7.29.2 after
    /// 11 h: 27 MB of `Data` resident, the cache full from one secret scan.
    public static let idleSeconds: Double = 90
    private var lastUse: TimeInterval = 0
    private var idleClearPending = false
    private var pressureSource: DispatchSourceMemoryPressure?

    public init() {
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .global(qos: .utility))
        source.setEventHandler { [weak self] in self?.clearCache() }
        source.resume()
        pressureSource = source
    }

    // MARK: References (pure)

    public static func reference(name: String, size: Int) -> Data {
        lazyPrefix + Data("\(name):\(size)".utf8)
    }

    /// The hash and size of a lazy reference; nil for any other bytes.
    public static func parse(_ data: Data) -> (name: String, size: Int)? {
        guard data.count > lazyPrefix.count + 65, data.count < lazyPrefix.count + 90,
              data.starts(with: lazyPrefix) else { return nil }
        let text = String(decoding: data.dropFirst(lazyPrefix.count), as: UTF8.self)
        let parts = text.split(separator: ":", maxSplits: 1)
        guard parts.count == 2, parts[0].count == 64, parts[0].allSatisfy(\.isHexDigit),
              let size = Int(parts[1]), size >= 0 else { return nil }
        return (String(parts[0]), size)
    }

    /// The payload's size, from its reference or its bytes.
    public static func size(of data: Data) -> Int { parse(data)?.size ?? data.count }

    // MARK: Store

    /// Where a blob lives (the store, after loading or writing it).
    public func register(name: String, file: URL, encrypted: Bool) {
        lock.lock(); locations[name] = (file, encrypted); lock.unlock()
    }

    public func isRegistered(_ name: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return locations[name] != nil
    }

    /// The payload behind `data`: the bytes themselves when they aren't a
    /// reference, the decrypted blob when they are, nil when that blob is
    /// gone or no longer matches its hash.
    /// `caching: false` for one-pass reads over many entries (the secret
    /// scan, search): they read through without filling the cache that
    /// paste and preview reuse.
    public func resolve(_ data: Data, caching: Bool = true) -> Data? {
        guard let (name, _) = Self.parse(data) else { return data }
        lock.lock()
        if let hit = cache[name] {
            order.removeAll { $0 == name }; order.append(name)
            lock.unlock()
            scheduleIdleClear()
            return hit
        }
        let location = locations[name]
        lock.unlock()
        // A reference no store registered is ordinary copied text that only
        // looks like one.
        guard let location else { return data }
        guard let stored = try? Data(contentsOf: location.file, options: .mappedIfSafe),
              let payload = try? (location.encrypted ? ClipboardArchiveEncryption.decrypt(stored) : stored),
              payload.sha256Hex == name else { return nil }
        if caching { remember(name, payload) }
        return payload
    }

    /// Clears the cache once it has gone `idleSeconds` without a hit or a fill.
    /// 8.19 perf: one pending check at a time. Each hit used to queue its
    /// own 90 s closure, so scrolling a list of cached images left a hundred
    /// wakeups behind; now a hit only notes the time, and the one pending
    /// check re-arms itself for what is left.
    private func scheduleIdleClear() {
        lock.lock()
        lastUse = ProcessInfo.processInfo.systemUptime
        let arm = !idleClearPending
        idleClearPending = true
        lock.unlock()
        if arm { armIdleClear(after: Self.idleSeconds) }
    }

    private func armIdleClear(after delay: Double) {
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let remaining = Self.idleSeconds - (ProcessInfo.processInfo.systemUptime - self.lastUse)
            if remaining > 0.5 {
                self.lock.unlock()
                self.armIdleClear(after: remaining)
                return
            }
            self.idleClearPending = false
            self.lock.unlock()
            self.clearCache()
        }
    }

    private func remember(_ name: String, _ payload: Data) {
        guard payload.count <= Self.cacheLimit / 2 else { return }
        lock.lock(); defer { lock.unlock() }
        if cache[name] == nil { cachedBytes += payload.count; order.append(name) }
        cache[name] = payload
        while cachedBytes > Self.cacheLimit, let oldest = order.first {
            order.removeFirst()
            cachedBytes -= cache.removeValue(forKey: oldest)?.count ?? 0
        }
        // `scheduleIdleClear` takes the lock itself.
        DispatchQueue.global(qos: .utility).async { [weak self] in self?.scheduleIdleClear() }
    }

    /// Bytes decrypted and kept now (tests, diagnostics).
    public var cachedByteCount: Int { lock.lock(); defer { lock.unlock() }; return cachedBytes }

    public func clearCache() {
        lock.lock(); cache.removeAll(); order.removeAll(); cachedBytes = 0; lock.unlock()
    }
}

extension ClipboardEntry {
    /// The payloads with lazy references read back (paste, export).
    public var resolvedItems: [[String: Data]] {
        items.map { item in
            var out: [String: Data] = [:]
            for (type, data) in item { if let value = ClipboardBlobVault.shared.resolve(data) { out[type] = value } }
            return out
        }
    }

    /// One representation's payload, read back if it is a reference.
    public func payload(_ type: String, in index: Int = 0) -> Data? {
        guard items.indices.contains(index), let data = items[index][type] else { return nil }
        return ClipboardBlobVault.shared.resolve(data)
    }

    /// Whether any payload is still in memory over `threshold` bytes.
    public func hasResidentPayload(over threshold: Int) -> Bool {
        items.contains { $0.values.contains { ClipboardBlobVault.parse($0) == nil && $0.count > threshold } }
    }
}
