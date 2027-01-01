import AOMCore
import Foundation

/// 9.5.3: the words of every clip, made ready once for looking through them.
/// Each letter typed into a clipboard search compared the whole text of each
/// clip by the rules of the language (case, accents, width), 60 to 140 ms for
/// 3,000 clips when few of them have the word. Here a clip's words are folded
/// once, and the bytes tell in some 4 ms which clips don't have it.
///
/// It only ever says "not in here". A clip that may have the word, one that
/// isn't ready yet and a word of unusual characters are compared as before, so
/// what is found is the same. Nothing is kept a minute after the last search.
final class ClipboardTextIndex: @unchecked Sendable {
    static let shared = ClipboardTextIndex()

    /// The words, and what they were made of. The strings share the clip's own
    /// storage, so asking whether they are still the same costs nothing.
    private struct Words {
        let version: UUID
        let title: String, source: String?, text: String?, recognized: String?, note: String?, tags: [String]?
        let bytes: [UInt8]

        init(_ entry: ClipboardEntry) {
            version = entry.contentVersion
            title = entry.title; source = entry.sourceName; text = entry.text
            recognized = entry.recognizedText; note = entry.note; tags = entry.tags
            var parts = [entry.title, entry.sourceName, entry.text, entry.recognizedText, entry.note].compactMap { $0 }
            if entry.kind == .file { parts += entry.fileURLs.map(\.path) }
            parts += entry.tagList
            bytes = ClipboardTextIndex.searchBytes(parts)
        }

        func are(of entry: ClipboardEntry) -> Bool {
            version == entry.contentVersion && title == entry.title && source == entry.sourceName && text == entry.text
                && recognized == entry.recognizedText && note == entry.note && tags == entry.tags
        }
    }

    private static let keptFor: TimeInterval = 60
    /// Of one clip, and of all of them together.
    private static let longest = 2_000_000, most = 48_000_000

    private let lock = NSLock()
    private var ready: [UUID: Words] = [:]
    private var size = 0
    private var asked: Int?
    private var used: TimeInterval = 0
    private var isWatched = false

    // MARK: Making it ready

    /// Off the main thread, for the letters that follow. `revision` is the
    /// history's: the same one is made ready once.
    func prepare(_ entries: [ClipboardEntry], revision: Int) {
        lock.lock()
        used = ProcessInfo.processInfo.systemUptime
        let isNew = asked != revision
        asked = revision
        lock.unlock()
        guard isNew else { return }
        Task.detached(priority: .userInitiated) { [self] in make(entries, revision: revision) }
    }

    /// Also stops when the history has changed since: the next one is on its way.
    func make(_ entries: [ClipboardEntry], revision: Int? = nil, byteLimit: Int = ClipboardTextIndex.most) {
        lock.lock()
        let before = ready
        lock.unlock()
        var made: [UUID: Words] = [:], total = 0
        made.reserveCapacity(entries.count)
        for entry in entries {
            if let revision, !isAsked(revision) { return }
            let length = (entry.text?.utf8.count ?? 0) + (entry.recognizedText?.utf8.count ?? 0)
            guard length <= Self.longest, total + length <= byteLimit else { continue }
            let words = before[entry.id].flatMap { $0.are(of: entry) ? $0 : nil } ?? Words(entry)
            guard words.bytes.count <= Self.longest, total + words.bytes.count <= byteLimit else { continue }
            made[entry.id] = words
            total += words.bytes.count
        }
        lock.lock()
        defer { lock.unlock() }
        // Only what is in the history now: a deleted clip's words go too.
        if let revision, asked != revision { return }
        ready = made
        used = ProcessInfo.processInfo.systemUptime
        watch()
    }

    private func isAsked(_ revision: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return asked == revision
    }

    static func remainingLifetime(used: TimeInterval, now: TimeInterval) -> TimeInterval {
        max(0, used + keptFor - now)
    }

