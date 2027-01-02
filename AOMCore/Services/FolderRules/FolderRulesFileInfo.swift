import Darwin
import Foundation
import UniformTypeIdentifiers

/// What a rule can see about one item: a plain value, so matching and
/// planning are pure and unit tested with fixtures.
public struct FolderRuleFileInfo: Equatable, Sendable {
    public var url: URL
    /// The full name on disk ("Report.pdf").
    public var name: String
    public var isDirectory = false
    public var isPackage = false
    /// The UTType identifier ("com.adobe.pdf"), nil when macOS doesn't know it.
    public var contentType: String?
    /// macOS marks screenshots with `kMDItemIsScreenCapture`.
    public var isScreenCapture = false
    /// Bytes; for folders and packages the total of their contents.
    public var size: Int64 = 0
    /// 9.6.2: false for a folder that wasn't counted to its end: `size` is the
    /// least it holds then, and nothing says that it is small.
    public var sizeIsWhole = true
    public var dateAdded: Date?
    public var dateCreated: Date?
    public var dateModified: Date?
    public var dateLastOpened: Date?
    /// `kMDItemWhereFroms`: the download URL and the page it came from.
    public var whereFroms: [String] = []
    public var tags: [String] = []
    public var device: UInt64 = 0
    public var inode: UInt64 = 0
    /// 0 for items at the top level of the watched folder.
    public var depth = 0
    /// 7.12 (NEW-2): the first page's text, read only for a rule that needs it.
    public var pdf: FolderRulePDFContent?
    /// 7.23 (DeepSeek design reference §2.3, Hazel): only a placeholder is
    /// on this Mac (iCloud Optimise Storage, a file provider's online-only
    /// file). Its content can't be read until it is downloaded.
    public var isCloudOnly = false
    /// The exact leaf that was reviewed, including change time. Reading a URL
    /// can cache resource values, so use this independently of its cached date.
    var reviewedVersion: AOMFileSlot.Stamp?

    public init(url: URL, name: String? = nil, isDirectory: Bool = false, isPackage: Bool = false,
         contentType: String? = nil, isScreenCapture: Bool = false, size: Int64 = 0,
         dateAdded: Date? = nil, dateCreated: Date? = nil, dateModified: Date? = nil, dateLastOpened: Date? = nil,
         whereFroms: [String] = [], tags: [String] = [], device: UInt64 = 0, inode: UInt64 = 0, depth: Int = 0) {
        self.url = url
        self.name = name ?? url.lastPathComponent
        self.isDirectory = isDirectory
        self.isPackage = isPackage
        self.contentType = contentType
            ?? (isDirectory && !isPackage ? Optional(UTType.folder.identifier) : UTType(filenameExtension: url.pathExtension)?.identifier)
        self.isScreenCapture = isScreenCapture
        self.size = size
        self.dateAdded = dateAdded
        self.dateCreated = dateCreated
        self.dateModified = dateModified
        self.dateLastOpened = dateLastOpened
        self.whereFroms = whereFroms
        self.tags = tags
        self.device = device
        self.inode = inode
        self.depth = depth
    }

    /// The name without its extension ("Report"). Folders keep their whole
    /// name; packages (apps, bundles) drop the extension like files.
    public var baseName: String {
        guard !(isDirectory && !isPackage) else { return name }
        let ext = (name as NSString).pathExtension
        return ext.isEmpty ? name : String((name as NSString).deletingPathExtension)
    }

    /// The extension as written on disk, without the dot ("PDF" stays "PDF").
    public var fileExtension: String {
        guard !(isDirectory && !isPackage) else { return "" }
        return (name as NSString).pathExtension
    }

    /// The date `{year}`, `{month}`, `{day}` and `{date:…}` use: when the item
    /// arrived in its folder, else when it was created, else when modified.
    public var referenceDate: Date? { dateAdded ?? dateCreated ?? dateModified }

    /// Hosts of the download (`kMDItemWhereFroms`), lower-cased.
    public var downloadHosts: [String] { FolderRuleMetadata.hosts(from: whereFroms) }

    /// Every kind the item belongs to (a screenshot is also an image, a PDF
    /// is also a document).
    public var kinds: Set<FolderRuleKind> { FolderRuleKinds.kinds(contentType: contentType, fileExtension: fileExtension,
                                                           isDirectory: isDirectory, isPackage: isPackage,
                                                           isScreenCapture: isScreenCapture) }

    /// The one kind `{kind}` names, most specific first.
    public var primaryKind: FolderRuleKind? {
        let kinds = self.kinds
        return FolderRuleKinds.precedence.first { kinds.contains($0) }
    }
}

