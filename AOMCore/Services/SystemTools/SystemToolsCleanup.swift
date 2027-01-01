import AppKit
import Darwin

/// One file or folder a cleanup scan proposes. Nothing is touched until the
/// user reviews the list and moves the selected items to the Trash.
public struct CleanupCandidate: Identifiable, Equatable, Hashable {
    public var id: String { url.path }
    public let url: URL
    public let size: Int64
    /// Why it is listed ("Preferences", "Not opened for 94 days").
    public let note: String

    fileprivate struct FileIdentity: Hashable, Sendable {
        let device: dev_t
        let inode: ino_t
        let type: mode_t
        let createdSeconds: Int
        let createdNanos: Int

        init(_ metadata: stat) {
            device = metadata.st_dev; inode = metadata.st_ino
            type = metadata.st_mode & mode_t(S_IFMT)
            createdSeconds = metadata.st_birthtimespec.tv_sec
            createdNanos = metadata.st_birthtimespec.tv_nsec
        }

        static func read(_ url: URL) -> Self? {
            guard url.isFileURL else { return nil }
            return url.withUnsafeFileSystemRepresentation { path in
                var metadata = stat()
                guard let path, lstat(path, &metadata) == 0 else { return nil }
                return Self(metadata)
            }
        }
    }

    fileprivate let reviewedIdentity: FileIdentity?

    public init(url: URL, size: Int64, note: String) {
        self.url = url; self.size = size; self.note = note
        reviewedIdentity = FileIdentity.read(url)
    }

    fileprivate var stillMatchesReviewedItem: Bool {
        guard let reviewedIdentity else { return false }
        return reviewedIdentity == FileIdentity.read(url)
    }
}

fileprivate typealias CleanupIdentity = CleanupCandidate.FileIdentity

/// Directory-relative operations never follow a swapped symlink. Resolve
/// system spelling aliases (e.g. /var and /private/var) before walking each
/// real component, and compare the directory's identity, not its spelling.
fileprivate final class CleanupDirectory {
    static let openFlags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
    let fd: Int32
    init(_ fd: Int32) { self.fd = fd }
    deinit { _ = Darwin.close(fd) }

    var identity: CleanupIdentity? {
        var metadata = stat()
        return fstat(fd, &metadata) == 0 ? CleanupIdentity(metadata) : nil
    }

    func status(_ leaf: String) -> stat? {
        var metadata = stat()
        return fstatat(fd, leaf, &metadata, AT_SYMLINK_NOFOLLOW) == 0 ? metadata : nil
    }

    func isVacant(_ leaf: String) -> Bool {
        var metadata = stat()
        return fstatat(fd, leaf, &metadata, AT_SYMLINK_NOFOLLOW) != 0 && errno == ENOENT
    }

    func matches(_ leaf: String, expected: CleanupIdentity) -> Bool {
        guard let metadata = status(leaf), CleanupIdentity(metadata) == expected else { return false }
        // A file-ID URL cannot distinguish multiple names for the same inode.
        return expected.type == mode_t(S_IFDIR) ||
            (expected.type == mode_t(S_IFREG) && metadata.st_nlink == 1)
    }

    func moveExclusively(_ leaf: String, to destination: CleanupDirectory, named name: String) -> Bool {
        renameatx_np(fd, leaf, destination.fd, name, UInt32(RENAME_EXCL)) == 0
    }
}

fileprivate struct CleanupFolderAnchor: Equatable, Sendable {
    let selectedURL: URL
    let identity: CleanupIdentity

    static func pin(_ url: URL) -> (Self, CleanupDirectory)? {
        guard url.isFileURL, let data = realpath(url.path, nil) else { return nil }
        defer { free(data) }
        guard let canonical = String(validatingUTF8: data) else { return nil }
        let root = Darwin.open("/", CleanupDirectory.openFlags)
        guard root >= 0 else { return nil }
        var directory = CleanupDirectory(root)
        for part in canonical.split(separator: "/") {
            let fd = openat(directory.fd, String(part), CleanupDirectory.openFlags)
            guard fd >= 0 else { return nil }
            directory = CleanupDirectory(fd)
        }
        guard let identity = directory.identity else { return nil }
        return (Self(selectedURL: url, identity: identity), directory)
    }

    func reopen() -> CleanupDirectory? {
        guard let (current, directory) = Self.pin(selectedURL), current.identity == identity else { return nil }
        return directory
    }
}

private final class CleanupUndoStage {
    let parent: CleanupDirectory
    let directory: CleanupDirectory
    let name: String
    private let identity: CleanupIdentity