    /// With the lock held. Only one pending check, even while typing.
    private func watch(after delay: TimeInterval = ClipboardTextIndex.keptFor) {
        guard !isWatched else { return }
        isWatched = true
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + delay) { [weak self] in self?.letGo() }
    }

    private func letGo() {
        lock.lock()
        defer { lock.unlock() }
        isWatched = false
        let remaining = Self.remainingLifetime(used: used, now: ProcessInfo.processInfo.systemUptime)
        if remaining > 0 { return watch(after: remaining) }
        ready = [:]
        asked = nil
    }

    func forget() {
        lock.lock()
        defer { lock.unlock() }
        ready = [:]
        asked = nil
    }

    // MARK: Asking it

    /// True only when the clip surely has none of `needles`.
    func lacks(_ needles: [[UInt8]], _ entry: ClipboardEntry) -> Bool {
        lock.lock()
        let words = ready[entry.id]
        used = ProcessInfo.processInfo.systemUptime
        lock.unlock()
        guard let words, words.are(of: entry) else { return false }
        return !needles.contains { Self.has(words.bytes, $0) }
    }

    /// What to look for, nil for a word that is compared the old way: one with
    /// marks, signs or letters whose folding is a matter of the language.
    static func needles(for value: String) -> [[UInt8]]? {
        guard !["tr", "az", "lt"].contains(Locale.current.language.languageCode?.identifier) else { return nil }
        var made: [[UInt8]] = []
        // A tag is asked for without its #.
        for word in Set([value, ClipboardTags.normalize(value)]) {
            let bytes = folded(word)
            guard !bytes.isEmpty, isPlain(word), isPlain(String(decoding: bytes, as: UTF8.self)) else { return nil }
            made.append(bytes)
        }
        return made
    }

    private static func isPlain(_ word: String) -> Bool {
        word.unicodeScalars.allSatisfy { scalar in
            if scalar.isASCII { return scalar.value >= 0x20 && scalar.value != 0x7F }
            // Greek's iota is also a mark under a letter.
            if scalar.value == 0x3B9 { return false }
            switch scalar.properties.generalCategory {
            case .nonspacingMark, .enclosingMark, .spacingMark, .format, .control, .unassigned, .privateUse, .modifierSymbol: return false
            default: return true
            }
        }
    }

    /// Whatever the comparison of the language takes for the same becomes the
    /// same here: case, accents, width, and ² or ① for their figures.
    static func folded(_ text: String) -> [UInt8] {
        Array(foldedString(text).utf8)
    }

    // Reserve once, including the final separator. Appending it after a
    // large text otherwise often doubles the buffer kept for that clip.
    static func searchBytes(_ parts: [String]) -> [UInt8] {
        let strings = parts.map(foldedString)
        var bytes: [UInt8] = []
        bytes.reserveCapacity(strings.reduce(strings.count) { $0 + $1.utf8.count })
        for string in strings {
            bytes.append(contentsOf: string.utf8)
            bytes.append(0)
        }
        return bytes
    }

    private static func foldedString(_ text: String) -> String {
        // Swift's ASCII lowercase maps exactly A...Z. Check eight bytes
        // at a time, including unaligned slices, never past the last byte.
        var view = text
        let ascii = view.withUTF8 { buffer -> Bool in
            let raw = UnsafeRawBufferPointer(buffer)
            var i = 0
            while i + 8 <= raw.count {
                if raw.loadUnaligned(fromByteOffset: i, as: UInt64.self) & 0x8080808080808080 != 0 { return false }
                i += 8
            }
            while i < raw.count {
                if raw[i] >= 128 { return false }
                i += 1
            }
            return true
        }
        if ascii { return text.lowercased() }
        return text.precomposedStringWithCompatibilityMapping
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
            .precomposedStringWithCanonicalMapping
    }

    private static func has(_ bytes: [UInt8], _ needle: [UInt8]) -> Bool {
        bytes.withUnsafeBytes { all in
            needle.withUnsafeBytes { part in
                guard let start = all.baseAddress, let wanted = part.baseAddress, all.count >= part.count else { return false }
                return memmem(start, all.count, wanted, part.count) != nil
            }
        }
    }
}