public enum FolderRuleKinds {
    /// Most specific first: an app is never sorted as a folder, a disk image
    /// never as an archive, a screenshot before an image, a PDF before a document.
    public static let precedence: [FolderRuleKind] = [.application, .folder, .diskImage, .installerPackage, .archive, .pdf,
                                                .screenshot, .image, .movie, .audio, .document]

    private static let installerPackage = UTType("com.apple.installer-package-archive")
    private static let sourceCode = UTType("public.source-code")
    // Formats macOS has no type for out of the box.
    private static let archiveExtensions: Set<String> = ["rar", "xz", "zst", "lz4", "lzma", "cab", "tgz", "tbz2"]
    private static let movieExtensions: Set<String> = ["mkv", "webm", "avi", "wmv", "flv", "m2ts"]
    private static let audioExtensions: Set<String> = ["flac", "ogg", "opus", "wma", "ape"]
    private static let documentExtensions: Set<String> = ["hwp", "hwpx", "doc", "docx", "odt", "ods", "odp", "rtfd", "epub"]

    /// What the kinds of an item follow from.
    private struct Key: Hashable {
        let contentType: String?
        let fileExtension: String
        let isDirectory: Bool, isPackage: Bool, isScreenCapture: Bool
    }

    /// The answers so far: a folder holds a handful of file types.
    private static let known = AOMLocked<[Key: Set<FolderRuleKind>]>([:])

    /// 9.2 (re-review 10-24): asked of macOS once for each type of file. Each
    /// Kind condition of each rule had the type looked up and compared with a
    /// dozen others again, for every file.
    public static func kinds(contentType: String?, fileExtension: String, isDirectory: Bool, isPackage: Bool,
                      isScreenCapture: Bool) -> Set<FolderRuleKind> {
        let key = Key(contentType: contentType, fileExtension: fileExtension.lowercased(), isDirectory: isDirectory,
                      isPackage: isPackage, isScreenCapture: isScreenCapture)
        if let kinds = known.withValue({ $0[key] }) { return kinds }
        let kinds = look(up: key)
        known.withValue {
            if $0.count >= 512 { $0.removeAll() }
            $0[key] = kinds
        }
        return kinds
    }

    private static func look(up key: Key) -> Set<FolderRuleKind> {
        let ext = key.fileExtension, contentType = key.contentType
        let isDirectory = key.isDirectory, isPackage = key.isPackage, isScreenCapture = key.isScreenCapture
        let type = contentType.flatMap(UTType.init) ?? (ext.isEmpty ? nil : UTType(filenameExtension: ext))
        func conforms(_ other: UTType?) -> Bool {
            guard let type, let other else { return false }
            return type.conforms(to: other)
        }
        var kinds: Set<FolderRuleKind> = []
        if conforms(.application) || (isPackage && ext == "app") { kinds.insert(.application) }
        if isDirectory && !isPackage && !kinds.contains(.application) { kinds.insert(.folder) }
        if conforms(.diskImage) { kinds.insert(.diskImage) }
        if conforms(installerPackage) || ext == "pkg" || ext == "mpkg" { kinds.insert(.installerPackage) }
        if (conforms(.archive) || archiveExtensions.contains(ext)),
           !kinds.contains(.diskImage), !kinds.contains(.installerPackage) { kinds.insert(.archive) }
        if conforms(.pdf) { kinds.insert(.pdf) }
        if conforms(.image) {
            kinds.insert(.image)
            if isScreenCapture { kinds.insert(.screenshot) }
        }
        if conforms(.movie) || movieExtensions.contains(ext) { kinds.insert(.movie) }
        if (conforms(.audio) || audioExtensions.contains(ext)) && !kinds.contains(.movie) { kinds.insert(.audio) }
        let documentLike = conforms(.compositeContent) || conforms(.text) || conforms(.spreadsheet)
            || conforms(.presentation) || documentExtensions.contains(ext)
        if documentLike && !conforms(sourceCode) && !kinds.contains(.folder) { kinds.insert(.document) }
        return kinds
    }
}

/// Decoders for the metadata macOS keeps in extended attributes. Pure, so
/// the tests feed them fixture bytes.
public enum FolderRuleMetadata {
    public static let whereFromsAttribute = "com.apple.metadata:kMDItemWhereFroms"
    public static let screenCaptureAttribute = "com.apple.metadata:kMDItemIsScreenCapture"
    public static let lastUsedDateAttribute = "com.apple.lastuseddate#PS"
    public static let finderInfoAttribute = "com.apple.FinderInfo"
    /// AOM's marker on images it already optimized, so no rule optimizes
    /// them twice (Clop keeps a similar mark).
    public static let optimizedAttribute = "com.kyw.allofmacos.optimized"