    init?(under parent: CleanupDirectory) {
        self.parent = parent
        name = "AOM Undo Recovery " + UUID().uuidString
        guard mkdirat(parent.fd, name, mode_t(0o700)) == 0 else { return nil }
        let fd = openat(parent.fd, name, CleanupDirectory.openFlags)
        guard fd >= 0 else { return nil }
        directory = CleanupDirectory(fd)
        guard let identity = directory.identity, let status = parent.status(name),
              CleanupIdentity(status) == identity, status.st_uid == geteuid(), status.st_mode & 0o077 == 0,
              let noACL = acl_init(0) else { return nil }
        self.identity = identity
        defer { _ = acl_free(UnsafeMutableRawPointer(noACL)) }
        // Clear an inherited ACL on AOM's folder, never on the user item.
        guard acl_set_fd_np(fd, noACL, ACL_TYPE_EXTENDED) == 0 || errno == ENOTSUP else { return nil }
    }

    deinit {
        if parent.status(name).map(CleanupIdentity.init) == identity {
            _ = unlinkat(parent.fd, name, AT_REMOVEDIR)
        }
    }
}

/// Scans for the AppCleaner / Pearcleaner style tools and moves what the
/// user picked to the Trash. The new cleanup tools never delete permanently:
/// everything goes through `FileManager.trashItem`, so Put Back works.
public enum CleanupTools {
    /// A receipt is only issued for a reviewed identity still present in
    /// the exact folder returned by the Trash move. URLs alone are not receipts.
    public struct TrashedItem: Equatable, Sendable {
        public let original: URL
        public let inTrash: URL
        fileprivate let originalFolder: CleanupFolderAnchor
        fileprivate let trashFolder: CleanupFolderAnchor
        fileprivate let identity: CleanupIdentity
    }

    public struct RestoreOutcome: Equatable {
        public var restored: [URL] = []
        public var failures: [String] = []
        /// Only receipts for originals still in their verified Trash slot.
        public var retryable: [TrashedItem] = []

        public var summary: String {
            let base = "Put back \(restored.count) item\(restored.count == 1 ? "" : "s")"
            guard !failures.isEmpty else { return base }
            return base + "; \(failures.count) could not be put back: " + failures.prefix(3).joined(separator: "; ")
                + (failures.count > 3 ? "; …" : "")
        }
    }

    public struct TrashOutcome: Equatable {
        public var moved: [URL] = []
        public var trashed: [TrashedItem] = []
        public var freed: Int64 = 0
        public var failures: [String] = []

        public var summary: String {
            var text = "Moved \(moved.count) item\(moved.count == 1 ? "" : "s") (\(AOMFormatters.fileSize(freed))) to the Trash"
            if moved.count > trashed.count {
                text += "; put back \(moved.count - trashed.count) manually in Finder"
            }
            if !failures.isEmpty {
                text += "; \(failures.count) could not be moved: " + failures.prefix(3).joined(separator: "; ")
                    + (failures.count > 3 ? "; …" : "")
            }
            return text
        }
    }

    public static func moveToTrash(_ candidates: [CleanupCandidate], fileManager: FileManager = .default) -> TrashOutcome {
        moveToTrash(candidates) { reference in
            var landed: NSURL?
            try fileManager.trashItem(at: reference, resultingItemURL: &landed)
            return landed.map { $0 as URL }
        }
    }

    /// Filesystem-only injection point for isolated tests, no system Trash.
    static func moveToTrash(_ candidates: [CleanupCandidate], trash: (URL) throws -> URL?) -> TrashOutcome {
        var outcome = TrashOutcome()
        for candidate in candidates {
            let leaf = candidate.url.lastPathComponent
            guard let expected = candidate.reviewedIdentity, candidate.stillMatchesReviewedItem,
                  let (original, parent) = CleanupFolderAnchor.pin(candidate.url.deletingLastPathComponent()),
                  parent.matches(leaf, expected: expected),
                  let reference = (candidate.url as NSURL).fileReferenceURL(),
                  let resolved = (reference as NSURL).filePathURL,
                  let (resolvedParent, resolvedFD) = CleanupFolderAnchor.pin(resolved.deletingLastPathComponent()),
                  resolvedParent.identity == original.identity,
                  resolvedFD.matches(resolved.lastPathComponent, expected: expected),
                  original.reopen()?.matches(leaf, expected: expected) == true else {
                outcome.failures.append("\(leaf): the reviewed file or folder couldn't be verified; rescan or move it in Finder")
                continue
            }
            do {
                let landed = try trash(reference)
                outcome.moved.append(candidate.url)
                outcome.freed += candidate.size
                if let landed, let landed = (landed as NSURL).filePathURL,
                   let (trashFolder, trashFD) = CleanupFolderAnchor.pin(landed.deletingLastPathComponent()),
                   trashFolder.identity.device == original.identity.device,
                   trashFD.matches(landed.lastPathComponent, expected: expected) {
                    outcome.trashed.append(TrashedItem(original: candidate.url, inTrash: landed,
                                                        originalFolder: original, trashFolder: trashFolder, identity: expected))
                }
            } catch {
                let reason = ((error as NSError).userInfo[NSUnderlyingErrorKey] as? NSError)?.localizedDescription ?? error.localizedDescription
                outcome.failures.append("\(leaf): \(reason)")
            }
        }
        return outcome
    }

