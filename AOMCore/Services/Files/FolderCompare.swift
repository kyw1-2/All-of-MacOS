import Foundation

/// 7.5 (Codex F08, ForkLift's Sync preview): what one folder has that the
/// other doesn't. Both trees are walked by relative path; files of the
/// same size are compared byte by byte (equal size and date isn't taken as
/// equal), and only what's missing on one side is offered for copying —
/// nothing that's there already is replaced.
///
/// Names are matched the way the destination sees them: without regard to
/// case unless both volumes are case-sensitive, and always in Unicode's
/// composed form (a Korean name stored decomposed matches the composed one).
/// Links are compared by where they point and never followed; a folder on
/// another volume and `.DS_Store` are left out.
extension Result {
    public var value: Success? { if case .success(let value) = self { return value }; return nil }
}

public enum FolderCompare {
    public enum Status: String, CaseIterable, Identifiable {
        case leftOnly, rightOnly, differs, same, problem
        public var title: String {
            switch self {
            case .leftOnly: return "Only on the Left"
            case .rightOnly: return "Only on the Right"
            case .differs: return "Contents Differ"
            case .same: return "Same"
            case .problem: return "Couldn't Compare"
            }
        }
    }

    public struct Side: Equatable {
        public let url: URL
        public let size: Int64
        public let modified: Date?
        public let isFolder: Bool
        public let isLink: Bool
        /// A folder's files and their total.
        public var files = 1
        public let fingerprint: FileTools.Fingerprint?
        /// A missing folder's tree as compared.
        public var signature: TreeSignature? = nil

        public init(url: URL, size: Int64, modified: Date?, isFolder: Bool, isLink: Bool, files: Int = 1,
                    fingerprint: FileTools.Fingerprint?, signature: TreeSignature? = nil) {
            self.url = url
            self.size = size
            self.modified = modified
            self.isFolder = isFolder
            self.isLink = isLink
            self.files = files
            self.fingerprint = fingerprint
            self.signature = signature
        }
    }

    public struct Item: Identifiable, Equatable {
        /// The relative path as matched ("docs/readme.md").
        public let id: String
        /// As spelled on the side that has it (the left one when both do).
        public let path: String
        public var left: Side?
        public var right: Side?
        /// To sort by: what isn't there is less than nothing.
        public var leftSize: Int64 { left?.size ?? -1 }
        public var rightSize: Int64 { right?.size ?? -1 }
        public var status: Status
        public var note: String?
        /// The folder on the other side a missing item would go into.
        public var otherParent: URL?
        /// Directory object reviewed before its children were listed. Unlike
        /// an item stamp this doesn't change when another child is copied.
        var otherParentIdentity: String? = nil

        /// Only a missing file or folder (not a link) can be copied.
        public var canCopy: Bool { (status == .leftOnly || status == .rightOnly) && !(left?.isLink ?? right?.isLink ?? false) && otherParent != nil && otherParentIdentity != nil }
    }

    public struct Comparison {
        public let left: URL
        public let right: URL
        public var items: [Item]
        public let ignoresCase: Bool
        public func count(_ status: Status) -> Int { items.filter { $0.status == status }.count }
    }

    public enum Failure: LocalizedError, Equatable {
        case notFolder(String)
        case sameFolder
        case nested
        public var errorDescription: String? {
            switch self {
            case .notFolder(let name): return "“\(name)” isn't a folder that can be read"
            case .sameFolder: return "Both sides are the same folder"
            case .nested: return "One folder is inside the other; pick two separate folders"
            }
        }
    }

    // MARK: Comparing

    /// Pure: the name as matched.
    public static func key(_ name: String, ignoresCase: Bool) -> String {
        let composed = name.precomposedStringWithCanonicalMapping
        return ignoresCase ? composed.lowercased() : composed
    }