    /// The binary property list Safari, Chrome and Firefox write: an array
    /// of strings (download URL first, then the referring page).
    public static func decodeWhereFroms(_ data: Data) -> [String] {
        guard let object = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) else { return [] }
        if let strings = object as? [String] { return strings.filter { !$0.isEmpty } }
        if let array = object as? [Any] { return array.compactMap { $0 as? String }.filter { !$0.isEmpty } }
        if let string = object as? String, !string.isEmpty { return [string] }
        return []
    }

    /// A property-list Boolean (or number) such as `kMDItemIsScreenCapture`.
    public static func decodeBool(_ data: Data) -> Bool? {
        guard let object = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) else { return nil }
        if let flag = object as? Bool { return flag }
        if let number = object as? NSNumber { return number.boolValue }
        return nil
    }

    /// `com.apple.lastuseddate#PS`: a `struct timespec` (seconds, nanoseconds).
    public static func decodeLastUsedDate(_ data: Data) -> Date? {
        guard data.count >= 16 else { return nil }
        let seconds = data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 0, as: Int64.self) }
        let nanoseconds = data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 8, as: Int64.self) }
        let littleSeconds = Int64(littleEndian: seconds)
        let littleNanos = Int64(littleEndian: nanoseconds)
        guard littleSeconds > 0, littleNanos >= 0, littleNanos < 1_000_000_000 else { return nil }
        return Date(timeIntervalSince1970: Double(littleSeconds) + Double(littleNanos) / 1_000_000_000)
    }

    /// Finder marks a file it is still copying with type 'brok' and creator 'MACS'.
    public static func isFinderCopyInProgress(_ finderInfo: Data) -> Bool {
        guard finderInfo.count >= 8 else { return false }
        let bytes = [UInt8](finderInfo.prefix(8))
        let brok: [UInt8] = [0x62, 0x72, 0x6F, 0x6B]
        let macs: [UInt8] = [0x4D, 0x41, 0x43, 0x53]
        return Array(bytes[0..<4]) == brok && Array(bytes[4..<8]) == macs
    }

    /// Lower-cased hosts of http(s) and ftp URLs, without duplicates.
    public static func hosts(from whereFroms: [String]) -> [String] {
        var seen: [String] = []
        for string in whereFroms {
            guard let host = URLComponents(string: string.trimmingCharacters(in: .whitespacesAndNewlines))?.host?.lowercased(),
                  !host.isEmpty, !seen.contains(host) else { continue }
            seen.append(host)
        }
        return seen
    }

    /// Reads an extended attribute without following a symbolic link.
    public static func attribute(_ name: String, at path: String, limit: Int = 64 * 1024) -> Data? {
        AOMFileAttribute.read(name, at: path, limit: limit)
    }

    @discardableResult
    public static func setAttribute(_ name: String, _ data: Data, at path: String) -> Bool {
        AOMFileAttribute.write(name, data, at: path)
    }
}

/// Reads `FolderRuleFileInfo` from disk. Runs off the main thread.
public enum FolderRuleFileReader {
    /// The suffixes browsers and download tools give unfinished files.
    public static let inProgressExtensions = AOMPathPolicy.inProgressDownloadExtensions

    public static func isInProgressName(_ name: String) -> Bool {
        inProgressExtensions.contains((name as NSString).pathExtension.lowercased())
    }

    private static let keys: Set<URLResourceKey> = [
        .nameKey, .isDirectoryKey, .isPackageKey, .isSymbolicLinkKey, .isHiddenKey, .contentTypeKey, .fileSizeKey,
        .addedToDirectoryDateKey, .creationDateKey, .contentModificationDateKey, .tagNamesKey,
        .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey
    ]

    /// `SF_DATALESS`: the file's data lives with its file provider.
    public static let datalessFlag: UInt32 = 0x4000_0000

    /// Pure: a placeholder whose content isn't on this Mac.
    public static func isCloudOnly(ubiquitous: Bool, status: URLUbiquitousItemDownloadingStatus?, flags: UInt32) -> Bool {
        if flags & datalessFlag != 0 { return true }
        return ubiquitous && status == .notDownloaded
    }

