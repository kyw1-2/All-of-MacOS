import AppKit
import Foundation

/// 8.17 (utility spec v2, U08, after ForkLift's tag picker in its preview
/// panel — `TagPickerView`, `TagAutoCompleteWindow`, `SetTagsActivity`, Ghidra
/// id 33 — and R19): Finder tags in the Files page. The tags are the
/// system's own (`URLResourceKey.tagNamesKey`), so Finder, Spotlight and
/// Folder Rules see a change at once. Edits merge: adding keeps every tag a
/// file had, removing takes only the named one. Links are not followed.
public enum FinderTags {
    public struct Edit: Equatable, Sendable {
        public var add: [String]
        public var remove: [String]
        public init(add: [String] = [], remove: [String] = []) { self.add = add; self.remove = remove }
    }

    /// 9.6.2: what an edit did to one file. Undo takes back this and nothing
    /// else; it wrote the whole old list, over a tag given in the Finder since
    /// and onto another file that had the name by then.
    public struct Change: Equatable, Sendable {
        public var added: [String]
        public var removed: [String]
        var file: UInt64

        public init(from old: [String], to new: [String], file: UInt64) {
            added = new.filter { tag in !old.contains { FinderTags.same($0, tag) } }
            removed = old.filter { tag in !new.contains { FinderTags.same($0, tag) } }
            self.file = file
        }
    }

    static func fileNumber(_ url: URL) -> UInt64? { AOMFileSlot.stamp(url.path)?.file }

    public struct Outcome: Equatable, Sendable {
        /// Every changed file with what changed on it, for one Undo.
        public var before: [URL: Change] = [:]
        public var unchanged = 0
        public var failures: [(url: URL, reason: String)] = []

        public init() {}

        public static func == (lhs: Outcome, rhs: Outcome) -> Bool {
            lhs.before == rhs.before && lhs.unchanged == rhs.unchanged
                && lhs.failures.map(\.url) == rhs.failures.map(\.url) && lhs.failures.map(\.reason) == rhs.failures.map(\.reason)
        }

        /// "Tagged 3 files; 1 couldn't be: …".
        public func summary(verb: String) -> String {
            let changed = before.count
            var text = changed == 0 ? "No file changed" : "\(verb) \(changed) \(changed == 1 ? "file" : "files")"
            if unchanged > 0 { text += ", \(unchanged) already as asked" }
            if !failures.isEmpty {
                text += "; \(failures.count) couldn't be changed"
                if let first = failures.first { text += " (\(first.url.lastPathComponent): \(first.reason))" }
            }
            return text
        }
    }

    /// Tags typed or shown compare without case, as Finder does.
    public static func same(_ lhs: String, _ rhs: String) -> Bool {
        lhs.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare(rhs.trimmingCharacters(in: .whitespaces)) == .orderedSame
    }

    public static func applying(_ edit: Edit, to tags: [String]) -> [String] {
        var result = tags.filter { tag in !edit.remove.contains { same($0, tag) } }
        for raw in edit.add {
            let tag = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !tag.isEmpty, !result.contains(where: { same($0, tag) }) else { continue }
            result.append(tag)
        }
        return result
    }

    /// Why this item can't carry tags, or nil.
    public static func refusal(_ url: URL) -> String? {
        let values = try? url.resourceValues(forKeys: [.isSymbolicLinkKey, .volumeIsReadOnlyKey])
        if values?.isSymbolicLink == true { return "a link isn't tagged; tag its original" }
        if values?.volumeIsReadOnly == true { return "the disk is read-only" }
        return nil
    }

    /// From the disk: a URL keeps what it was asked before, and gave the tags
    /// that had just been written, kept or not (9.3.1).
    public static func read(_ url: URL) -> [String] { (try? readNow(url)) ?? [] }

    /// The same, with why it can't be read: tags nobody could read are not none.
    public static func readNow(_ url: URL) throws -> [String] {
        var fresh = url
        fresh.removeAllCachedResourceValues()
        return try fresh.resourceValues(forKeys: [.tagNamesKey]).tagNames ?? []
    }

    /// Writes merged tags to each file and reads them back; a location that
    /// keeps no Finder tags (some network and virtual volumes) is reported,
    /// never passed as done.
    public static func apply(_ edit: Edit, to urls: [URL],
                             write: (URL, [String]) throws -> Void = { try ($0 as NSURL).setResourceValue($1, forKey: .tagNamesKey) },
                             read: (URL) throws -> [String] = FinderTags.readNow) -> Outcome {
        var outcome = Outcome()
        for url in urls {
            if let refusal = refusal(url) { outcome.failures.append((url, refusal)); continue }
            do {
                let current = try read(url)
                let wanted = applying(edit, to: current)
                guard wanted != current else { outcome.unchanged += 1; continue }
                try write(url, wanted)
                let after = try read(url)
                guard Set(after.map { $0.lowercased() }) == Set(wanted.map { $0.lowercased() }) else {
                    outcome.failures.append((url, "this location doesn't keep Finder tags"))
                    continue
                }
                outcome.before[url] = Change(from: current, to: wanted, file: fileNumber(url) ?? 0)
            } catch {
                outcome.failures.append((url, error.localizedDescription))
            }
        }
        return outcome
    }