    public static func restoreFromTrash(_ items: [TrashedItem]) -> RestoreOutcome {
        var outcome = RestoreOutcome()
        for item in items {
            let oldName = item.original.lastPathComponent
            let trashName = item.inTrash.lastPathComponent
            guard let trash = item.trashFolder.reopen(), trash.matches(trashName, expected: item.identity) else {
                outcome.failures.append("\(oldName): the original item is no longer at its verified Trash location")
                continue
            }
            guard let original = item.originalFolder.reopen() else {
                outcome.failures.append("\(oldName): the original folder changed or isn't available")
                outcome.retryable.append(item)
                continue
            }
            guard original.isVacant(oldName) else {
                outcome.failures.append("\(oldName): the original name is occupied or unavailable")
                outcome.retryable.append(item)
                continue
            }
            guard let stage = CleanupUndoStage(under: trash), trash.matches(trashName, expected: item.identity),
                  trash.moveExclusively(trashName, to: stage.directory, named: trashName) else {
                outcome.failures.append("\(oldName): couldn't safely prepare the move; use the Trash in Finder")
                if item.trashFolder.reopen()?.matches(trashName, expected: item.identity) == true {
                    outcome.retryable.append(item)
                }
                continue
            }
            // There is no inode-conditional rename. Check what actually went
            // into the private Trash subfolder before restoring anything.
            if stage.directory.matches(trashName, expected: item.identity),
               let currentOriginal = item.originalFolder.reopen(),
               stage.directory.moveExclusively(trashName, to: currentOriginal, named: oldName) {
                if item.originalFolder.reopen()?.matches(oldName, expected: item.identity) == true {
                    outcome.restored.append(item.original)
                } else {
                    // The correct item was moved to the original directory
                    // inode, but its visible name could not be reconfirmed.
                    outcome.failures.append("\(oldName): check the original folder; the restored location couldn't be confirmed")
                }
            } else if let currentTrash = item.trashFolder.reopen(),
                      stage.directory.moveExclusively(trashName, to: currentTrash, named: trashName) {
                outcome.failures.append("\(oldName): couldn't put it back safely; check the original folder")
                if currentTrash.matches(trashName, expected: item.identity) { outcome.retryable.append(item) }
            } else {
                // Never remove a nonempty staging folder or overwrite a
                // different item that now occupies the old Trash slot.
                outcome.failures.append("\(oldName): check “\(stage.name)” in the Trash in Finder")
            }
        }
        return outcome
    }