    private static func directoryIdentity(_ url: URL) -> String? {
        var info = stat()
        guard stat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { return nil }
        // Some servers number a folder anew each time it is looked up.
        var disk = statfs()
        let isLocal = statfs(url.path, &disk) == 0 && disk.f_flags & UInt32(MNT_LOCAL) != 0
        return isLocal ? "\(info.st_dev):\(info.st_ino)" : "\(info.st_dev)"
    }

    static func caseSensitive(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey]))?.volumeSupportsCaseSensitiveNames ?? false
    }

    /// 9.3 (U1): `report` hears what it reads, then how far the contents are,
    /// also inside a big file.
    public static func compare(_ left: URL, _ right: URL, isCancelled: @escaping () -> Bool = { false },
                               report: @escaping (AOMJobProgress) -> Void = { _ in }) throws -> Comparison? {
        for root in [left, right] {
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isDirectory), isDirectory.boolValue,
                  FileManager.default.isReadableFile(atPath: root.path) else { throw Failure.notFolder(root.lastPathComponent) }
        }
        let a = left.resolvingSymlinksInPath().standardizedFileURL.path, b = right.resolvingSymlinksInPath().standardizedFileURL.path
        guard a != b else { throw Failure.sameFolder }
        func inside(_ path: String, _ folder: String) -> Bool { path.hasPrefix(folder.hasSuffix("/") ? folder : folder + "/") }
        guard !inside(a, b), !inside(b, a) else { throw Failure.nested }
        let ignoresCase = !(caseSensitive(left) && caseSensitive(right))
        var items: [Item] = []
        var cancelled = false
        var seen = 0
        let volumes = (volume(left), volume(right))

        // 7.6 (Codex FC04): `relative` is the matching key; `display` keeps
        // the folders' own spelling for the rows.
        func walk(_ l: URL?, _ r: URL?, relative: String, display: String) {
            if cancelled || isCancelled() { cancelled = true; return }
            report(AOMJobProgress("Reading", done: Int64(seen), unit: .items, detail: display))
            let leftIdentity = l.flatMap(directoryIdentity), rightIdentity = r.flatMap(directoryIdentity)
            let leftList = l.map(list), rightList = r.map(list)
            if (l != nil && (leftIdentity == nil || l.flatMap(directoryIdentity) != leftIdentity)) ||
                (r != nil && (rightIdentity == nil || r.flatMap(directoryIdentity) != rightIdentity)) {
                items.append(Item(id: relative, path: display, left: l.flatMap(side), right: r.flatMap(side),
                                  status: .problem, note: "A folder changed while being listed; compare again"))
                return
            }
            if case .failure? = leftList, let l {
                items.append(Item(id: relative, path: display, left: side(l), right: r.flatMap(side), status: .problem, note: "The left folder couldn't be read"))
                return
            }
            if case .failure? = rightList, let r {
                items.append(Item(id: relative, path: display, left: l.flatMap(side), right: side(r), status: .problem, note: "The right folder couldn't be read"))
                return
            }
            let leftNames = (try? leftList?.get()) ?? [], rightNames = (try? rightList?.get()) ?? []
            var leftByKey: [String: [URL]] = [:], rightByKey: [String: [URL]] = [:]
            for url in leftNames { leftByKey[key(url.lastPathComponent, ignoresCase: ignoresCase), default: []].append(url) }
            for url in rightNames { rightByKey[key(url.lastPathComponent, ignoresCase: ignoresCase), default: []].append(url) }
            let keys = Set(leftByKey.keys).union(rightByKey.keys).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            seen += keys.count
            for name in keys {
                if cancelled || isCancelled() { cancelled = true; return }
                let ls = leftByKey[name] ?? [], rs = rightByKey[name] ?? []
                let id = relative.isEmpty ? name : relative + "/" + name
                let shown = (ls.first ?? rs.first).map { (display.isEmpty ? "" : display + "/") + $0.lastPathComponent } ?? id
                // Two names that differ only in case on a case-sensitive side.
                if ls.count > 1 || rs.count > 1 {
                    items.append(Item(id: id, path: shown, left: ls.first.flatMap(side), right: rs.first.flatMap(side), status: .problem,
                                      note: "\((ls.count > 1 ? ls : rs).map(\.lastPathComponent).joined(separator: ", ")) differ only in case; the other side can't hold both"))
                    continue
                }
                let lu = ls.first, ru = rs.first
                let lv = lu.flatMap(side), rv = ru.flatMap(side)
                // 7.6 (Codex FC03): listed but its details couldn't be read is not "missing".
                if (lu != nil && lv == nil) || (ru != nil && rv == nil) {
                    items.append(Item(id: id, path: shown, left: lv, right: rv, status: .problem,
                                      note: "\(lu != nil && lv == nil ? "The left" : "The right") item's details couldn't be read"))
                    continue
                }
                switch (lv, rv) {
                case let (lv?, rv?):
                    let renamed = lu!.lastPathComponent != ru!.lastPathComponent ? "Named “\(ru!.lastPathComponent)” on the right" : nil
                    if lv.isLink || rv.isLink {
                        let targets = (lv.isLink ? linkTarget(lu!) : nil, rv.isLink ? linkTarget(ru!) : nil)
                        if lv.isLink, rv.isLink, targets.0 == nil || targets.1 == nil {
                            items.append(Item(id: id, path: shown, left: lv, right: rv, status: .problem, note: "Where a link points couldn't be read"))
                        } else {
                            let same = lv.isLink && rv.isLink && targets.0 == targets.1
                            items.append(Item(id: id, path: shown, left: lv, right: rv, status: same ? .same : .differs,
                                              note: same ? renamed : "Links are compared by where they point"))
                        }
                    } else if lv.isFolder && rv.isFolder {
                        if volume(lu!) != volumes.0 || volume(ru!) != volumes.1 {
                            items.append(Item(id: id, path: shown, left: lv, right: rv, status: .problem, note: "On another volume; not compared"))
                        } else {
                            walk(lu, ru, relative: id, display: shown)
                        }
                    } else if lv.isFolder != rv.isFolder {
                        items.append(Item(id: id, path: shown, left: lv, right: rv, status: .problem,
                                          note: "A folder on one side and a file on the other"))
                    } else {
                        // Same size: compared later, byte by byte.
                        items.append(Item(id: id, path: shown, left: lv, right: rv, status: lv.size == rv.size ? .same : .differs,
                                          note: renamed))
                    }
                case let (lv?, nil):
                    if lv.isFolder, volume(lu!) != volumes.0 {
                        items.append(Item(id: id, path: shown, left: lv, right: nil, status: .problem, note: "On another volume; not compared or copied"))
                    } else {
                        items.append(Item(id: id, path: shown, left: lv.isFolder ? folderTotals(lv, isCancelled) : lv, right: nil, status: .leftOnly,
                                          note: lv.isLink ? "A link; links aren't copied" : nil, otherParent: r, otherParentIdentity: rightIdentity))
                    }
                case let (nil, rv?):
                    if rv.isFolder, volume(ru!) != volumes.1 {
                        items.append(Item(id: id, path: shown, left: nil, right: rv, status: .problem, note: "On another volume; not compared or copied"))
                    } else {
                        items.append(Item(id: id, path: shown, left: nil, right: rv.isFolder ? folderTotals(rv, isCancelled) : rv, status: .rightOnly,
                                          note: rv.isLink ? "A link; links aren't copied" : nil, otherParent: l, otherParentIdentity: leftIdentity))
                    }
                default:
                    break
                }
            }
        }

        walk(left, right, relative: "", display: "")
        // Same-size files: the contents decide.
        let pairs = items.indices.filter { index in
            items[index].status == .same && items[index].left.map { !$0.isFolder && !$0.isLink } == true
        }
        var tally = AOMJobTally(bytes: pairs.reduce(0) { $0 + (items[$1].left?.size ?? 0) }, items: pairs.count)
        for (number, index) in pairs.enumerated() {
            if cancelled || isCancelled() { cancelled = true; break }
            guard let l = items[index].left, let r = items[index].right else { continue }
            let path = items[index].path
            func say() {
                report(AOMJobProgress("Comparing", done: Int64(number + 1), total: Int64(pairs.count), part: tally.part, detail: path))
            }
            tally.next(l.size)
            say()
            switch sameContents(l.url, r.url, isCancelled: isCancelled, read: { tally.add($0); say() }) {
            case .some(true): break
            case .some(false): items[index].status = .differs
            case nil:
                if isCancelled() { cancelled = true; break }
                items[index].status = .problem
                items[index].note = "One of the two couldn't be read"
            }
        }
        guard !cancelled, !isCancelled() else { return nil }
        return Comparison(left: left, right: right, items: items, ignoresCase: ignoresCase)
    }

    private static func list(_ folder: URL) -> Result<[URL], Error> {
        Result {
            try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey,
                                                                                                .fileSizeKey, .contentModificationDateKey],
                                                        options: []).filter { $0.lastPathComponent != ".DS_Store" }
        }
    }

    public static func side(_ url: URL) -> Side? {
        guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]) else { return nil }
        let isLink = values.isSymbolicLink == true
        return Side(url: url, size: Int64(values.fileSize ?? 0), modified: values.contentModificationDate,
                    isFolder: !isLink && values.isDirectory == true, isLink: isLink, fingerprint: FileTools.fingerprint(url))
    }

    /// A folder's files and their total, plus a signature of the tree
    /// (count, bytes, newest change, the folder's own identity) that copying
    /// checks again (7.6, Codex FC01).
    private static func folderTotals(_ side: Side, _ isCancelled: () -> Bool) -> Side {
        guard let tree = treeSignature(side.url, isCancelled: isCancelled) else { return side }
        var copy = Side(url: side.url, size: tree.bytes, modified: side.modified, isFolder: true, isLink: false,
                        files: tree.files, fingerprint: side.fingerprint)
        copy.signature = tree
        return copy
    }

    public struct TreeSignature: Equatable {
        public var identity: String?
        public var files = 0
        public var bytes: Int64 = 0
        public var newest: TimeInterval = 0
        /// Every item's relative path, kind, size, date and link target folded
        /// together (order-free), so a rename, an empty folder or a re-pointed
        /// link changes it too (Gemini 7.6 review).
        public var digest: UInt64 = 0
    }

    enum TreeCheck {
        /// To show or compare: what can't be read is left out.
        case look
        /// The original of a move, before it is removed: all of it, down to
        /// each file's number and last change. Nil when something can't be read.
        case original
        /// Its copy, before and after it gets its name: all names, kinds and
        /// sizes. Not numbers and dates: some disks number files by their
        /// names, or round a date once it is written.
        case copy
    }

    static func treeSignature(_ folder: URL) -> TreeSignature {
        treeSignature(folder, isCancelled: { false }) ?? TreeSignature()
    }

    /// Nil when stopped. 9.2 (re-review 10-23): asked every 256 items; Stop
    /// waited for the end of a folder that is on one side only. The way to an
    /// item's folder is resolved once for all that are in it.
    static func treeSignature(_ folder: URL, check: TreeCheck = .look, isCancelled: () -> Bool) -> TreeSignature? {
        let forMove = check != .look
        var signature = TreeSignature(identity: FileTools.anyIdentity(folder))
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]
        let device = volume(folder)
        var incomplete = false
        if forMove {
            var root = stat()
            guard signature.identity != nil, !device.isEmpty, lstat(folder.path, &root) == 0 else { return nil }
            if check == .copy { signature.identity = nil }
            guard root.st_mode & S_IFMT == S_IFDIR else { return signature }
            guard volume(folder.deletingLastPathComponent().resolvingSymlinksInPath()) == device else { return nil }
        }
        let base = folder.resolvingSymlinksInPath().standardizedFileURL.path + "/"
        guard let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: Array(keys), options: [],
                                                              errorHandler: { _, _ in
            incomplete = true
            signature.digest &+= 0x9E37_79B9
            return !forMove
        }) else { return forMove ? nil : signature }
        var parent: (url: URL, path: String)?
        var ended = false
        while !ended {
            if isCancelled() { return nil }
            autoreleasepool {
                for _ in 0..<256 {
                    guard let url = enumerator.nextObject() as? URL else { ended = true; return }
                    guard let values = try? url.resourceValues(forKeys: keys) else { incomplete = true; continue }
                    if values.isDirectory == true, values.isSymbolicLink != true, volume(url) != device {
                        incomplete = true
                        enumerator.skipDescendants()
                        continue
                    }
                    // The parent resolved, the item's own name kept (a link isn't followed).
                    let above = url.deletingLastPathComponent()
                    if parent?.url != above { parent = (above, above.resolvingSymlinksInPath().standardizedFileURL.path + "/") }
                    let path = (parent?.path ?? "") + url.lastPathComponent
                    let relative = path.hasPrefix(base) ? String(path.dropFirst(base.count)) : url.lastPathComponent
                    let modified = check == .copy ? 0 : values.contentModificationDate?.timeIntervalSince1970 ?? 0
                    var line = "\(relative)|\(values.isDirectory == true ? "d" : values.isSymbolicLink == true ? "l" : "f")|\(values.fileSize ?? 0)|\(modified)"
                    if values.isSymbolicLink == true { line += "|" + ((try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) ?? "?") }
                    if check == .original {
                        var item = stat()
                        guard lstat(url.path, &item) == 0 else { incomplete = true; continue }
                        line += "|\(item.st_ino)|\(item.st_ctimespec.tv_sec).\(item.st_ctimespec.tv_nsec)"
                    }
                    signature.digest ^= fnv1a(line)
                    if values.isRegularFile == true {
                        signature.files += 1
                        signature.bytes += Int64(values.fileSize ?? 0)
                        signature.newest = max(signature.newest, modified)
                    }
                }
            }
        }
        return forMove && incomplete ? nil : signature
    }

    /// Pure: FNV-1a over the UTF-8 bytes.
    static func fnv1a(_ text: String) -> UInt64 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 { hash = (hash ^ UInt64(byte)) &* 0x0000_0100_0000_01B3 }
        return hash
    }

    private static func volume(_ url: URL) -> String {
        var status = stat()
        return lstat(url.path, &status) == 0 ? "\(status.st_dev)" : ""
    }

    private static func linkTarget(_ url: URL) -> String? {
        try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)
    }

    /// Whether two files are the same blocks of one APFS disk, as a copy made
    /// there is until one of the two is changed.
    public static func areClones(_ a: URL, _ b: URL) -> Bool {
        let content = { (url: URL) in try? url.resourceValues(forKeys: [.fileContentIdentifierKey]).fileContentIdentifier }
        guard let first = content(a), let second = content(b), first == second else { return false }
        let disk = volume(a)
        return !disk.isEmpty && disk == volume(b)
    }

    /// Byte by byte, stopping at the first difference; nil when unreadable or
    /// cancelled. `read` hears the bytes compared since it last did.
    public static func sameContents(_ a: URL, _ b: URL, isCancelled: () -> Bool = { false }, read: (Int64) -> Void = { _ in }) -> Bool? {
        if areClones(a, b) { return true }
        guard let first = try? FileHandle(forReadingFrom: a), let second = try? FileHandle(forReadingFrom: b) else { return nil }
        defer { try? first.close(); try? second.close() }
        var same: Bool?
        // 9.2: a pool for each megabyte. On this thread none is emptied before
        // the end, so two large files were in memory whole by then.
        while autoreleasepool(invoking: { () -> Bool in
            if isCancelled() { return false }
            // read(upToCount:) gives nil at the end of the file.
            guard let x = Result(catching: { try first.read(upToCount: 1 << 20) ?? Data() }).value,
                  let y = Result(catching: { try second.read(upToCount: 1 << 20) ?? Data() }).value else { return false }
            if x != y { same = false } else if x.isEmpty { same = true }
            read(Int64(x.count))
            return same == nil
        }) {}
        return same
    }

    // MARK: Copying what's missing

    public enum Direction: String, CaseIterable, Identifiable {
        case leftToRight, rightToLeft
        public var title: String { self == .leftToRight ? "Left → Right" : "Right → Left" }
        public var copies: Status { self == .leftToRight ? .leftOnly : .rightOnly }
    }

    public struct CopyResult: Equatable {
        /// Item ids copied.
        public var copied: [String] = []
        public var written: [URL] = []
        /// Item id → why it wasn't copied.
        public var skipped: [String: String] = [:]
        public var cancelled = false
    }
}