    /// Nil for items rules never touch: symbolic links, hidden items and
    /// unfinished downloads. `directorySizes` adds up folder contents (only
    /// when a rule tests Size, since it walks the folder).
    public static func read(_ url: URL, depth: Int = 0, directorySizes: Bool = false) -> FolderRuleFileInfo? {
        let path = url.path
        var status = stat()
        guard lstat(path, &status) == 0 else { return nil }
        let kind = status.st_mode & S_IFMT
        guard kind == S_IFREG || kind == S_IFDIR else { return nil }
        let version = AOMFileSlot.Stamp(status)
        let isDirectory = kind == S_IFDIR
        let fresh = URL(fileURLWithPath: path, isDirectory: isDirectory)
        guard let values = try? fresh.resourceValues(forKeys: keys) else { return nil }
        let name = values.name ?? fresh.lastPathComponent
        if values.isSymbolicLink == true || values.isHidden == true || name.hasPrefix(".") || isInProgressName(name) {
            return nil
        }
        let isPackage = values.isPackage ?? false
        if !isDirectory, let finder = FolderRuleMetadata.attribute(FolderRuleMetadata.finderInfoAttribute, at: path),
           FolderRuleMetadata.isFinderCopyInProgress(finder) {
            return nil
        }
        var size = Int64(values.fileSize ?? 0)
        let counted = isDirectory && directorySizes ? directorySize(url) : nil
        if isDirectory { size = counted?.bytes ?? 0 }
        let whereFroms = FolderRuleMetadata.attribute(FolderRuleMetadata.whereFromsAttribute, at: path)
            .map(FolderRuleMetadata.decodeWhereFroms) ?? []
        let screenCapture = FolderRuleMetadata.attribute(FolderRuleMetadata.screenCaptureAttribute, at: path)
            .flatMap(FolderRuleMetadata.decodeBool) ?? false
        let lastUsed = FolderRuleMetadata.attribute(FolderRuleMetadata.lastUsedDateAttribute, at: path)
            .flatMap(FolderRuleMetadata.decodeLastUsedDate)
        var info = FolderRuleFileInfo(url: fresh, name: name, isDirectory: isDirectory, isPackage: isPackage,
                                      contentType: values.contentType?.identifier, isScreenCapture: screenCapture, size: size,
                                      dateAdded: values.addedToDirectoryDate, dateCreated: values.creationDate,
                                      dateModified: values.contentModificationDate, dateLastOpened: lastUsed,
                                      whereFroms: whereFroms, tags: values.tagNames ?? [],
                                      device: UInt64(UInt32(bitPattern: status.st_dev)), inode: UInt64(status.st_ino), depth: depth)
        info.sizeIsWhole = counted?.isWhole ?? true
        info.isCloudOnly = !isDirectory && isCloudOnly(ubiquitous: values.isUbiquitousItem ?? false,
                                                       status: values.ubiquitousItemDownloadingStatus, flags: UInt32(status.st_flags))
        // A changed leaf or metadata cannot be treated as one coherent observation.
        guard AOMFileSlot.stamp(path) == version else { return nil }
        info.reviewedVersion = version
        return info
    }

    enum FillState { case quiet, writing, downloading }
    static let pausedDownload: TimeInterval = 86_400

    static func isFilling(_ folder: URL, now: Date) -> Bool {
        fillState(folder, now: now) != .quiet
    }

