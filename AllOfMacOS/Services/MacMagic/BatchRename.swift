import AOMCore
import Foundation

/// 7.2.2 (audit N01, B02, B07): Batch Rename shows every new name before
/// anything moves, refuses the whole set when one name is a problem, puts
/// the moved files back if a later move fails, and can be undone.
///
/// The name template: `{name}` is the original name without its extension,
/// `{n}` the number (`{nn}`, `{nnn}` pad it to two or three digits), `{date}`
/// today as 2026-11-21. With text to find, only that text is replaced (then
/// the tokens in the result are filled in); with nothing to find, the
/// template is the whole new name — so "{n}" alone numbers the files, which
/// 7.2.1 silently ignored (B07). Extensions always stay.
enum BatchRename {
    struct Row: Identifiable, Equatable {
        var id: URL { source }
        let source: URL
        /// The new file name, extension included.
        let newName: String
        /// Why this row can't be renamed; the set runs only with none.
        var problem: String?
        /// 7.3: the file's device and inode when the preview was made; the
        /// rename refuses a file that was replaced since.
        var identity: String? = nil

        var target: URL { source.deletingLastPathComponent().appendingPathComponent(newName) }
        var changes: Bool { newName != source.lastPathComponent }
    }

    struct Preset: Identifiable, Equatable {
        let id: String
        let title: String
        let find: String
        let replace: String
    }

    static let presets: [Preset] = [
        .init(id: "replace", title: "Replace Text", find: "", replace: ""),
        .init(id: "number", title: "Add Numbers", find: "", replace: "{name} {n}"),
        .init(id: "sequence", title: "Number Only", find: "", replace: "{nn}"),
        .init(id: "date", title: "Date in Front", find: "", replace: "{date} {name}"),
        .init(id: "dashes", title: "Spaces to Dashes", find: " ", replace: "-")
    ]

    /// With text to find, the tokens are filled in the replacement only:
    /// braces already in the file's name ("report-{n}.txt") stay as they
    /// are, and a name without the text is left alone (7.3, Codex probe).
    static func newBaseName(_ name: String, find: String, template: String, number: Int, dateText: () -> String) -> String {
        if find.isEmpty { return template.isEmpty ? name : expand(template, name: name, number: number, dateText: dateText) }
        guard name.contains(find) else { return name }
        return name.replacingOccurrences(of: find, with: expand(template, name: name, number: number, dateText: dateText))
    }

    /// 7.3 (Codex 7.2.3 audit, efficiency): 7.2.3 made a DateFormatter for
    /// every name with a brace in it, "{name}-{n}" included — 92 ms for a
    /// 1,000-file preview against 29 ms now. The date is asked for only when
    /// the template has {date}, and the preview asks once per set.
    static func expand(_ text: String, name: String, number: Int, dateText: () -> String) -> String {
        withoutActuallyEscaping(dateText) { fill(text, name: name, number: number, dateText: $0) }
    }

    private static func fill(_ text: String, name: String, number: Int, dateText: @escaping () -> String) -> String {
        guard text.contains("{") else { return text }
        // 9.6.2: once, from the front: a file called "report-{n}" keeps its braces.
        let tokens: [(String, () -> String)] = [("{name}", { name }), ("{nnn}", { String(format: "%03d", number) }),
                                                ("{nn}", { String(format: "%02d", number) }), ("{n}", { String(number) }), ("{date}", dateText)]
        var result = "", rest = Substring(text)
        while let brace = rest.firstIndex(of: "{") {
            result += rest[..<brace]
            rest = rest[brace...]
            if let (token, value) = tokens.first(where: { rest.hasPrefix($0.0) }) {
                result += value()
                rest = rest.dropFirst(token.count)
            } else {
                result += "{"
                rest = rest.dropFirst()
            }
        }
        return result + rest
    }

    /// Pure: 2026-11-21 in the Mac's time zone, without a formatter.
    static func dateString(_ date: Date, calendar: Calendar = Calendar(identifier: .gregorian)) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// What the disk holds where the files are, read once when the preview
    /// opens. 9.2 (re-review 07-24): each file and each new name was looked
    /// up again at each letter typed. `apply` looks again before it renames.
    struct Disk: Sendable {
        private struct Folder: Sendable {
            let names: Set<String>
            let isCaseSensitive: Bool
        }