    /// Allocated size of a file or a whole folder tree (packages included).
    public static func allocatedSize(_ url: URL) -> Int64 {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey]
        guard let values = try? url.resourceValues(forKeys: keys) else { return 0 }
        guard values.isDirectory == true else {
            return Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
        }
        guard let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys), options: [],
                                                              errorHandler: { _, _ in true }) else { return 0 }
        var total: Int64 = 0
        // 9.2 (re-review 12-10): a pool per item. The files' URLs and values
        // stayed in memory until the whole folder was gone through.
        var finished = false
        while !finished { autoreleasepool {
            guard let file = enumerator.nextObject() as? URL else { finished = true; return }
            total += Int64((try? file.resourceValues(forKeys: keys)).flatMap { $0.totalFileAllocatedSize ?? $0.fileAllocatedSize } ?? 0)
        } }
        return total
    }

    // MARK: - App uninstaller

    /// Decides which ~/Library entries belong to an app. Bundle-ID matches
    /// need a dot boundary ("com.foo.app" matches "com.foo.app.plist" and
    /// "ABCDE12345.com.foo.app" but never "com.foo.application"). Name
    /// matches are exact (case-insensitive) and only in the folders that are
    /// named after apps, and only for names of four or more characters.
    public struct LeftoverMatcher: Equatable {
        public let bundleID: String
        public let appName: String

        /// Folders under ~/Library and whether app-name matches count there.
        public static let locations: [(path: String, label: String, matchesName: Bool)] = [
            ("Application Support", "Application Support", true),
            ("Caches", "Caches", true),
            ("Preferences", "Preferences", false),
            ("Preferences/ByHost", "Preferences", false),
            ("Containers", "Container", false),
            ("Group Containers", "Group Container", false),
            ("Saved Application State", "Saved State", false),
            ("Logs", "Logs", true),
            ("HTTPStorages", "Web Data", false),
            ("WebKit", "Web Data", false),
            ("Cookies", "Cookies", false),
            ("LaunchAgents", "Launch Agent", false),
            ("Application Scripts", "Scripts", false)
        ]

        public enum MatchKind: Equatable { case bundleID, name }

        /// How an entry matched: by the bundle ID (it is the app's) or only
        /// by the app's name (it may belong to another app with that name).
        public func matchKind(_ fileName: String, allowNameMatch: Bool) -> MatchKind? {
            let id = bundleID.lowercased()
            let name = fileName.lowercased()
            guard id.count >= 3 else { return nil }
            // A two-part ID ("com.foo") could be a vendor prefix shared by
            // other apps, so it only matches itself plus a file extension.
            if id.split(separator: ".").count < 3 {
                if name == id || [".plist", ".savedstate", ".binarycookies"].contains(where: { name == id + $0 }) { return .bundleID }
            } else if containsAtBoundary(name, id) {
                return .bundleID
            }
            guard allowNameMatch else { return nil }
            let app = appName.lowercased().trimmingCharacters(in: .whitespaces)
            return app.count >= 4 && name == app ? .name : nil
        }

        /// `id` appears in `name` with a dot (or the string edge) on both sides.
        private func containsAtBoundary(_ name: String, _ id: String) -> Bool {
            var searchRange = name.startIndex..<name.endIndex
            while let found = name.range(of: id, range: searchRange) {
                let beforeOK = found.lowerBound == name.startIndex || name[name.index(before: found.lowerBound)] == "."
                let afterOK = found.upperBound == name.endIndex || name[found.upperBound] == "."
                if beforeOK && afterOK { return true }
                searchRange = name.index(after: found.lowerBound)..<name.endIndex
            }
            return false
        }
    }

    public enum UninstallRefusal: LocalizedError, Equatable {
        case notAnApp, systemApp, isAOM, changed, running(String)
        public var errorDescription: String? {
            switch self {
            case .changed: return "This app changed after the review. Review it again."
            case .notAnApp: return "That isn't an app bundle with a bundle identifier."
            case .systemApp: return "Apps that ship with macOS can't be removed."
            case .isAOM: return "All of MacOS can't uninstall itself from here."
            case .running(let name): return "\(name) is running. Quit it first, then uninstall it."
            }
        }
    }

    public static func uninstallIdentity(for app: URL) throws -> (id: String, name: String) {
        let resolved = app.resolvingSymlinksInPath().standardizedFileURL
        guard resolved.pathExtension.lowercased() == "app", let bundle = Bundle(url: resolved),
              let id = bundle.bundleIdentifier else { throw UninstallRefusal.notAnApp }
        if resolved.path.hasPrefix("/System/") || id.hasPrefix("com.apple.") { throw UninstallRefusal.systemApp }
        if id.hasPrefix(AOMApp.bundleID) { throw UninstallRefusal.isAOM }
        let name = bundle.object(forInfoDictionaryKey: "CFBundleName") as? String
        return (id, name ?? app.deletingPathExtension().lastPathComponent)
    }

    public static func checkUninstallTarget(_ app: URL, expectedID: String? = nil,
                                     isRunning: (String) -> Bool) throws -> (id: String, name: String) {
        let identity = try uninstallIdentity(for: app)
        if let expectedID, identity.id != expectedID { throw UninstallRefusal.changed }
        if isRunning(identity.id) { throw UninstallRefusal.running(identity.name) }
        return identity
    }

    /// One pass over the leftover folders: the matches, and (6.8) the
    /// folders that exist but could not be listed — TCC-protected ones are
    /// asked once, and the review can say what it did not check.
    /// `installedPath`: where the app with an ID is, nil for none.
    public static func leftoverScan(bundleID: String, appName: String, library: URL,
                                    installedPath: (String) -> String? = { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0)?.path })
        -> (matches: [(candidate: CleanupCandidate, kind: LeftoverMatcher.MatchKind)], unreadable: [String]) {
        let matcher = LeftoverMatcher(bundleID: bundleID, appName: appName)
        var found: [(candidate: CleanupCandidate, kind: LeftoverMatcher.MatchKind)] = []
        var unreadable: [String] = []
        var seen = Set<String>()
        for location in LeftoverMatcher.locations {
            let folder = library.appendingPathComponent(location.path, isDirectory: true)
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else {
                var isDirectory: ObjCBool = false
                if FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue,
                   !unreadable.contains(location.label) { unreadable.append(location.label) }
                continue
            }
            for entry in names.sorted() {
                guard let kind = matcher.matchKind(entry, allowNameMatch: location.matchesName),
                      !belongsToAnotherApp(entry, than: bundleID, installedPath: installedPath) else { continue }
                let url = folder.appendingPathComponent(entry)
                guard seen.insert(url.standardizedFileURL.path).inserted else { continue }
                // An app group can still be in use by another app from the same team.
                // Keep it available for manual review without asserting ownership.
                let match = isSharedLocation(location.path, entry: entry) ? LeftoverMatcher.MatchKind.name : kind
                found.append((CleanupCandidate(url: url, size: allocatedSize(url), note: location.label), match))
            }
        }
        return (found, unreadable)
    }

    private static func isSharedLocation(_ folder: String, entry: String) -> Bool {
        if folder == "Group Containers" { return true }
        guard folder == "Application Scripts" else { return false }
        let prefix = entry.prefix { $0 != "." }
        return prefix.lowercased() == "group" || (prefix.count == 10 && prefix.allSatisfy { $0.isUppercase || $0.isNumber })
    }

    /// Whether an entry is another installed app's, whose ID only begins with
    /// this one's. 9.3.1: uninstalling Chrome (com.google.Chrome) had the
    /// settings of Chrome Canary (com.google.Chrome.canary) checked for the
    /// Trash, and IntelliJ those of its Community edition. A helper inside an
    /// app's bundle is no app of its own, and neither is one in the Trash.
    static func belongsToAnotherApp(_ entry: String, than bundleID: String, installedPath: (String) -> String?) -> Bool {
        // The orphan scanner's list of common domain roots does not limit
        // the identifiers of installed applications.
        let id = bundleIDCandidate(in: entry) ?? entry
        guard id.lowercased().hasPrefix(bundleID.lowercased() + ".") else { return false }
        let own = bundleID.split(separator: ".").count
        var parts = id.split(separator: ".")
        while parts.count > own {
            if let path = installedPath(parts.joined(separator: ".")), !path.contains(".app/"), !path.contains("/.Trash/") { return true }
            parts.removeLast()
        }
        return false
    }

    /// The uninstaller's review (design-3.4.0 b.16): the app first, then
    /// its leftovers by folder. The app and bundle-ID matches are checked;
    /// matches on the name alone are listed unchecked ("Notes" could be
    /// another app's folder).
    public struct UninstallReview: Equatable {
        public let bundleID: String
        public let items: [CleanupCandidate]
        public let preselected: Set<String>
        /// Leftovers that matched only by the app's name.
        public let nameOnly: Set<String>
        /// 6.8: folders that exist but could not be read (not checked).
        public var unreadable: [String] = []

        public init(bundleID: String, items: [CleanupCandidate], preselected: Set<String>, nameOnly: Set<String>,
                    unreadable: [String] = []) {
            self.bundleID = bundleID; self.items = items; self.preselected = preselected; self.nameOnly = nameOnly
            self.unreadable = unreadable
        }
    }

    public static func uninstallReview(for app: URL, library: URL,
                                isRunning: (String) -> Bool = { !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty }) throws -> UninstallReview {
        let identity = try checkUninstallTarget(app, isRunning: isRunning)
        let scan = leftoverScan(bundleID: identity.id, appName: identity.name, library: library)
        let matches = scan.matches
        let byName = Set(matches.filter { $0.kind == .name }.map(\.candidate.id))
        let items = [CleanupCandidate(url: app, size: allocatedSize(app), note: "App")] + matches.map(\.candidate)
        return UninstallReview(bundleID: identity.id, items: items,
                               preselected: Set(items.map(\.id)).subtracting(byName), nameOnly: byName,
                               unreadable: scan.unreadable)
    }

    // MARK: - Large files

    /// Files at least `minimumBytes` under `root`, largest first, at most
    /// `limit`. Hidden items and package contents are skipped (an .app or a
    /// Photos library is one item for Finder too), and so is ~/Library.
    public static func largeFiles(in root: URL, minimumBytes: Int64, limit: Int = 200,
                           isCancelled: () -> Bool = { false }) -> [CleanupCandidate] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey]
        let skipped = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library").standardizedFileURL.path
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys,
                                                              options: [.skipsHiddenFiles, .skipsPackageDescendants],
                                                              errorHandler: { _, _ in true }) else { return [] }
        var found: [CleanupCandidate] = []
        // 7.27: the key set once, and a pool per item, so a walk over a
        // whole disk frees its URLs and resource values as it goes.
        let keySet = Set(keys)
        var finished = false
        while !finished { autoreleasepool {
            guard let url = enumerator.nextObject() as? URL else { finished = true; return }
            if isCancelled() { finished = true; return }
            // 9.2 (re-review 12-24): its name first; a path was made for every item of the disk.
            if url.lastPathComponent == "Library", url.standardizedFileURL.path == skipped { enumerator.skipDescendants(); return }
            guard let values = try? url.resourceValues(forKeys: keySet), values.isRegularFile == true else { return }
            let size = Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
            if size >= minimumBytes {
                found.append(CleanupCandidate(url: url, size: size, note: url.deletingLastPathComponent().path
                    .replacingOccurrences(of: FileManager.default.homeDirectoryForCurrentUser.path, with: "~")))
                // 7.3 (Codex 7.2.3 report): only the largest `limit` are kept
                // while scanning, not every big file of the disk.
                if found.count >= limit * 2 { found = Array(found.sorted(by: largestFirst).prefix(limit)) }
            }
        } }
        return Array(found.sorted(by: largestFirst).prefix(limit))
    }

    /// Largest first; equal sizes by path, so the list is the same every time.
    public static func largestFirst(_ a: CleanupCandidate, _ b: CleanupCandidate) -> Bool {
        a.size != b.size ? a.size > b.size : a.url.path < b.url.path
    }

    // MARK: - Old downloads

    /// An item is old when neither added, modified nor opened within `days`.
    public static func isOld(added: Date?, modified: Date?, opened: Date?, now: Date, days: Int) -> Bool {
        let newest = [added, modified, opened].compactMap { $0 }.max()
        guard let newest else { return false }
        return now.timeIntervalSince(newest) >= TimeInterval(days) * 86_400
    }

    public static func oldDownloads(in folder: URL, days: Int, now: Date = Date()) -> [CleanupCandidate] {
        let keys: Set<URLResourceKey> = [.addedToDirectoryDateKey, .contentModificationDateKey, .contentAccessDateKey]
        guard let items = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys),
                                                                        options: [.skipsHiddenFiles]) else { return [] }
        return items.compactMap { url -> CleanupCandidate? in
            guard let values = try? url.resourceValues(forKeys: keys),
                  isOld(added: values.addedToDirectoryDate, modified: values.contentModificationDate,
                        opened: values.contentAccessDate, now: now, days: days) else { return nil }
            let newest = [values.addedToDirectoryDate, values.contentModificationDate, values.contentAccessDate].compactMap { $0 }.max() ?? now
            let age = Int(now.timeIntervalSince(newest) / 86_400)
            return CleanupCandidate(url: url, size: allocatedSize(url), note: "Untouched for \(age) days")
        }.sorted { $0.size > $1.size }
    }

    // MARK: - Developer junk

    /// Rebuildable Xcode data: build products, simulator caches and device
    /// support files Xcode downloads again when a device is connected.
    /// Archives (signed builds) are never listed.
    public static let developerJunkFolders: [(path: String, note: String)] = [
        ("Developer/Xcode/DerivedData", "Xcode build data"),
        ("Developer/CoreSimulator/Caches", "Simulator caches"),
        ("Developer/Xcode/iOS DeviceSupport", "iOS device support"),
        ("Developer/Xcode/watchOS DeviceSupport", "watchOS device support"),
        ("Caches/com.apple.dt.Xcode", "Xcode caches")
    ]

    public static func developerJunk(library: URL) -> [CleanupCandidate] {
        developerJunkFolders.flatMap { folder -> [CleanupCandidate] in
            let url = library.appendingPathComponent(folder.path, isDirectory: true)
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: url.path) else { return [] }
            return names.filter { !$0.hasPrefix(".") }.sorted().map { name in
                let item = url.appendingPathComponent(name)
                return CleanupCandidate(url: item, size: allocatedSize(item), note: folder.note)
            }
        }.filter { $0.size > 0 }.sorted { $0.size > $1.size }
    }
}

