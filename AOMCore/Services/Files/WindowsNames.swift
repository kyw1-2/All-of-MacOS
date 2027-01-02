import Darwin
import Foundation

// 9.4: Korean file names that arrive whole. macOS writes "한" as ㅎ, ㅏ, ㄴ in
// a file's name; Windows and many websites show the letters one by one, and a
// ZIP made by the Finder doesn't say how its names are written. Pure names
// first, then the renaming, in the bytes the disk holds: Foundation takes a
// name apart again on its way to the disk.

public enum WindowsNames {
    /// The name in one piece: "한" as one character.
    public static func whole(_ name: String) -> String { name.precomposedStringWithCanonicalMapping }

    /// Written in pieces that belong together. "é" counts as well as "한".
    public static func isInPieces(_ name: String) -> Bool { !name.unicodeScalars.elementsEqual(whole(name).unicodeScalars) }

    private static let reserved: Set<String> = {
        var names: Set<String> = ["CON", "PRN", "AUX", "NUL"]
        for number in 1...9 { names.formUnion(["COM\(number)", "LPT\(number)"]) }
        return names
    }()

    /// A name Windows takes: whole, without the characters it refuses, a dot
    /// or a space at the end, or the name of a device.
    public static func safe(_ name: String) -> String {
        var safe = String(String.UnicodeScalarView(whole(name).unicodeScalars.map { scalar -> Unicode.Scalar in
            // "/" in the Finder is ":" on the disk.
            if scalar == ":" { return "-" }
            return scalar.value < 32 || "<>\"\\|?*".unicodeScalars.contains(scalar) ? "_" : scalar
        }))
        while let last = safe.last, last == "." || last == " " { safe.removeLast() }
        if safe.isEmpty { return "_" }
        let base = safe.prefix { $0 != "." }
        if reserved.contains(base.uppercased()) { safe.insert("_", at: base.endIndex) }
        return safe
    }

    /// What only a Mac can use stays out of the archive.
    static func isMacOnly(_ name: String) -> Bool {
        name.hasPrefix("._") || [".DS_Store", ".localized", "__MACOSX", ".Spotlight-V100", ".Trashes", ".fseventsd", "Icon\r"].contains(name)
    }

    /// Stateful allocator for a whole Windows archive. Every directory owns
    /// its output name, including inferred parents, so a file cannot consume
    /// that name and two distinct source directories never get merged.
    struct ArchivePaths {
        private struct DirectoryKey: Hashable {
            var selection: Int
            var wirePath: Data
        }

        private var taken = Set<String>()
        private var folders: [DirectoryKey: String] = [:]
        private var nextSuffix: [String: Int] = [:]

        private static func key(_ path: String) -> String {
            path.precomposedStringWithCanonicalMapping.lowercased()
        }

        private mutating func reserve(_ name: String, in parent: String, isDirectory: Bool) -> String {
            let prefix = parent.isEmpty ? "" : parent + "/"
            let original = prefix + name
            let key = Self.key(original)
            if taken.insert(key).inserted { return original }
            let dot = isDirectory ? nil : name.lastIndex(of: ".").flatMap { $0 == name.startIndex ? nil : $0 }
            let base = dot.map { String(name[..<$0]) } ?? name
            let end = dot.map { String(name[$0...]) } ?? ""
            var number = nextSuffix[key] ?? 2
            while true {
                let candidate = "\(prefix)\(base) \(number)\(end)"
                number += 1
                if taken.insert(Self.key(candidate)).inserted {
                    nextSuffix[key] = number
                    return candidate
                }
            }
        }

        mutating func path(_ relative: String, isDirectory: Bool, selection: Int) -> String? {
            let parts = relative.split(separator: "/").map(String.init)
            guard !parts.isEmpty, !parts.contains(where: WindowsNames.isMacOnly) else { return nil }
            var raw = "", parent = ""
            for (index, part) in parts.enumerated() {
                raw += (raw.isEmpty ? "" : "/") + part
                let directory = index < parts.count - 1 || isDirectory
                if !directory { return reserve(WindowsNames.safe(part), in: parent, isDirectory: false) }
                // String equality folds NFC and NFD. Retain the source's exact
                // spelling here, and distinguish separate selected roots too.
                let key = DirectoryKey(selection: selection, wirePath: Data(raw.utf8))
                if let allocated = folders[key] { parent = allocated }
                else {
                    let allocated = reserve(WindowsNames.safe(part), in: parent, isDirectory: true)
                    folders[key] = allocated
                    parent = allocated
                }
            }
            return parent
        }
    }

