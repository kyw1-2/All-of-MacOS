import Foundation

/// 7.29 (audit §2.1): clipboard payloads over `ClipboardHistoryArchive.blobThreshold`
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
    public static let maximumPayloadBytes = 20 * 1_024 * 1_024

    /// 9.3.1: a blob's hash as its 32 bytes, and the folder it is in. For each
    /// of a thousand blobs its name was kept as text beside a `URL` of its own.
    private struct Name: Hashable {
        private let a: UInt64, b: UInt64, c: UInt64, d: UInt64

        /// Nil unless it is 64 hexadecimal digits as `sha256Hex` writes them.
        init?(_ hex: String) {
            var a: UInt64 = 0, b: UInt64 = 0, c: UInt64 = 0, d: UInt64 = 0, count = 0
            for byte in hex.utf8 {
                let digit: UInt64
                switch byte {
                case 0x30...0x39: digit = UInt64(byte - 0x30)
                case 0x61...0x66: digit = UInt64(byte - 0x57)
                default: return nil
                }
                switch count / 16 {
                case 0: a = a << 4 | digit
                case 1: b = b << 4 | digit
                case 2: c = c << 4 | digit
                case 3: d = d << 4 | digit
                default: return nil
                }
                count += 1
            }
            guard count == 64 else { return nil }
            (self.a, self.b, self.c, self.d) = (a, b, c, d)
        }
    }
    private struct Folder: Equatable {
        let url: URL
        let encrypted: Bool
    }

    private let lock = NSLock()
    private var folders: [Folder] = []
    /// By name, the place of its folder in `folders`.
    private var locations: [Name: Int] = [:]
    private var cache: [String: Data] = [:]
    private var order: [String] = []
    private var cachedBytes = 0
    /// 7.30 (memory pass): the cache empties after `idleSeconds` without use
    /// and whenever macOS reports memory pressure. Measured on 7.29.2 after
    /// 11 h: 27 MB of `Data` resident, the cache full from one secret scan.
    public static let idleSeconds: Double = 90
    private lazy var idle = ClipboardIdleClear(after: ClipboardBlobVault.idleSeconds) { [weak self] in self?.clearCache() }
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
        guard let size = referencedSize(data) else { return nil }
        let start = data.startIndex + lazyPrefix.count
        return (String(decoding: data[start..<start + 64], as: UTF8.self), size)
    }

    /// The payload's size, from its reference or its bytes.
    public static func size(of data: Data) -> Int { referencedSize(data) ?? data.count }

    /// 9.3.1: read byte by byte. Every trim and every save asks this of every
    /// payload of the history, and each answer was four strings made and
    /// thrown away.
    private static func referencedSize(_ data: Data) -> Int? {
        let head = lazyPrefix.count
        guard data.count > head + 65, data.count < head + 90, data.starts(with: lazyPrefix) else { return nil }
        return data.withUnsafeBytes { bytes -> Int? in
            for index in head..<head + 64 {
                switch bytes[index] {
                case 0x30...0x39, 0x41...0x46, 0x61...0x66: continue
                default: return nil
                }
            }
            guard bytes[head + 64] == UInt8(ascii: ":") else { return nil }
            var size = 0
            for index in head + 65..<bytes.count {
                guard (0x30...0x39).contains(bytes[index]) else { return nil }
                let (tens, over) = size.multipliedReportingOverflow(by: 10)
                let (sum, past) = tens.addingReportingOverflow(Int(bytes[index]) - 0x30)
                guard !over, !past else { return nil }
                size = sum
            }
            return size <= maximumPayloadBytes ? size : nil
        }
    }

    // MARK: Store

    /// Where a blob lives (the store, after loading or writing it). Its file
    /// has its name.
    public func register(name: String, file: URL, encrypted: Bool) {
        guard let key = Name(name) else { return }
        let folder = Folder(url: file.deletingLastPathComponent(), encrypted: encrypted)
        lock.lock(); defer { lock.unlock() }
        if let index = folders.firstIndex(of: folder) {
            locations[key] = index
        } else {
            folders.append(folder)
            locations[key] = folders.count - 1
        }
    }

    public func isRegistered(_ name: String) -> Bool {
        guard let key = Name(name) else { return false }
        lock.lock(); defer { lock.unlock() }
        return locations[key] != nil
    }

    /// The payload behind `data`: the bytes themselves when they aren't a
    /// reference, the decrypted blob when they are, nil when that blob is
    /// gone or no longer matches its hash.
    /// `caching: false` for one-pass reads over many entries (the secret
    /// scan, search): they read through without filling the cache that
    /// paste and preview reuse.
    public func resolve(_ data: Data, caching: Bool = true) -> Data? {
        guard let (name, _) = Self.parse(data), let key = Name(name) else { return data }
        lock.lock()
        if let hit = cache[name] {
            order.removeAll { $0 == name }; order.append(name)
            idle.touch()
            lock.unlock()
            return hit
        }
        let folder = locations[key].map { folders[$0] }
        lock.unlock()
        // A reference no store registered is ordinary copied text that only
        // looks like one.
        guard let folder else { return data }
        guard let stored = try? Data(contentsOf: folder.url.appendingPathComponent(name, isDirectory: false), options: .mappedIfSafe),
              let payload = try? (folder.encrypted ? ClipboardArchiveEncryption.decrypt(stored) : stored),
              payload.sha256Hex == name else { return nil }
        if caching { remember(name, payload) }
        return payload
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
        idle.touch()
    }

    /// Bytes decrypted and kept now (tests, diagnostics).
    public var cachedByteCount: Int { lock.lock(); defer { lock.unlock() }; return cachedBytes }

    public func clearCache() {
        lock.lock(); cache.removeAll(); order.removeAll(); cachedBytes = 0; lock.unlock()
    }
}

/// Empties a cache once nothing has used it for a while. 8.19 perf: one
/// pending check at a time. Each use only notes the time, and the one check
/// arms itself again for what is left; every hit used to queue its own, so
/// scrolling a list of pictures left a hundred wakeups behind.
public final class ClipboardIdleClear: @unchecked Sendable {
    private let seconds: Double
    private let clear: @Sendable () -> Void
    private let lock = NSLock()
    private var lastUse: TimeInterval = 0
    private var isPending = false

    public init(after seconds: Double, clear: @escaping @Sendable () -> Void) {
        self.seconds = seconds
        self.clear = clear
    }

    /// It was used now.
    public func touch() {
        lock.lock()
        lastUse = ProcessInfo.processInfo.systemUptime
        let arms = !isPending
        isPending = true
        lock.unlock()
        if arms { check(after: seconds) }
    }

    private func check(after delay: Double) {
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            lock.lock()
            let left = seconds - (ProcessInfo.processInfo.systemUptime - lastUse)
            isPending = left > 0.5
            lock.unlock()
            if left > 0.5 { check(after: left) } else { clear() }
        }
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