// MARK: - Leftovers of removed apps (Pearcleaner's orphaned files)

extension CleanupTools {
    /// Top-level domains a reverse-DNS bundle ID starts with. A folder named
    /// "Notes" or "Google" is never read as an ID.
    public static let bundleIDRoots: Set<String> = ["com", "org", "net", "io", "app", "co", "me", "de", "jp", "kr", "ru",
                                             "dev", "us", "uk", "ai", "tv", "eu", "fr", "cc", "pl", "info", "ch", "nl", "se"]

    /// Never listed: macOS's own data and AOM's.
    public static let orphanIgnoredPrefixes = ["com.apple.", AOMApp.bundleID]

    /// The bundle ID an entry in ~/Library is named after, without a file
    /// extension, a "group." prefix or a ten-character team prefix; nil when
    /// the name is not a reverse-DNS ID of at least three parts.
    public static func bundleIDCandidate(in entry: String) -> String? {
        var name = entry
        for suffix in [".plist", ".savedstate", ".binarycookies"] where name.lowercased().hasSuffix(suffix) {
            name = String(name.dropLast(suffix.count))
        }
        var parts = name.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        if parts.first?.lowercased() == "group" { parts.removeFirst() }
        if let first = parts.first, first.count == 10, first.allSatisfy({ $0.isUppercase || $0.isNumber }),
           first.contains(where: \.isNumber) { parts.removeFirst() }
        guard parts.count >= 3, bundleIDRoots.contains(parts[0].lowercased()),
              parts.allSatisfy({ part in !part.isEmpty && part.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" } })
        else { return nil }
        return parts.joined(separator: ".")
    }

    /// True when the ID, or an ID it extends ("com.foo.app.helper" →
    /// "com.foo.app"), names something installed or running.
    public static func isKnownBundleID(_ id: String, installed: (String) -> Bool) -> Bool {
        var parts = id.split(separator: ".")
        while parts.count >= 3 {
            if installed(parts.joined(separator: ".")) { return true }
            parts.removeLast()
        }
        return false
    }

    /// Entries in the uninstaller's ~/Library folders named after a bundle
    /// ID that no installed or running app has: what a removed app left.
    /// Entries changed in the last `minimumAgeDays` are skipped (something
    /// still writes there).
    public static func orphanedFiles(library: URL, now: Date = Date(), minimumAgeDays: Int = 7,
                              installed: (String) -> Bool) -> [CleanupCandidate] {
        var found: [CleanupCandidate] = []
        var seen = Set<String>()
        var verdicts: [String: Bool] = [:]
        // A group identifier need not be the bundle ID of any of its members.
        for location in LeftoverMatcher.locations where location.path != "Group Containers" {
            let folder = library.appendingPathComponent(location.path, isDirectory: true)
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { continue }
            for entry in names.sorted() where !entry.hasPrefix(".") {
                guard !isSharedLocation(location.path, entry: entry), let id = bundleIDCandidate(in: entry),
                      !orphanIgnoredPrefixes.contains(where: { id.lowercased().hasPrefix($0) }) else { continue }
                let url = folder.appendingPathComponent(entry)
                // A launch agent is a script or tool as often as an app's
                // helper (a tunnel, a sync job): it is orphaned only when
                // the program it starts is gone, whatever its label says.
                if location.path == "LaunchAgents" {
                    guard launchAgentProgramIsMissing(url) else { continue }
                } else {
                    let known = verdicts[id] ?? isKnownBundleID(id, installed: installed)
                    verdicts[id] = known
                    guard !known else { continue }
                }
                guard seen.insert(url.standardizedFileURL.path).inserted else { continue }
                let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
                let days = modified.map { Int(now.timeIntervalSince($0) / 86_400) }
                if let days, days < minimumAgeDays { continue }
                found.append(CleanupCandidate(url: url, size: allocatedSize(url), note: id))
            }
        }
        // Pearcleaner lists by app: the heaviest app first, its files by size.
        let totals = Dictionary(grouping: found, by: \.note).mapValues { $0.reduce(0) { $0 + $1.size } }
        return found.sorted { (totals[$0.note] ?? 0, $0.size) > (totals[$1.note] ?? 0, $1.size) }
    }

    /// True when a launch agent's plist names a program that no longer
    /// exists. An unreadable plist, or one without a program path, counts as
    /// present: never offer to remove what cannot be checked.
    public static func launchAgentProgramIsMissing(_ plist: URL) -> Bool {
        guard let data = try? Data(contentsOf: plist),
              let object = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            return false
        }
        let program = (object["Program"] as? String) ?? (object["ProgramArguments"] as? [String])?.first
        guard let program, program.hasPrefix("/") || program.hasPrefix("~") else { return false }
        let path = (program as NSString).expandingTildeInPath
        // 9.3.1: on a disk that isn't connected now, nobody can tell.
        let parts = path.split(separator: "/")
        if parts.first == "Volumes", parts.count > 1, !FileManager.default.fileExists(atPath: "/Volumes/" + parts[1]) { return false }
        return !FileManager.default.fileExists(atPath: path)
    }

    /// A removed app's file's second line: where it is and how long it has
    /// been untouched.
    public static func orphanHint(for url: URL, now: Date = Date()) -> String {
        let place = url.deletingLastPathComponent().path
            .replacingOccurrences(of: FileManager.default.homeDirectoryForCurrentUser.path, with: "~")
        guard let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate else {
            return place
        }
        let days = Int(now.timeIntervalSince(modified) / 86_400)
        return place + " · unchanged for " + (days >= 365 ? "\(days / 365) yr" : "\(days) days")
    }

    /// LaunchServices plus running processes: what "installed" means for
    /// the orphan scan. Called once per distinct ID.
    public static func isInstalledOrRunning(_ id: String) -> Bool {
        if NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) != nil { return true }
        return !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty
    }
}