        private var folders: [String: Folder] = [:]
        private var identities: [URL: String] = [:]

        init(_ urls: [URL]) {
            for url in urls {
                identities[url] = FolderRulesSafety.identity(url)
                let folder = url.deletingLastPathComponent()
                guard folders[folder.path] == nil,
                      let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { continue }
                let volume = try? folder.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey])
                let isCaseSensitive = volume?.volumeSupportsCaseSensitiveNames == true
                folders[folder.path] = Folder(names: Set(isCaseSensitive ? names : names.map { $0.lowercased() }),
                                              isCaseSensitive: isCaseSensitive)
            }
        }

        func identity(of url: URL) -> String? { identities[url] }

        /// Whether the name is taken; a folder that can't be listed is asked.
        func holds(_ url: URL) -> Bool {
            guard let folder = folders[url.deletingLastPathComponent().path] else {
                return FileManager.default.fileExists(atPath: url.path)
            }
            let name = url.lastPathComponent
            return folder.names.contains(folder.isCaseSensitive ? name : name.lowercased())
        }
    }

    /// The preview. `identity` tells which file is at a path and `exists`
    /// whether a path is taken; both ask the disk unless they are given.
    static func plan(_ urls: [URL], find: String, template: String, startingNumber: Int = 1, date: Date = Date(),
                     identity: (URL) -> String? = { FolderRulesSafety.identity($0) },
                     exists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }) -> [Row] {
        var rows: [Row] = []
        rows.reserveCapacity(urls.count)
        var cachedDate: String?
        let dateText = { () -> String in
            if let cachedDate { return cachedDate }
            let text = dateString(date)
            cachedDate = text
            return text
        }
        for (index, url) in urls.enumerated() {
            let (number, overflow) = startingNumber.addingReportingOverflow(index)
            let name = url.deletingPathExtension().lastPathComponent
            let ext = url.pathExtension
            let base = overflow ? "" : newBaseName(name, find: find, template: template, number: number, dateText: dateText)
                .trimmingCharacters(in: .whitespaces)
            let filename = ext.isEmpty ? base : "\(base).\(ext)"
            var row = Row(source: url, newName: filename)
            row.identity = identity(url)
            if base.isEmpty || base == "." || base == ".." { row.problem = "The new name is empty" }
            else if base.contains("/") || base.contains(":") || base.contains("\0") { row.problem = "Names can't contain / or :" }
            else if filename.utf8.count > 255 { row.problem = "The new name is too long" }
            rows.append(row)
        }
        // Case-insensitive like APFS: "a.txt" and "A.txt" are one name.
        let sources = Set(urls.map { key($0) })
        // 7.27: names this set gives up are free for it: swaps (a↔b) and
        // shifts (01→02, 02→03) run in two phases through temporary names.
        let renamedAway = Set(rows.filter { $0.problem == nil && $0.changes }.map { key($0.source) })
        var seen: [String: Int] = [:]
        for index in rows.indices where rows[index].problem == nil {
            let target = key(rows[index].target)
            if let first = seen[target] {
                rows[index].problem = "Same new name as “\(rows[first].source.lastPathComponent)”"
                continue
            }
            seen[target] = index
            // Another file already has the name (a file of this set that is
            // being renamed away still counts: the moves aren't reordered).
            if rows[index].changes, target != key(rows[index].source), exists(rows[index].target), !renamedAway.contains(target) {
                rows[index].problem = sources.contains(target) ? "Another file here has this name now" : "A file with this name exists"
            }
        }
        return rows
    }

    static func key(_ url: URL) -> String { url.standardizedFileURL.path.lowercased() }

    /// The moves that were made, for Undo. `identity` (device and inode) is
    /// the file's at `to` right after its move.
    struct Move: Equatable {
        var from: URL
        var to: URL
        var identity: String?
        var sourceIdentity: String? = nil
    }

    private static func report(_ moves: [Move]) {
        FilesTransfer.Move.report(moves.map { ($0.from, $0.to, $0.sourceIdentity, $0.identity) })
    }

    struct Done: Equatable {
        var moves: [Move]
    }

    enum Failure: LocalizedError {
        case problems(Int)
        case moveFailed(name: String, reason: String, restored: Bool)
        case changedSincePreview(name: String)

        var errorDescription: String? {
            switch self {
            case .changedSincePreview(let name):
                return "“\(name)” was replaced or moved after the preview, so nothing was renamed. Open Batch Rename again."
            case .problems(let count): return count == 1 ? "One new name is a problem." : "\(count) new names are problems."
            case .moveFailed(let name, let reason, let restored):
                return "“\(name)” couldn't be renamed (\(reason))." + (restored ? " The files renamed before it were put back." : " Some files couldn't be put back.")
            }
        }
    }

    /// Renames every changing row, or none: a failed move puts the earlier
    /// ones back (B02) — each only while it is still the file that was
    /// renamed (7.3).
    @discardableResult
    static func apply(_ rows: [Row], move: (URL, URL) throws -> Void = defaultMove) throws -> Done {
        let problems = rows.filter { $0.problem != nil }.count
        guard problems == 0 else { throw Failure.problems(problems) }
        // 7.3 (Codex probe): a file replaced after the preview is not the
        // one that was previewed; nothing is renamed.
        if let changed = rows.first(where: { $0.changes && $0.identity != nil && FolderRulesSafety.identity($0.source) != $0.identity }) {
            throw Failure.changedSincePreview(name: changed.source.lastPathComponent)
        }
        let changing = rows.filter(\.changes)
        let sources = Set(changing.map { key($0.source) })
        if changing.contains(where: { key($0.target) != key($0.source) && sources.contains(key($0.target)) }) {
            return try twoPhase(changing.map { ($0.source, $0.target) }, move: move)
        }
        var done: [Move] = []
        for row in rows where row.changes {
            do {
                let before = FolderRulesSafety.identity(row.source)
                try move(row.source, row.target)
                done.append(Move(from: row.source, to: row.target, identity: FolderRulesSafety.identity(row.target), sourceIdentity: before))
            } catch {
                let back = restore(Done(moves: done), move: move, reporting: false)
                let restored = Set(back.done.map { $0.from.path })
                report(done.filter { !restored.contains($0.to.path) })
                throw Failure.moveFailed(name: row.source.lastPathComponent, reason: error.localizedDescription, restored: back.failures.isEmpty)
            }
        }
        report(done)
        return Done(moves: done)
    }

    /// 7.27: every file to a temporary name first, then each to its new name,
    /// so names inside the set can be exchanged. Any failure puts every file
    /// back where it was.
    static func twoPhase(_ pairs: [(from: URL, to: URL)], move: (URL, URL) throws -> Void) throws -> Done {
        typealias Parked = (from: URL, temporary: URL, to: URL, before: String?)
        var parked: [Parked] = []
        var placed: [Parked] = []
        func finished(_ item: Parked) -> Move {
            Move(from: item.from, to: item.to, identity: FolderRulesSafety.identity(item.to), sourceIdentity: item.before)
        }
        func rollBack() -> Bool {
            var clean = true
            var remaining: [Move] = []
            for item in placed.reversed() {
                do { try move(item.to, item.temporary) } catch {
                    clean = false
                    remaining.append(finished(item))
                }
            }
            for item in parked.reversed() { do { try move(item.temporary, item.from) } catch { clean = false } }
            report(remaining)
            return clean
        }
        for pair in pairs {
            let temporary = pair.from.deletingLastPathComponent().appendingPathComponent(".aom-rename-\(UUID().uuidString)")
            let before = FolderRulesSafety.identity(pair.from)
            do { try move(pair.from, temporary) } catch {
                throw Failure.moveFailed(name: pair.from.lastPathComponent, reason: error.localizedDescription, restored: rollBack())
            }
            parked.append((pair.from, temporary, pair.to, before))
        }
        for item in parked {
            do { try move(item.temporary, item.to) } catch {
                throw Failure.moveFailed(name: item.from.lastPathComponent, reason: error.localizedDescription, restored: rollBack())
            }
            placed.append(item)
        }
        let done = placed.map(finished)
        report(done)
        return Done(moves: done)
    }

    /// Puts the names back (newest move first); returns how many couldn't be.
    @discardableResult
    static func undo(_ done: Done, move: (URL, URL) throws -> Void = defaultMove) -> Int {
        undoResult(done, move: move).failures.count
    }

    /// 7.3 (Codex 7.2.3 audit, reproduced): Undo checked paths only, so after
    /// the renamed file was put away and a new file took its name, Undo
    /// "succeeded" and renamed the new file. Each file now goes back only
    /// while it is the one that was renamed (same device and inode — an
    /// edit in place keeps it, a replacement doesn't) and its old name is
    /// free; the others are listed with where they are now.
    static func undoResult(_ done: Done, move: (URL, URL) throws -> Void = defaultMove) -> FilesTransfer {
        restore(done, move: move, reporting: true)
    }

    private static func restore(_ done: Done, move: (URL, URL) throws -> Void, reporting: Bool) -> FilesTransfer {
        var result = FilesTransfer()
        // 7.27: a swap or shift is undone in two phases as well (each old
        // name is another file's new name until everything has moved).
        let newNames = Set(done.moves.map { key($0.to) })
        if done.moves.contains(where: { key($0.from) != key($0.to) && newNames.contains(key($0.from)) }) {
            let unchanged = done.moves.filter { entry in
                FolderRulesSafety.exists(entry.to.path) && (entry.identity == nil || FolderRulesSafety.identity(entry.to) == entry.identity)
            }
            guard unchanged.count == done.moves.count else {
                for entry in done.moves where !unchanged.contains(entry) {
                    result.failures.append(.init(url: entry.to, reason: "“\(entry.to.lastPathComponent)” changed since the rename, so nothing was put back"))
                }
                return result
            }
            do {
                let back = try twoPhase(done.moves.map { ($0.to, $0.from) }, move: move)
                result.done = back.moves.map { .init(from: $0.from, to: $0.to, identity: $0.identity) }
            } catch {
                result.failures.append(.init(url: done.moves[0].to, reason: error.localizedDescription))
            }
            return result
        }
        var restored: [Move] = []
        for entry in done.moves.reversed() {
            let name = entry.to.lastPathComponent
            guard FolderRulesSafety.exists(entry.to.path) else {
                result.failures.append(.init(url: entry.to, reason: "“\(name)” is no longer there"))
                continue
            }
            let before = FolderRulesSafety.identity(entry.to)
            if let identity = entry.identity, before != identity {
                result.failures.append(.init(url: entry.to, reason: "“\(name)” is a different file now, so it was left alone"))
                continue
            }
            let caseOnly = key(entry.from) == key(entry.to)
            guard caseOnly || !FolderRulesSafety.exists(entry.from.path) else {
                result.failures.append(.init(url: entry.to, reason: "a file named “\(entry.from.lastPathComponent)” is there again"))
                continue
            }
            do {
                try move(entry.to, entry.from)
                let after = FolderRulesSafety.identity(entry.from)
                result.done.append(.init(from: entry.to, to: entry.from, identity: after))
                restored.append(Move(from: entry.to, to: entry.from, identity: after, sourceIdentity: before))
            } catch {
                result.failures.append(.init(url: entry.to, reason: FilesFileActions.reason(error)))
            }
        }
        if reporting { report(restored) }
        return result
    }

    /// A move that also handles a change of case only ("a.txt" → "A.txt"),
    /// which goes through a temporary name.
    static func defaultMove(_ from: URL, _ to: URL) throws {
        if key(from) == key(to) {
            let temporary = from.deletingLastPathComponent().appendingPathComponent(".aom-rename-\(UUID().uuidString)")
            try exclusiveMove(from, temporary)
            do { try exclusiveMove(temporary, to) } catch {
                try? exclusiveMove(temporary, from)
                throw error
            }
        } else {
            try exclusiveMove(from, to)
        }
    }

    /// A rename that never replaces a file (RENAME_EXCL): a name taken
    /// between the preview and the move fails instead of losing that file.
    /// Across volumes it falls back to FileManager, which never replaces either.
    static func exclusiveMove(_ from: URL, _ to: URL) throws {
        if renamex_np(from.path, to.path, UInt32(RENAME_EXCL)) == 0 { return }
        let code = errno
        if code == EXDEV || code == ENOTSUP {
            try FileManager.default.moveItem(at: from, to: to)
            return
        }
        throw NSError(domain: NSCocoaErrorDomain, code: code == EEXIST ? NSFileWriteFileExistsError : NSFileWriteUnknownError,
                      userInfo: [NSFilePathErrorKey: to.path,
                                 NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(code))])
    }
}