    /// Undo: what was added goes and what was removed comes back, on the same
    /// file, beside whatever it was given since.
    public static func restore(_ before: [URL: Change],
                               write: (URL, [String]) throws -> Void = { try ($0 as NSURL).setResourceValue($1, forKey: .tagNamesKey) },
                               read: (URL) throws -> [String] = FinderTags.readNow) -> Int {
        var restored = 0
        for (url, change) in before where (fileNumber(url) ?? 0) == change.file {
            guard let current = try? read(url) else { continue }
            let wanted = applying(Edit(add: change.removed, remove: change.added), to: current)
            if wanted != current, (try? write(url, wanted)) == nil { continue }
            restored += 1
        }
        return restored
    }

    /// For several files: tags every file has, and tags only some have.
    public static func split(_ lists: [[String]]) -> (common: [String], some: [String]) {
        guard !lists.isEmpty else { return ([], []) }
        var all: [String] = []
        for list in lists { for tag in list where !all.contains(where: { same($0, tag) }) { all.append(tag) } }
        let common = all.filter { tag in lists.allSatisfy { $0.contains { same($0, tag) } } }
        return (common, all.filter { tag in !common.contains { same($0, tag) } })
    }

    /// Tags in a folder's listing with how many items carry each, most first.
    public static func counts(_ lists: [[String]]) -> [(tag: String, count: Int)] {
        var counts: [(tag: String, count: Int)] = []
        for list in lists {
            for tag in list {
                if let index = counts.firstIndex(where: { same($0.tag, tag) }) { counts[index].count += 1 }
                else { counts.append((tag, 1)) }
            }
        }
        return counts.sorted { $0.count != $1.count ? $0.count > $1.count : $0.tag.localizedStandardCompare($1.tag) == .orderedAscending }
    }

    /// The chosen tags that nothing in a folder's listing has.
    public static func missing(_ chosen: [String], among counts: [(tag: String, count: Int)]) -> [String] {
        chosen.filter { tag in !counts.contains { same($0.tag, tag) } }
    }

    /// Finder's seven standard tags, in its order, and their colours.
    public struct Standard {
        public let names: [String]
        private let colors: [String: NSColor]

        public init(labels: [String], colors: [NSColor]) {
            // labels[0] is "None"; the rest are the coloured standard tags.
            names = Array(labels.dropFirst())
            self.colors = Dictionary(zip(labels, colors).dropFirst().map { (Self.key($0), $1) }, uniquingKeysWith: { first, _ in first })
        }

        /// Nil for a tag with no colour.
        public func color(of tag: String) -> NSColor? { colors[Self.key(tag)] }

        private static func key(_ tag: String) -> String {
            tag.trimmingCharacters(in: .whitespaces).folding(options: .caseInsensitive, locale: nil)
        }
    }

    private static let known = AOMLocked<Standard?>(nil)
    /// They can be renamed in Finder's settings.
    private static let renamed = NSWorkspace.shared.notificationCenter.addObserver(
        forName: NSWorkspace.didChangeFileLabelsNotification, object: nil, queue: nil) { _ in known.value = nil }

    /// 9.2 (re-review 10-40): read once, and again when Finder says they
    /// changed. Every chip asked the workspace for the names and the colours.
    public static var standard: Standard {
        _ = renamed
        if let read = known.value { return read }
        let read = Standard(labels: NSWorkspace.shared.fileLabels, colors: NSWorkspace.shared.fileLabelColors)
        known.value = read
        return read
    }

    /// Suggestions for a half-typed tag: Finder's standard tags, then tags
    /// seen nearby, without ones the files already have all of.
    public static func suggestions(for typed: String, known: [String], excluding: [String], limit: Int = 8) -> [String] {
        let term = typed.trimmingCharacters(in: .whitespaces).lowercased()
        var seen: [String] = []
        for tag in known where !seen.contains(where: { same($0, tag) }) && !excluding.contains(where: { same($0, tag) }) {
            if term.isEmpty || tag.lowercased().contains(term) { seen.append(tag) }
        }
        let starts = seen.filter { $0.lowercased().hasPrefix(term) }
        return Array((starts + seen.filter { !$0.lowercased().hasPrefix(term) }).prefix(limit))
    }
}