// MARK: - Caches (7.36, Codex System Tools P2)

extension CleanupTools {
    /// What a scan of ~/Library/Caches found: the entries it measured and the
    /// ones macOS kept it out of, so "nothing to clear" and "not allowed to
    /// look" never read the same.
    public struct CacheScan: Equatable {
        public var candidates: [CleanupCandidate] = []
        /// Entries AOM could not open (macOS keeps them private).
        public var unreadable: [String] = []
        /// The Caches folder itself could not be listed.
        public var rootUnreadable = false

        /// "3 folders macOS keeps private weren't read", shown with the list.
        public var skippedNote: String? {
            guard !unreadable.isEmpty else { return nil }
            let one = unreadable.count == 1
            return "\(unreadable.count) \(one ? "folder" : "folders") macOS keeps private \(one ? "wasn't" : "weren't") read"
        }

        /// The result beside Start Scan when there is nothing to review.
        public var emptyResult: String {
            if rootUnreadable { return "Couldn't read ~/Library/Caches" }
            guard let skippedNote else { return "No caches to clear" }
            return "Nothing to clear; \(skippedNote)"
        }
    }

    /// AOM's own live cache is never listed.
    public static func isOwnCache(_ name: String) -> Bool { name.lowercased().contains("allofmacos") }

    /// The top level of a Caches folder with sizes, largest first. Nothing is
    /// changed here: the list goes to the review, and only what the user
    /// leaves checked moves to the Trash.
    public static func caches(in root: URL, fileManager: FileManager = .default,
                       appName: (String) -> String? = { CleanupTools.cacheAppName($0) }) -> CacheScan {
        var scan = CacheScan()
        guard let names = try? fileManager.contentsOfDirectory(atPath: root.path) else {
            scan.rootUnreadable = true
            return scan
        }
        for name in names.sorted() where !name.hasPrefix(".") && !isOwnCache(name) {
            let item = root.appendingPathComponent(name)
            var isDirectory: ObjCBool = false
            guard fileManager.fileExists(atPath: item.path, isDirectory: &isDirectory) else { continue }
            if isDirectory.boolValue, (try? fileManager.contentsOfDirectory(atPath: item.path)) == nil {
                scan.unreadable.append(name)
                continue
            }
            let size = allocatedSize(item)
            guard size > 0 else { continue }
            scan.candidates.append(CleanupCandidate(url: item, size: size, note: appName(name) ?? "Cache"))
        }
        scan.candidates.sort { $0.size == $1.size ? $0.url.lastPathComponent < $1.url.lastPathComponent : $0.size > $1.size }
        return scan
    }

    /// The app a cache is named after ("com.google.Chrome" → "Google Chrome"),
    /// when LaunchServices knows it.
    public static func cacheAppName(_ entry: String) -> String? {
        guard let id = bundleIDCandidate(in: entry),
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
        let name = FileManager.default.displayName(atPath: url.path)
        return name.hasSuffix(".app") ? String(name.dropLast(4)) : name
    }
}