    /// Whether a file in a folder was written just now, so that something is
    /// still being copied or unpacked into it. Looks at 5,000 items at most.
    static func fillState(_ folder: URL, now: Date) -> FillState {
        let keys: [URLResourceKey] = [.contentModificationDateKey]
        guard let items = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys, options: [],
                                                         errorHandler: { _, _ in true }) else { return .quiet }
        var count = 0
        for case let item as URL in items {
            count += 1
            if count > 5_000 { break }
            // A date ahead of the clock (a server's, a camera's) says nothing.
            guard let written = (try? item.resourceValues(forKeys: Set(keys)))?.contentModificationDate else { continue }
            let age = abs(now.timeIntervalSince(written))
            // Even a paused download can resume at this path. One left for a
            // day, or an old .tmp, doesn't hold its folder for good.
            if age < pausedDownload, isInProgressName(item.lastPathComponent) { return .downloading }
            if age < FolderRuleStability.quietPeriod { return .writing }
        }
        return .quiet
    }

    public struct FolderSize: Equatable, Sendable {
        public var bytes: Int64 = 0
        /// Everything in it was counted.
        public var isWhole = true
    }

    /// The total size of a folder's contents, stopping after 20,000 items.
    public static func directorySize(_ url: URL, limit: Int = 20_000) -> FolderSize {
        final class Problems { var any = false }
        let problems = Problems()
        guard let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey],
                                                              options: [], errorHandler: { _, _ in problems.any = true; return true }) else {
            return FolderSize(isWhole: false)
        }
        var total: Int64 = 0
        var count = 0
        for case let item as URL in enumerator {
            count += 1
            if count > limit { problems.any = true; break }
            guard let values = try? item.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]) else { problems.any = true; continue }
            if values.isRegularFile == true { total += Int64(values.fileSize ?? 0) }
        }
        return FolderSize(bytes: total, isWhole: !problems.any)
    }

    public enum ListingError: Error, Equatable {
        /// macOS refused (Files and Folders, Full Disk Access).
        case denied
        case missing
        case unreadable(String)
    }

    struct Entry {
        var url: URL
        /// Rules may look into it: a folder, not a package or a link to one.
        var opens: Bool
    }

    /// One folder's items, in Finder's order.
    static func contents(of directory: URL) throws -> [Entry] {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey]
        return try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles])
            .map { (url: $0, name: $0.lastPathComponent) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            .map { item in
                let values = try? item.url.resourceValues(forKeys: keys)
                return Entry(url: item.url, opens: values?.isDirectory == true && values?.isPackage != true && values?.isSymbolicLink != true)
            }
    }

    /// The items a rule may look at: the top level, plus subfolders (never
    /// inside packages) when `includeSubfolders`. Unfinished downloads,
    /// hidden items and links are left out by `read`.
    static func list(_ folder: URL, includeSubfolders: Bool, maxItems: Int = 5_000, maxDepth: Int = 8,
                     contents: (URL) throws -> [Entry] = FolderRuleFileReader.contents(of:)) -> Result<[(url: URL, depth: Int)], ListingError> {
        var found: [(url: URL, depth: Int)] = []
        var queue: [(URL, Int)] = [(folder, 0)]
        var first = true
        while !queue.isEmpty, found.count < maxItems {
            let (directory, depth) = queue.removeFirst()
            let entries: [Entry]
            do {
                entries = try contents(directory)
            } catch {
                if first { return .failure(classify(error)) }
                continue
            }
            first = false
            for entry in entries {
                found.append((entry.url, depth))
                if found.count >= maxItems { break }
                if includeSubfolders, depth + 1 <= maxDepth, entry.opens, !isInProgressName(entry.url.lastPathComponent) {
                    queue.append((entry.url, depth + 1))
                }
            }
        }
        return .success(found)
    }

    public static func classify(_ error: Error) -> ListingError {
        let nsError = error as NSError
        let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? NSError
        let posix = nsError.domain == NSPOSIXErrorDomain ? nsError.code : (underlying?.domain == NSPOSIXErrorDomain ? underlying?.code : nil)
        if nsError.domain == NSCocoaErrorDomain, nsError.code == NSFileReadNoPermissionError { return .denied }
        if posix == Int(EPERM) || posix == Int(EACCES) { return .denied }
        if nsError.domain == NSCocoaErrorDomain, nsError.code == NSFileReadNoSuchFileError || nsError.code == NSFileNoSuchFileError {
            return .missing
        }
        if posix == Int(ENOENT) || posix == Int(ENOTDIR) { return .missing }
        return .unreadable(nsError.localizedDescription)
    }

    /// True when any folder above `url` is a package (an app or bundle):
    /// Folder Rules never watches or acts inside one.
    public static func isInsidePackage(_ url: URL) -> Bool {
        var current = url.standardizedFileURL.deletingLastPathComponent()
        while current.path != "/" && !current.path.isEmpty {
            if (try? current.resourceValues(forKeys: [.isPackageKey]))?.isPackage == true { return true }
            current = current.deletingLastPathComponent()
        }
        return false
    }
}

extension FolderRuleFileInfo {
    /// Whether there is a first page a rule can read: a PDF's, or (9.4) a
    /// Hangul document's.
    public var hasPage: Bool { !isDirectory && (kinds.contains(.pdf) || HangulDocument.isOne(url)) }

    /// 7.13 (GPT F11): one read serves every rule of a pass, recognizing a
    /// scan when any rule asks. A rule that doesn't recognize scans must not
    /// decide on recognized text, so for it a recognized page reads as a
    /// page without text — as if it had read the PDF alone.
    public func seen(by rule: FolderRule) -> FolderRuleFileInfo {
        guard let pdf, pdf.recognized, !rule.recognizesScans else { return self }
        var copy = self
        copy.pdf = FolderRulePDFContent(state: .noText)
        return copy
    }
}