    /// An entry's path in an archive for Windows; nil: left out. `taken` holds
    /// the paths so far in small letters: Windows knows no difference.
    public static func path(_ relative: String, isDirectory: Bool = false, taken: inout Set<String>) -> String? {
        let parts = relative.split(separator: "/").map(String.init)
        guard !parts.isEmpty, !parts.contains(where: isMacOnly) else { return nil }
        let path = parts.map(safe).joined(separator: "/")
        // Two folders of one name become one, two files don't.
        if isDirectory { return path }
        let folder = path.lastIndex(of: "/").map { String(path[...$0]) } ?? ""
        let name = String(path.dropFirst(folder.count)), dot = name.lastIndex(of: ".").flatMap { $0 == name.startIndex ? nil : $0 }
        let base = dot.map { String(name[..<$0]) } ?? name, end = dot.map { String(name[$0...]) } ?? ""
        var candidate = path, number = 2
        while !taken.insert(candidate.lowercased()).inserted {
            candidate = "\(folder)\(base) \(number)\(end)"
            number += 1
        }
        return candidate
    }
}

/// Gives files their names in one piece, on the disk.
public enum WholeFileNames {
    public struct Result: Equatable {
        public var renamed = 0
        public var failures: [AOMJobFailure] = []
        public init() {}
    }

    public enum Outcome: Equatable {
        case wasWhole, renamed
        case failed(String)
    }

    /// The name as the disk holds it; nil when nothing is there.
    public static func storedName(_ path: String) -> String? {
        var wanted = attrlist()
        wanted.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        wanted.commonattr = attrgroup_t(ATTR_CMN_NAME)
        var buffer = [UInt8](repeating: 0, count: 4 + 8 + 1024)
        let size = buffer.count
        guard getattrlist(path, &wanted, &buffer, size, UInt32(FSOPT_NOFOLLOW)) == 0 else { return nil }
        // The length of all, then where the name is, counted from there, and how long.
        return buffer.withUnsafeBytes { bytes -> String? in
            let place = Int(bytes.loadUnaligned(fromByteOffset: 4, as: Int32.self)), length = Int(bytes.loadUnaligned(fromByteOffset: 8, as: UInt32.self))
            guard place >= 8, length > 1, 4 + place + length <= size else { return nil }
            return String(bytes: bytes[(4 + place)..<(4 + place + length - 1)], encoding: .utf8)
        }
    }

    /// Swift String equality is canonical-equivalence, not directory-entry
    /// equality. Two names can be different hard links to one inode on a
    /// normalization-sensitive filesystem. Require the original spelling
    /// and no separate destination spelling before staging an alias rename.
    static func hasSingleSpelling(_ names: [String], from: String, to: String) -> Bool {
        let old = Array(from.utf8), wanted = Array(to.utf8)
        return old != wanted && names.contains { $0.utf8.elementsEqual(old) }
            && !names.contains { $0.utf8.elementsEqual(wanted) }
    }