extension FolderCompare.Comparison {
    /// The comparison after a copy: what was copied is on both sides, so it is
    /// never copied twice. Reads each copy from the disk.
    public func copying(_ result: FolderCompare.CopyResult, _ direction: FolderCompare.Direction) -> Self {
        let copied = Set(result.copied)
        var next = self
        for index in next.items.indices where copied.contains(next.items[index].id) {
            next.items[index].status = .same
            next.items[index].note = "Copied \(direction.title)"
            // The copy is the other side now.
            guard let source = direction == .leftToRight ? next.items[index].left : next.items[index].right,
                  let parent = next.items[index].otherParent,
                  let copy = FolderCompare.side(parent.appendingPathComponent(source.url.lastPathComponent)) else { continue }
            let filled = copy.isFolder ? FolderCompare.Side(url: copy.url, size: source.size, modified: copy.modified, isFolder: true,
                                                            isLink: false, files: source.files, fingerprint: copy.fingerprint) : copy
            if direction == .leftToRight { next.items[index].right = filled } else { next.items[index].left = filled }
        }
        return next
    }
}

extension FolderCompare {
    /// Copies the picked items that are missing on the other side. Each is
    /// checked again first (the source still what was compared, the name
    /// still free on the other side), copied to a hidden temporary name
    /// and renamed with RENAME_EXCL, so an existing file is never replaced
    /// and a copy cut short leaves no partial file.
    public static func copyMissing(_ picked: [Item], direction: Direction, isCancelled: () -> Bool = { false },
                                   report: (AOMJobProgress) -> Void = { _ in }) -> CopyResult {
        var result = CopyResult()
        func side(_ item: Item) -> Side? { direction == .leftToRight ? item.left : item.right }
        var tally = AOMJobTally(bytes: picked.reduce(0) { $0 + (side($1)?.size ?? 0) }, items: picked.count)
        for (number, item) in picked.enumerated() {
            if isCancelled() { result.cancelled = true; break }
            func say() {
                report(AOMJobProgress("Copying", done: Int64(number + 1), total: Int64(picked.count), unit: .items, part: tally.part,
                                      detail: item.path))
            }
            tally.next(side(item)?.size ?? 0)
            say()
            guard item.status == direction.copies, item.canCopy, let source = side(item),
                  let parent = item.otherParent, let reviewedParent = item.otherParentIdentity else {
                result.skipped[item.id] = "Not missing on the other side"
                continue
            }
            let resolvedParent = parent.resolvingSymlinksInPath().standardizedFileURL
            func stillParent() -> Bool {
                directoryIdentity(parent) == reviewedParent && directoryIdentity(resolvedParent) == reviewedParent
            }
            guard stillParent() else {
                result.skipped[item.id] = "The destination folder changed since the comparison; compare again"
                continue
            }
            // A file must still be the one compared (no fingerprint, no copy);
            // a folder its own identity with the same files (Codex FC01).
            if !source.isFolder {
                guard let then = source.fingerprint, FileTools.fingerprint(source.url) == then else {
                    result.skipped[item.id] = "Changed since the comparison; compare again"
                    continue
                }
            } else if let then = source.signature {
                guard let now = treeSignature(source.url, isCancelled: isCancelled) else { result.cancelled = true; break }
                guard now == then else {
                    result.skipped[item.id] = "The folder changed since the comparison; compare again"
                    continue
                }
            } else {
                result.skipped[item.id] = "Compare again before copying this folder"
                continue
            }
            let destination = parent.appendingPathComponent(source.url.lastPathComponent)
            if FolderRulesSafety.exists(destination.path) {
                result.skipped[item.id] = "Something with this name is there now; nothing was replaced"
                continue
            }
            let stagedFolder = resolvedParent.appendingPathComponent(".aom-copy-\(UUID().uuidString)", isDirectory: true)
            let temporary = stagedFolder.appendingPathComponent("item")
            var stagedIdentity: String?
            defer {
                // The parent may have moved or been replaced. Never remove a
                // newly appeared directory by guessing from its staging name.
                if let stagedIdentity, directoryIdentity(stagedFolder) == stagedIdentity {
                    try? FileManager.default.removeItem(at: stagedFolder)
                }
            }
            do {
                guard stillParent() else { throw CocoaError(.fileWriteNoPermission) }
                // Not by attributes: exFAT and some servers keep none.
                guard mkdir(stagedFolder.path, 0o700) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
                stagedIdentity = directoryIdentity(stagedFolder)
                guard stagedIdentity != nil, stillParent() else { throw CocoaError(.fileWriteNoPermission) }
                if source.isFolder {
                    // File by file, so Stop works inside a big folder (Codex FC02).
                    try copyTree(source.url, to: temporary, isCancelled: isCancelled) { tally.add($0); say() }
                } else {
                    try AOMFileCopy.item(at: source.url, to: temporary, isCancelled: isCancelled) { tally.add($0); say() }
                }
                if isCancelled() { throw CancellationError() }
                guard stillParent(), directoryIdentity(stagedFolder) == stagedIdentity else {
                    result.skipped[item.id] = "The destination folder changed during the copy; compare again"
                    continue
                }
                if renamex_np(temporary.path, destination.path, UInt32(RENAME_EXCL)) != 0 {
                    let code = errno
                    if (code == ENOTSUP || code == EXDEV), !FolderRulesSafety.exists(destination.path) {
                        try FileManager.default.moveItem(at: temporary, to: destination)
                    } else {
                        result.skipped[item.id] = code == EEXIST ? "Something with this name appeared meanwhile; nothing was replaced"
                            : String(cString: strerror(code))
                        continue
                    }
                }
                result.copied.append(item.id)
                result.written.append(destination)
            } catch is CancellationError {
                result.cancelled = true
                break
            } catch {
                result.skipped[item.id] = (error as NSError).localizedDescription
            }
        }
        return result
    }

