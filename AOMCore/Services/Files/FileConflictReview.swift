import Darwin
import Foundation

/// A snapshot of the exact items in an actual local transfer question. The
/// inspection is read-only and cannot grant permission to replace anything.
public struct FileConflictReview: Equatable, Sendable {
    /// A U2-local observation, not a change to the shared file-slot policy.
    /// Restoring a file's old mtime after rewriting it does not restore the
    /// version that the user compared and approved.
    struct Version: Equatable, Sendable {
        let stamp: AOMFileSlot.Stamp
        let changedSeconds: Int
        let changedNanos: Int

        init(_ info: stat) {
            stamp = AOMFileSlot.Stamp(info)
            changedSeconds = info.st_ctimespec.tv_sec
            changedNanos = info.st_ctimespec.tv_nsec
        }

        static func read(_ url: URL) -> Version? {
            var info = stat()
            guard lstat(url.path, &info) == 0 else { return nil }
            return Version(info)
        }

        var legacyIdentity: String {
            "\(stamp.device):\(stamp.file):\(stamp.kind):\(stamp.seconds).\(stamp.nanoseconds)"
        }
    }

    public struct Side: Equatable, Sendable {
        public let url: URL
        let version: Version?
        var stamp: AOMFileSlot.Stamp? { version?.stamp }
        public var bytes: Int64? { stamp?.size }
        public var date: Date? { stamp.map { Date(timeIntervalSince1970: Double($0.seconds) + Double($0.nanoseconds) / 1e9) } }
        public var kind: String {
            guard let kind = stamp?.kind else { return "Unknown" }
            switch kind {
            case S_IFREG: return "File"
            case S_IFDIR: return "Folder"
            case S_IFLNK: return "Link"
            default: return "Other"
            }
        }
    }

    public struct Item: Identifiable, Equatable, Sendable {
        public let id: Int
        public let source: Side
        public let destination: Side
    }
    public enum Status: Equatable, Sendable {
        case sameBytes, different, unknown(String)
        public var label: String {
            switch self {
            case .sameBytes: "Same file bytes"
            case .different: "Different file bytes"
            case .unknown(let why): "Not checked: " + why
            }
        }
    }
    public struct Inspection: Equatable, Sendable {
        public let status: Status
        public let sourcePreview: Data?
        public let destinationPreview: Data?
    }

    public let items: [Item]
    let folder: URL
    let folderIdentity: String?

    init(sources: [URL], folder: URL, review: FilesDualPanePlan.Review) {
        let taken = Set(review.taken)
        self.folder = folder; self.folderIdentity = review.folderIdentity
        items = sources.filter { taken.contains($0.lastPathComponent) }.enumerated().map { index, source in
            Item(id: index, source: Side(url: source, version: review.sources[Data(source.path.utf8)]),
                 destination: Side(url: folder.appendingPathComponent(source.lastPathComponent),
                                   version: review.destinations[source.lastPathComponent]))
        }
    }

    /// Only finite local resident regular files may be opened. A provider
    /// with unknown residence is not read in order to answer the question.
    private func resident(_ side: Side) -> Bool {
        var found = stat()
        guard let expected = side.version, expected.stamp.kind == S_IFREG,
              lstat(side.url.path, &found) == 0, Version(found) == expected,
              found.st_flags & FolderRuleFileReader.datalessFlag == 0,
              let values = try? URL(fileURLWithPath: side.url.path).resourceValues(forKeys: [.volumeIsLocalKey, .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey, .isAliasFileKey]),
              values.volumeIsLocal == true, values.isAliasFile != true,
              values.isUbiquitousItem != true || values.ubiquitousItemDownloadingStatus == .current
        else { return false }
        return true
    }

    public func stillMatches(_ item: Item) -> Bool {
        guard let folderIdentity, let av = item.source.version, let bv = item.destination.version else { return false }
        return folderIdentity == FilesDualPanePlan.directoryIdentity(folder)
            && Version.read(item.source.url) == av && Version.read(item.destination.url) == bv
    }

    /// One explicit inspection, bounded in bytes and time. Owns only the
    /// previews for this item; these are taken from the streams compared,
    /// never fetched later through names that may have changed meanwhile.
    public func inspect(_ item: Item, byteLimit: Int64 = 128 << 20, previewLimit: Int64 = 4 << 20,
                        seconds: TimeInterval = 5, isCancelled: () -> Bool = { false }) -> Inspection {
        func unknown(_ why: String) -> Inspection { .init(status: .unknown(why), sourcePreview: nil, destinationPreview: nil) }
        // Thread-scoped policy is restored before return. Unlike a prior
        // metadata check, it also protects the open/read if a provider strips
        // the resident bytes between those steps.
        let prior = getiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD)
        guard prior >= 0, setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD,
                                       IOPOL_MATERIALIZE_DATALESS_FILES_OFF) == 0 else {
            return unknown("could not disable cloud materialization")
        }
        defer { _ = setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD, prior) }
        let deadline = ProcessInfo.processInfo.systemUptime + max(0, seconds)
        func stopped() -> Bool { isCancelled() || ProcessInfo.processInfo.systemUptime >= deadline }
        guard items.contains(item), !stopped(), stillMatches(item), let av = item.source.stamp, let bv = item.destination.stamp else {
            return unknown("selection changed or cancelled")
        }
        guard resident(item.source), resident(item.destination) else { return unknown("not two available local regular files") }
        guard av.size >= 0, bv.size >= 0 else { return unknown("size unavailable") }
        guard av.size <= byteLimit, bv.size <= byteLimit else { return unknown("over the comparison size limit") }
        let preview = max(av.size, bv.size) <= previewLimit
        do {
            let a = try AOMFileCopy.openedRegular(item.source.url, av)
            defer { try? a.close() }
            let b = try AOMFileCopy.openedRegular(item.destination.url, bv)
            defer { try? b.close() }
            var left = Data(), right = Data(), remainA = av.size, remainB = bv.size
            var same = av.size == bv.size
            // A regular file may return a short read; fill each requested
            // block rather than mistaking partial availability for a change.
            func block(_ file: FileHandle, _ remaining: Int64) throws -> Data {
                let wanted = Int(min(remaining, 1 << 20))
                var result = Data()
                while result.count < wanted {
                    if stopped() { throw CancellationError() }
                    guard let next = try file.read(upToCount: wanted - result.count), !next.isEmpty else {
                        throw CocoaError(.fileReadUnknown)
                    }
                    result.append(next)
                }
                return result
            }
            while remainA > 0 || remainB > 0 {
                if stopped() { return unknown("comparison timed out or was cancelled") }
                let one = try block(a, remainA), two = try block(b, remainB)
                remainA -= Int64(one.count); remainB -= Int64(two.count)
                same = same && one == two
                if preview { left.append(one); right.append(two) }
                if !same && !preview { break }
            }
            var afterA = stat(), afterB = stat()
            guard !stopped(), fstat(a.fileDescriptor, &afterA) == 0, fstat(b.fileDescriptor, &afterB) == 0,
                  Version(afterA) == item.source.version, Version(afterB) == item.destination.version, stillMatches(item)
            else { return unknown("file changed or the comparison ended") }
            return .init(status: same ? .sameBytes : .different, sourcePreview: preview ? left : nil, destinationPreview: preview ? right : nil)
        } catch { return unknown("read failed, timed out or was cancelled") }
    }
}