    /// Read directory entry bytes, not normalized NSString/URL paths. Do
    /// not collect unrelated names, and distinguish EOF from a partial read.
    private static func diskHasSingleSpelling(_ folder: String, from: String, to: String) throws -> Bool {
        guard let stream = opendir(folder) else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { closedir(stream) }
        var relevant: [String] = []
        let old = Array(from.utf8), wanted = Array(to.utf8)
        while true {
            errno = 0
            guard let entry = readdir(stream) else {
                let code = errno
                guard code == 0 else { throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO) }
                break
            }
            let length = Int(entry.pointee.d_namlen)
            withUnsafePointer(to: &entry.pointee.d_name) { pointer in
                pointer.withMemoryRebound(to: UInt8.self, capacity: length + 1) { bytes in
                    let name = UnsafeBufferPointer(start: bytes, count: length)
                    if name.elementsEqual(old) { relevant.append(from) }
                    else if name.elementsEqual(wanted) { relevant.append(to) }
                }
            }
        }
        return hasSingleSpelling(relevant, from: from, to: to)
    }

    /// One file or folder.
    public static func repair(_ path: String) -> Outcome {
        guard let name = storedName(path) else { return .failed("it isn't there any more") }
        guard WindowsNames.isInPieces(name) else { return .wasWhole }
        let folder = (path as NSString).deletingLastPathComponent, whole = WindowsNames.whole(name)
        let from = "\(folder)/\(name)", to = "\(folder)/\(whole)"
        guard let before = AOMFileSlot.stamp(from) else { return .failed("it isn't there any more") }
        var there = stat()
        if lstat(to, &there) != 0 {
            let code = errno
            guard code == ENOENT else { return .failed(String(cString: strerror(code))) }
            guard AOMFileSlot.stamp(from) == before else { return .failed("the file changed meanwhile") }
            do { try AOMFileSlot.nameNew(from, to) } catch { return .failed(error.localizedDescription) }
            return storedName(to).map(WindowsNames.isInPieces) == false ? .renamed : .failed("this disk writes names in pieces")
        }

        guard before.device == there.st_dev, before.file == there.st_ino else {
            return .failed("another file already has that name")
        }
        // A normalization-insensitive volume can resolve both names to one
        // place, but inode equality alone does not prove they are aliases.
        // A one-link non-directory inode cannot be two directory entries;
        // skip a full parent scan in the ordinary Downloads watcher path.
        if there.st_nlink != 1 || before.kind == S_IFDIR {
            do {
                guard try diskHasSingleSpelling(folder, from: name, to: whole) else {
                    return .failed("couldn't prove the two spellings are one name")
                }
            } catch { return .failed("couldn't check the other name: \(error.localizedDescription)") }
        }
        guard AOMFileSlot.stamp(from) == before, AOMFileSlot.stamp(to) == before else {
            return .failed("the file changed meanwhile")
        }

        // One entry under either spelling: told in one step, so that the file
        // is never without its name.
        guard rename(from, to) == 0 else { return .failed(String(cString: strerror(errno))) }
        guard let held = storedName(to) else { return .failed("it isn't there any more") }
        if !WindowsNames.isInPieces(held) { return .renamed }

        // A disk that keeps the old spelling for a file it finds is told in
        // two steps, neither of which can replace another file.
        let betweenName = ".\(UUID().uuidString).renaming"
        let between = "\(folder)/\(betweenName)"
        do { try AOMFileSlot.nameNew(to, between) } catch { return .failed(error.localizedDescription) }
        guard let staged = AOMFileSlot.stamp(between), staged.device == before.device,
              staged.file == before.file, staged.kind == before.kind else {
            return .failed("couldn't verify the staged file at “\(betweenName)”; inspect it before moving anything")
        }
        guard AOMFileSlot.stamp(between) == staged else {
            return .failed("the staged file at “\(betweenName)” changed meanwhile")
        }
        do { try AOMFileSlot.nameNew(between, to) } catch {
            // Its old name back, unless somebody has taken that as well.
            if AOMFileSlot.stamp(between) != staged || (try? AOMFileSlot.nameNew(between, from)) == nil {
                return .failed("check the same folder for “\(betweenName)”; the original name couldn't be restored safely")
            }
            return .failed(error.localizedDescription)
        }
        return storedName(to).map(WindowsNames.isInPieces) == false ? .renamed : .failed("this disk writes names in pieces")
    }

    /// These and everything in them, the inside first: a folder's own name is
    /// part of the way to what is in it. Blocking.
    public static func repair(_ items: [URL], isCancelled: () -> Bool = { false }, report: (AOMJobProgress) -> Void = { _ in }) -> Result {
        var result = Result()
        func one(_ path: String) {
            switch repair(path) {
            case .wasWhole: break
            case .renamed: result.renamed += 1
            case .failed(let reason): result.failures.append(AOMJobFailure(WindowsNames.whole((path as NSString).lastPathComponent), reason))
            }
        }
        var seen: Int64 = 0
        for item in items {
            var inside: [String] = []
            // Walk only a directory leaf, never a symlink to one. An
            // unreadable subtree is not a complete recursive name repair.
            if AOMFileSlot.stamp(item.path)?.kind == S_IFDIR {
                var scanFailed = false
                let walker = FileManager.default.enumerator(at: item, includingPropertiesForKeys: nil, options: []) { url, error in
                    scanFailed = true
                    result.failures.append(AOMJobFailure(url.lastPathComponent, error.localizedDescription))
                    return false
                }
                guard let walker else {
                    if !scanFailed { result.failures.append(AOMJobFailure(item.lastPathComponent, "couldn't read the folder")) }
                    continue
                }
                for case let url as URL in walker {
                    if isCancelled() { return result }
                    inside.append(url.path)
                }
                guard !scanFailed else { continue }
            }
            for path in inside.reversed() + [item.path] {
                if isCancelled() { return result }
                seen += 1
                report(AOMJobProgress("Checking names", done: seen, unit: .items, detail: (path as NSString).lastPathComponent))
                one(path)
            }
        }
        return result
    }
}

/// Which new files get their name in one piece by themselves. Pure.
public enum NewFileNamePolicy {
    /// A file still changing this recently is left until it rests.
    public static let rest: TimeInterval = 1.5
    /// Names a browser gives a file until it is all there.
    static let unfinished: Set<String> = ["crdownload", "download", "part", "partial", "tmp", "opdownload"]
    /// Folders the Finder shows as one file: their insides have fixed names.
    static let packages: Set<String> = ["app", "framework", "bundle", "photoslibrary", "musiclibrary", "tvlibrary", "imovielibrary", "fcpbundle",
                                        "xcodeproj", "xcworkspace", "playground", "band", "logicx", "sparsebundle", "pkg", "plugin", "lproj"]

    /// `path` under one of `folders`: neither hidden nor inside a package or something a program keeps for itself.
    public static func concerns(_ path: String, folders: [String]) -> Bool {
        guard let folder = folders.first(where: { path.hasPrefix($0 + "/") }) else { return false }
        let parts = path.dropFirst(folder.count + 1).split(separator: "/")
        guard let name = parts.last, !unfinished.contains((String(name) as NSString).pathExtension.lowercased()) else { return false }
        return !parts.contains { $0.hasPrefix(".") || $0 == "node_modules" }
            && !parts.dropLast().contains { packages.contains((String($0) as NSString).pathExtension.lowercased()) }
    }
}