    /// Copies a folder tree into `destination` (which must not exist): folders
    /// made by name (no path arithmetic), files copied, links copied as links,
    /// another volume not entered. Stop is checked before each item, and a
    /// folder that can't be read fails the whole copy instead of leaving a
    /// hole in it (Gemini 7.6 review). Folders keep their dates.
    static func copyTree(_ source: URL, to destination: URL, isCancelled: () -> Bool, copied: (Int64) -> Void = { _ in }) throws {
        let device = volume(source)
        func copy(_ folder: URL, into target: URL) throws {
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
            let children = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                                                                       options: [])
            for child in children {
                if isCancelled() { throw CancellationError() }
                let to = target.appendingPathComponent(child.lastPathComponent)
                let values = try child.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                if values.isSymbolicLink == true {
                    try FileManager.default.createSymbolicLink(atPath: to.path, withDestinationPath: try FileManager.default.destinationOfSymbolicLink(atPath: child.path))
                } else if values.isDirectory == true {
                    guard volume(child) == device else { continue }
                    try copy(child, into: to)
                } else {
                    try AOMFileCopy.item(at: child, to: to, isCancelled: isCancelled, copied: copied)
                }
            }
            if let dates = try? FileManager.default.attributesOfItem(atPath: folder.path)[.modificationDate] as? Date {
                try? FileManager.default.setAttributes([.modificationDate: dates], ofItemAtPath: target.path)
            }
        }
        try copy(source, into: destination)
    }
}
