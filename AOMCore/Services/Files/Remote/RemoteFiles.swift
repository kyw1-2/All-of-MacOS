import CryptoKit
import Foundation
import Security

/// 7.25 (DeepSeek 2026-11-28 §5.2, ForkLift/Transmit): remote folders —
/// WebDAV, S3 and S3-compatible storage, SFTP — browsed, uploaded to,
/// downloaded from and synced with a local folder.
///
/// WebDAV and S3 speak HTTPS through URLSession (S3 signed with AWS
/// Signature V4). SFTP runs the system's `/usr/bin/sftp` in batch mode, so
/// it uses your SSH keys, `~/.ssh/config` and ssh-agent; it can't type a
/// password. Passwords and secret keys live in the Keychain.
public struct RemoteConnection: Codable, Identifiable, Equatable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Identifiable, Sendable {
        case webdav, s3, sftp
        public var title: String {
            switch self {
            case .webdav: return "WebDAV"
            case .s3: return "S3"
            case .sftp: return "SFTP"
            }
        }
    }
    public var id = UUID()
    public var name: String
    public var kind: Kind
    /// WebDAV: the base URL. S3: the endpoint (https://s3.<region>.amazonaws.com
    /// or an S3-compatible one). SFTP: user@host or a ~/.ssh/config alias.
    public var address: String
    /// WebDAV user name; S3 access key id. SFTP: unused.
    public var user: String = ""
    /// S3 bucket.
    public var bucket: String = ""
    /// S3 region (us-east-1 when empty).
    public var region: String = ""
    /// SFTP port; 0 = 22.
    public var port: Int = 0
    /// The folder a connection opens at.
    public var rootPath: String = "/"
    /// Public HTTPS prefix that corresponds to rootPath.
    public var publicBaseURL: String?
    /// S3 signed link lifetime. Nil preserves existing connection profiles.
    public var signedLinkDays: Int?

    public init(id: UUID = UUID(), name: String, kind: Kind, address: String, user: String = "", bucket: String = "",
                region: String = "", port: Int = 0, rootPath: String = "/", publicBaseURL: String? = nil, signedLinkDays: Int? = nil) {
        self.id = id
        self.name = name
        self.kind = kind
        self.address = address
        self.user = user
        self.bucket = bucket
        self.region = region
        self.port = port
        self.rootPath = rootPath
        self.publicBaseURL = publicBaseURL
        self.signedLinkDays = signedLinkDays
    }
}

public struct RemoteItem: Hashable, Identifiable, Sendable {
    public var path: String          // absolute on the server, "/" separated, no trailing slash for files
    public var name: String
    public var isFolder: Bool
    public var size: Int64
    public var modified: Date?
    public var id: String { path }
}

public enum RemoteError: LocalizedError {
    case badAddress, invalidPath, insecureTransport, unsafeRedirect, badHTTPResponse, http(Int, String), sftp(String), notFound
    case folderNotEmpty
    public var errorDescription: String? {
        switch self {
        case .badAddress: return "The address isn't a valid URL."
        case .invalidPath: return "The remote folder or file path isn't valid."
        case .insecureTransport: return "Use HTTPS for WebDAV or S3. HTTP is allowed only on a numeric loopback address."
        case .unsafeRedirect: return "The server redirected this request. Use its final WebDAV or S3 endpoint."
        case .badHTTPResponse: return "The server didn't return an HTTP response."
        case .http(let code, let detail):
            // 7.62 (P1): 401/403, 429 and 5xx by their reason.
            let head = ConnectFailureReason.classify(status: code)?.title ?? "The server answered \(code)"
            return head + (detail.isEmpty ? "." : ": \(detail).")
        case .sftp(let detail): return detail.isEmpty ? "sftp failed." : detail
        case .notFound: return "Not found on the server."
        case .folderNotEmpty: return "This server deletes only empty folders. Delete what is in it first."
        }
    }

    /// Whether trying again may help: the server, or the way to it, had a bad
    /// moment. 9.3: a refused sign-in and a file that is gone were tried three
    /// times as well.
    public static func mayPass(_ error: Error) -> Bool {
        switch error {
        case let error as URLError: ![.cancelled, .badURL, .unsupportedURL, .userAuthenticationRequired].contains(error.code)
        case RemoteError.http(let code, _): code == 408 || code == 429 || code >= 500 && code != 507
        case RemoteError.sftp(let reason): !reason.contains("sign-in") && !reason.contains("known_hosts") && !reason.contains("doesn't allow")
        default: false
        }
    }

    /// Whether what is left of a task would meet the same: nothing answers
    /// there, it lets this connection do nothing, or it is full.
    public static func isOutOfReach(_ error: Error) -> Bool {
        switch error {
        case let error as URLError: error.code != .cancelled
        case RemoteError.http(let code, _): code == 401 || code == 507
        case RemoteError.sftp(let reason):
            ["sign-in", "known_hosts", "SFTP transfer timed out", "Connection reset", "Connection closed", "Broken pipe"].contains { reason.contains($0) }
                || [ConnectFailureReason.cannotFindServer(nil), .refused(nil), .timeout, .offline].contains { $0.sentence == reason }
        case RemoteError.badAddress, RemoteError.insecureTransport, RemoteError.unsafeRedirect, RemoteError.badHTTPResponse: true
        default: false
        }
    }
}

public protocol RemoteClient: Sendable {
    func list(_ path: String) async throws -> [RemoteItem]
    /// One level, each row checked to be a child of the folder.
    func listDirectory(_ path: String) async throws -> RemoteDirectoryListing
    /// The human browser may show entries that cannot be used to infer sync
    /// absences (such as SFTP links), but retains the evidence of uncertainty.
    func browseDirectory(_ path: String) async throws -> RemoteDirectoryListing
    /// Every file under `path`, keyed by its path relative to it. `found`: how
    /// many there are so far.
    func listRecursively(_ path: String, limit: Int, found: (Int) -> Void) async throws -> RemoteListing
    /// How many folders are asked for at a time.
    var simultaneousListings: Int { get }
    /// `moved`: how many of the file's bytes are over, from any thread, where
    /// the connection can tell.
    func download(_ path: String, to local: URL, moved: @escaping @Sendable (Int64) -> Void) async throws
    func upload(_ local: URL, to path: String, moved: @escaping @Sendable (Int64) -> Void) async throws
    func delete(_ path: String) async throws
    /// A folder; one the server only takes when it is empty isn't said to be
    /// gone while it holds something.
    func deleteFolder(_ path: String) async throws
    func makeFolder(_ path: String) async throws
}

/// A one-level listing with evidence about entries that could not be trusted.
/// Counts never include server-provided names or paths.
public struct RemoteDirectoryListing: Sendable {
    public var items: [RemoteItem]
    public var skippedUnsafeCount: Int
    public var complete: Bool
    /// The server had more than it gave. `complete` is false for a name that
    /// was left out too, and that name can't be one a file here would take.
    public let isCut: Bool
    /// Some omitted rows may still occupy valid child names (e.g. conflicting
    /// metadata, a DAV property failure or an SFTP link). Missing names in
    /// such a listing do not authorize an unconditional upload.
    public let mayHideAddressableItems: Bool

    public init(items: [RemoteItem] = [], skippedUnsafeCount: Int = 0, complete: Bool = true,
                mayHideAddressableItems: Bool = false) {
        isCut = !complete
        self.items = items
        self.skippedUnsafeCount = skippedUnsafeCount
        self.mayHideAddressableItems = mayHideAddressableItems
        self.complete = complete && skippedUnsafeCount == 0 && !mayHideAddressableItems
    }

    func checked(in folder: String) -> Self {
        var accepted: [String: RemoteItem] = [:]
        var ambiguous = Set<String>()
        var skipped = skippedUnsafeCount
        let children = RemotePath.absoluteSegments(folder, allowsFolderSuffix: true)
        guard let children else { return Self(skippedUnsafeCount: skipped + items.count, complete: false) }
        for item in items {
            guard let parts = RemotePath.absoluteSegments(item.path, allowsFolderSuffix: item.isFolder),
                  parts.count == children.count + 1, RemotePath.starts(parts, with: children), let name = parts.last,
                  RemotePath.syncRelativePath(name) != nil else {
                skipped += 1
                continue
            }
            var checked = item
            checked.path = "/" + parts.joined(separator: "/")
            checked.name = name
            if ambiguous.contains(checked.path) { skipped += 1; continue }
            if let previous = accepted[checked.path] {
                // Same wire spelling and metadata can be a duplicated row.
                // Conflicting paths or metadata must never choose a winner.
                if previous.path.utf8.elementsEqual(checked.path.utf8) && previous == checked { continue }
                accepted[checked.path] = nil
                ambiguous.insert(checked.path)
                skipped += 2
                continue
            }
            accepted[checked.path] = checked
        }
        return Self(items: accepted.values.sorted { $0.path.utf8.lexicographicallyPrecedes($1.path.utf8) },
                    skippedUnsafeCount: skipped, complete: !isCut && (complete || skippedUnsafeCount > 0 || mayHideAddressableItems),
                    mayHideAddressableItems: mayHideAddressableItems || !ambiguous.isEmpty)
    }
}

/// 7.35 (P0-01): a recursive listing and the folders it didn't reach.
public struct RemoteListing: Sendable {
    public var items: [String: RemoteItem] = [:]
    /// Folders left unlisted when the limit was reached.
    var unlisted: [String] = []
    public internal(set) var skippedUnsafeCount = 0
    public var complete: Bool { unlisted.isEmpty && skippedUnsafeCount == 0 }
}

extension RemoteClient {
    public func browseDirectory(_ path: String) async throws -> RemoteDirectoryListing {
        try await listDirectory(path)
    }

    public func listDirectory(_ path: String) async throws -> RemoteDirectoryListing {
        guard let folder = RemotePath.canonicalFolder(path) else { throw RemoteError.invalidPath }
        return RemoteDirectoryListing(items: try await list(folder)).checked(in: folder)
    }

    public var simultaneousListings: Int { 1 }

    public func listRecursively(_ path: String, limit: Int = 20_000) async throws -> RemoteListing {
        try await listRecursively(path, limit: limit) { _ in }
    }

    public func download(_ path: String, to local: URL) async throws { try await download(path, to: local) { _ in } }
    public func upload(_ local: URL, to path: String) async throws { try await upload(local, to: path) { _ in } }
    /// WebDAV takes a folder with all that is in it.
    public func deleteFolder(_ path: String) async throws { try await delete(path) }

    /// Every file under `path`, recursively, keyed by path relative to it.
    /// 7.35 (P0-01): at the limit it stops and says which folders it left,
    /// instead of returning a list that looks whole. 9.2: several folders at a
    /// time where the server takes it; each was waited for before the next.
    public func listRecursively(_ path: String, limit: Int, found: (Int) -> Void) async throws -> RemoteListing {
        guard let root = RemotePath.canonicalFolder(path),
              let rootParts = RemotePath.absoluteSegments(root, allowsFolderSuffix: false) else { throw RemoteError.invalidPath }
        var listing = RemoteListing()
        var folders = [root]
        var visited = 0
        while !folders.isEmpty {
            if listing.items.count >= limit || visited >= limit {
                listing.unlisted += folders.reversed()
                break
            }
            let next = Array(folders.suffix(min(max(1, simultaneousListings), limit - visited)).reversed())
            folders.removeLast(next.count)
            visited += next.count
            let pages: [RemoteDirectoryListing]
            do { pages = try await listDirectories(next) } catch RemoteError.notFound where next == [root] {
                // A missing or inaccessible root isn't evidence that both
                // sides should mirror emptiness. Explicit upload can seed it.
                listing.unlisted.append(root)
                return listing
            }
            var descendants: [String] = []
            for (folder, page) in zip(next, pages) {
                listing.skippedUnsafeCount += page.skippedUnsafeCount
                if !page.complete { listing.unlisted.append(folder) }
                for item in page.items {
                    guard let parts = RemotePath.absoluteSegments(item.path, allowsFolderSuffix: false),
                          parts.count > rootParts.count, RemotePath.starts(parts, with: rootParts),
                          let relative = RemotePath.syncRelativePath(parts.dropFirst(rootParts.count).joined(separator: "/")) else {
                        listing.skippedUnsafeCount += 1
                        continue
                    }
                    if item.isFolder { descendants.append(item.path); continue }
                    guard listing.items.count < limit else { listing.unlisted.append(folder); break }
                    listing.items[relative] = item
                }
            }
            found(listing.items.count)
            folders += descendants.reversed()
        }
        return listing
    }

    /// One listing for each folder, in their order.
    private func listDirectories(_ folders: [String]) async throws -> [RemoteDirectoryListing] {
        if folders.count == 1 { return [try await listDirectory(folders[0])] }
        return try await withThrowingTaskGroup(of: (Int, RemoteDirectoryListing).self) { group in
            for (index, folder) in folders.enumerated() {
                group.addTask { (index, try await self.listDirectory(folder)) }
            }
            var pages = [RemoteDirectoryListing?](repeating: nil, count: folders.count)
            for try await (index, page) in group { pages[index] = page }
            return pages.compactMap { $0 }
        }
    }
}

extension RemoteListing {
    /// 9.2: a tree from one flat list of its files, held to what the walk
    /// from folder to folder holds it to: a name that is a file in one row and
    /// a folder in another, or a folder spelled in two ways, is left out with
    /// all that is in it, and the listing says that it isn't whole.
    init(flat files: [RemoteItem], under root: String, skipped: Int = 0, complete: Bool = true) {
        self.init()
        skippedUnsafeCount = skipped
        if !complete { unlisted.append(root) }
        guard let rootParts = RemotePath.absoluteSegments(root, allowsFolderSuffix: true) else { unlisted.append(root); return }
        var accepted: [String: RemoteItem] = [:]
        var ambiguous = Set<String>()
        for file in files {
            guard !file.isFolder, let parts = RemotePath.absoluteSegments(file.path, allowsFolderSuffix: false),
                  parts.count > rootParts.count, RemotePath.starts(parts, with: rootParts),
                  let relative = RemotePath.syncRelativePath(parts.dropFirst(rootParts.count).joined(separator: "/")) else {
                skippedUnsafeCount += 1
                continue
            }
            if ambiguous.contains(relative) { skippedUnsafeCount += 1; continue }
            if let known = accepted[relative] {
                if known.path.utf8.elementsEqual(file.path.utf8), known == file { continue }
                accepted[relative] = nil
                ambiguous.insert(relative)
                skippedUnsafeCount += 2
                continue
            }
            accepted[relative] = file
        }
        // The folders the files are in, each with the bytes it was spelled in.
        var folders: [String: String] = [:]
        var refused = Set<String>()
        func folder(of relative: String) -> String? {
            relative.utf8.lastIndex(of: 47).map { String(relative[..<$0]) }
        }
        for relative in accepted.keys {
            var next = folder(of: relative)
            while let name = next {
                if let known = folders[name] {
                    if known.utf8.elementsEqual(name.utf8) { break }
                    refused.insert(name)
                } else {
                    folders[name] = name
                    if accepted[name] != nil { refused.insert(name) }
                }
                next = folder(of: name)
            }
        }
        skippedUnsafeCount += 2 * refused.count
        items = refused.isEmpty ? accepted : accepted.filter { relative, _ in
            if refused.contains(relative) { return false }
            var next = folder(of: relative)
            while let name = next {
                if refused.contains(name) { return false }
                next = folder(of: name)
            }
            return true
        }
    }
}

public enum RemotePath {
    /// "/a/b" → "/a/b/" (a folder prefix), "/" stays "/".
    public static func folder(_ path: String) -> String { path.utf8.last == 47 ? path : path + "/" }
    public static func join(_ folder: String, _ name: String) -> String { self.folder(folder) + name }

    /// The folder a connection opens at, as it was typed. 9.3.1: without its
    /// first slash nothing there could be listed, and nothing said why.
    public static func start(_ typed: String) -> String {
        let path = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        return path.utf8.first == 47 ? path : "/" + path
    }

    /// Canonical sync coordinates are already decoded, never normalized.
    /// Split on slash bytes so Unicode grapheme boundaries cannot hide a separator.
    public static func syncRelativePath(_ path: String) -> String? {
        guard pieces(path.utf8).allSatisfy(validSegment),
              let archivePath = AOMArchive.safeRelativePath(path), archivePath.utf8.elementsEqual(path.utf8) else { return nil }
        return path
    }

    public static func canonicalFolder(_ path: String) -> String? {
        absoluteSegments(path, allowsFolderSuffix: true).map { "/" + $0.joined(separator: "/") }
    }

    public static func validatedJoin(_ folder: String, relative: String) -> String? {
        guard let root = canonicalFolder(folder), let relative = syncRelativePath(relative) else { return nil }
        return join(root, relative)
    }

    static func pieces<Bytes: Collection>(_ bytes: Bytes) -> [String] where Bytes.Element == UInt8 {
        bytes.split(separator: 47, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }
    }

    static func validSegment(_ part: String) -> Bool {
        !part.isEmpty && part != "." && part != ".." &&
            !part.utf8.contains(47) && !part.utf8.contains(92) &&
            !part.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
    }

    static func absoluteSegments(_ path: String, allowsFolderSuffix: Bool) -> [String]? {
        let bytes = path.utf8
        guard bytes.first == 47 else { return nil }
        if bytes.count == 1 { return [] }
        let body = bytes.dropFirst()
        if !allowsFolderSuffix && body.last == 47 { return nil }
        let parts = pieces(body.last == 47 ? body.dropLast() : body)
        guard !parts.isEmpty, parts.allSatisfy(validSegment) else { return nil }
        return parts
    }

    static func starts(_ parts: [String], with prefix: [String]) -> Bool {
        parts.count >= prefix.count && zip(parts, prefix).allSatisfy { $0.0.utf8.elementsEqual($0.1.utf8) }
    }
    /// The folders above a path, top down, without "/": "/a/b/c.txt" → ["/a", "/a/b"].
    static func ancestors(_ path: String) -> [String] {
        var result: [String] = []
        var folder = parent(path)
        while folder != "/" { result.insert(folder, at: 0); folder = parent(folder) }
        return result
    }

    public static func parent(_ path: String) -> String {
        guard let parts = absoluteSegments(path, allowsFolderSuffix: true), parts.count > 1 else { return "/" }
        return "/" + parts.dropLast().joined(separator: "/")
    }
}

// MARK: - Keychain

public enum RemoteKeychain {
    public static let service = "com.kyw.allofmacos.remote"

    public static func secret(for id: UUID) -> String? {
        guard !AOMSupportDirectory.isRunningTests else { return nil }
        let (status, data) = AOMKeychain(service: service).read(id.uuidString)
        guard status == errSecSuccess, let data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    public static func setSecret(_ value: String?, for id: UUID, label: String) -> Bool {
        let data = value.flatMap { $0.isEmpty ? nil : Data($0.utf8) }
        return AOMKeychain(service: service).set(data, account: id.uuidString, label: "All of MacOS — \(label)") == errSecSuccess
    }

}

public enum RemoteClients {
    public static func make(_ connection: RemoteConnection) throws -> RemoteClient {
        try make(connection, secret: { RemoteKeychain.secret(for: connection.id) ?? "" })
    }

    /// Validate an editor draft without reading Keychain or starting a session.
    public static func validate(_ connection: RemoteConnection) throws {
        _ = try make(connection, secret: { "" })
    }

    private static func make(_ connection: RemoteConnection, secret: () -> String) throws -> RemoteClient {
        switch connection.kind {
        case .webdav:
            let url = try RemoteHTTPPolicy.endpoint(connection.address)
            return WebDAVClient(base: url, user: connection.user, password: secret())
        case .s3:
            let endpoint = connection.address.isEmpty ? "https://s3.\(connection.region.isEmpty ? "us-east-1" : connection.region).amazonaws.com" : connection.address
            let url = try RemoteHTTPPolicy.endpoint(endpoint)
            return S3Client(endpoint: url, bucket: connection.bucket, region: connection.region.isEmpty ? "us-east-1" : connection.region,
                            accessKey: connection.user, secretKey: secret())
        case .sftp:
            guard SFTPClient.isSafeDestination(connection.address) else { throw RemoteError.badAddress }
            return SFTPClient(destination: connection.address, port: connection.port)
        }
    }
}

// MARK: - WebDAV

public struct WebDAVClient: RemoteClient {
    public let base: URL
    public let user: String
    public let password: String
    private var session: URLSession { RemoteHTTPPolicy.session(for: base, kind: .webdav) }
    public var simultaneousListings: Int { 5 }

    public func url(_ path: String) -> URL {
        validatedURL(path) ?? base
    }

    private func validatedURL(_ path: String) -> URL? {
        guard let segments = RemotePath.absoluteSegments(path, allowsFolderSuffix: true),
              var components = URLComponents(url: base, resolvingAgainstBaseURL: false),
              components.query == nil, components.fragment == nil,
              let baseSegments = WebDAVParser.segments(components.percentEncodedPath.isEmpty ? "/" : components.percentEncodedPath,
                                                       allowsFolderSuffix: true) else { return nil }
        let encoded = (baseSegments + segments).map(S3Signer.encode).joined(separator: "/")
        components.percentEncodedPath = "/" + encoded + (path.utf8.last == 47 && !encoded.isEmpty ? "/" : "")
        return components.url
    }

    func request(_ method: String, _ path: String) throws -> URLRequest {
        guard let candidate = validatedURL(path) else { throw RemoteError.invalidPath }
        let destination = try RemoteHTTPPolicy.destination(candidate, from: base)
        var request = URLRequest(url: destination)
        request.httpMethod = method
        request.httpShouldHandleCookies = false
        if !user.isEmpty {
            request.setValue("Basic " + Data("\(user):\(password)".utf8).base64EncodedString(), forHTTPHeaderField: "Authorization")
        }
        request.timeoutInterval = 60
        return request
    }

    private func check(_ response: URLResponse, _ data: Data = Data()) throws {
        guard let http = response as? HTTPURLResponse else { throw RemoteError.badHTTPResponse }
        guard (200..<300).contains(http.statusCode) else {
            if http.statusCode == 404 { throw RemoteError.notFound }
            if (300..<400).contains(http.statusCode) { throw RemoteError.unsafeRedirect }
            throw RemoteError.http(http.statusCode, WebDAVParser.errorMessage(data))
        }
    }

    public func list(_ path: String) async throws -> [RemoteItem] {
        try await listDirectory(path).items
    }

    public func listDirectory(_ path: String) async throws -> RemoteDirectoryListing {
        guard let folder = RemotePath.canonicalFolder(path) else { throw RemoteError.invalidPath }
        var request = try request("PROPFIND", RemotePath.folder(folder))
        request.setValue("1", forHTTPHeaderField: "Depth")
        request.setValue("application/xml", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(#"<?xml version="1.0"?><d:propfind xmlns:d="DAV:"><d:prop><d:resourcetype/><d:getcontentlength/><d:getlastmodified/></d:prop></d:propfind>"#.utf8)
        let (data, response) = try await session.data(for: request)
        try check(response, data)
        return WebDAVParser.directory(data, base: base, folder: folder)
    }

    public func download(_ path: String, to local: URL, moved: @escaping @Sendable (Int64) -> Void) async throws {
        let (temporary, response) = try await session.download(for: request("GET", path), delegate: RemoteHTTPMeter(received: moved))
        try check(response)
        try RemoteHTTPPolicy.place(temporary, at: local, from: response)
    }

    public func upload(_ local: URL, to path: String, moved: @escaping @Sendable (Int64) -> Void) async throws {
        let meter = RemoteHTTPMeter(sent: moved)
        var (data, response) = try await session.upload(for: request("PUT", path), fromFile: local, delegate: meter)
        // 409: a parent folder is missing (a sync into new folders). Make
        // them, top down, and try once more.
        if (response as? HTTPURLResponse)?.statusCode == 409 {
            for folder in RemotePath.ancestors(path) { try await makeFolder(folder) }
            (data, response) = try await session.upload(for: request("PUT", path), fromFile: local, delegate: meter)
        }
        try check(response, data)
    }

    public func delete(_ path: String) async throws {
        let (data, response) = try await session.data(for: request("DELETE", path))
        try check(response, data)
    }

    public func makeFolder(_ path: String) async throws {
        let (data, response) = try await session.data(for: request("MKCOL", RemotePath.folder(path)))
        // 405: it exists already.
        if (response as? HTTPURLResponse)?.statusCode == 405 { return }
        try check(response, data)
    }
}

/// Pure: a PROPFIND multistatus body → items.
public enum WebDAVParser {
    public static func items(_ data: Data, basePath: String) -> [RemoteItem] {
        guard let parts = RemotePath.absoluteSegments(basePath.isEmpty ? "/" : basePath, allowsFolderSuffix: true) else { return [] }
        return parse(data, base: parts, origin: nil).items
    }

    static func listing(_ data: Data, base: URL, verified: Bool = false) -> RemoteDirectoryListing {
        guard let origin = URLComponents(url: base, resolvingAgainstBaseURL: false),
              let parts = segments(origin.percentEncodedPath.isEmpty ? "/" : origin.percentEncodedPath,
                                   allowsFolderSuffix: true) else { return RemoteDirectoryListing(complete: false) }
        return parse(data, base: parts, origin: origin, verified: verified)
    }

    static func directory(_ data: Data, base: URL, folder: String) -> RemoteDirectoryListing {
        var page = listing(data, base: base, verified: true)
        func isSelf(_ item: RemoteItem) -> Bool { item.isFolder && item.path.utf8.elementsEqual(folder.utf8) }
        // A successful HTTP response is not an authoritative Depth:1 listing
        // if it doesn't describe the actual requested collection itself.
        let sawCollection = page.items.contains(where: isSelf)
        page.items.removeAll(where: isSelf)
        return RemoteDirectoryListing(items: page.items, skippedUnsafeCount: page.skippedUnsafeCount,
                                      complete: !page.isCut && sawCollection,
                                      mayHideAddressableItems: page.mayHideAddressableItems).checked(in: folder)
    }

    /// Split the encoded DAV path first; decoding a segment may never create
    /// a new delimiter. In particular a literal percent in a name stays literal.
    static func segments(_ encoded: String, allowsFolderSuffix: Bool) -> [String]? {
        let bytes = encoded.utf8
        guard bytes.first == 47 else { return nil }
        if bytes.count == 1 { return [] }
        let body = bytes.dropFirst()
        if !allowsFolderSuffix && body.last == 47 { return nil }
        let encodedParts = RemotePath.pieces(body.last == 47 ? body.dropLast() : body)
        guard !encodedParts.isEmpty else { return nil }
        var result: [String] = []
        for segment in encodedParts {
            guard let decoded = segment.removingPercentEncoding, RemotePath.validSegment(decoded) else { return nil }
            result.append(decoded)
        }
        return result
    }

    private static func hrefPath(_ href: String, origin: URLComponents?) -> String? {
        guard !href.utf8.contains(63), !href.utf8.contains(35), !href.utf8.contains(92),
              !href.unicodeScalars.contains(where: CharacterSet.controlCharacters.union(.whitespacesAndNewlines).contains) else { return nil }
        if href.utf8.first == 47 { return href }
        guard let origin, let marker = href.range(of: "://", options: .literal) else { return nil }
        let remainder = href[marker.upperBound...].utf8
        guard let slash = remainder.firstIndex(of: 47) else { return nil }
        let authority = String(href[..<marker.upperBound]) + String(decoding: remainder[..<slash], as: UTF8.self)
        guard let supplied = URLComponents(string: authority), supplied.user == nil, supplied.password == nil,
              let scheme = supplied.scheme?.lowercased(), scheme == "http" || scheme == "https",
              scheme == origin.scheme?.lowercased(), let host = supplied.host?.lowercased(), host == origin.host?.lowercased(),
              (supplied.port ?? (scheme == "https" ? 443 : 80)) ==
                  (origin.port ?? (scheme == "https" ? 443 : 80)) else { return nil }
        return String(decoding: remainder[slash...], as: UTF8.self)
    }

    private static func parse(_ data: Data, base: [String], origin: URLComponents?, verified: Bool = false) -> RemoteDirectoryListing {
        let delegate = Delegate()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.shouldResolveExternalEntities = false
        parser.delegate = delegate
        guard parser.parse(), delegate.validRoot else { return RemoteDirectoryListing(complete: false) }
        var skipped = 0
        let items = delegate.responses.compactMap { response -> RemoteItem? in
            let properties = verified ? response.verifiedProperties : response.allProperties
            guard let properties, let href = hrefPath(response.href, origin: origin),
                  let parts = segments(href, allowsFolderSuffix: properties.isCollection == true),
                  RemotePath.starts(parts, with: base) else { skipped += 1; return nil }
            let relative = parts.dropFirst(base.count)
            let path = "/" + relative.joined(separator: "/")
            let name = relative.last ?? "/"
            return RemoteItem(path: path, name: name, isFolder: properties.isCollection == true, size: properties.length ?? 0,
                              modified: properties.modified.flatMap(httpDate))
        }
        return RemoteDirectoryListing(items: items, skippedUnsafeCount: skipped, mayHideAddressableItems: skipped > 0)
    }

    /// Why, in the server's own words: the message in its XML (Nextcloud,
    /// ownCloud), or a line of plain text. 9.3.1: what a proxy answered stood in
    /// the window as the HTML of its page.
    static func errorMessage(_ data: Data) -> String {
        let text = String(decoding: data.prefix(4_096), as: UTF8.self)
        var said = text[...]
        if let start = text.range(of: "message>"), let end = text.range(of: "</", range: start.upperBound..<text.endIndex) {
            said = text[start.upperBound..<end.lowerBound]
        } else if text.contains("<") {
            return ""
        }
        let line = said.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        // What it is put into ends with a full stop.
        return String(line.prefix(200)).trimmingCharacters(in: CharacterSet(charactersIn: ". "))
    }

    static func httpDate(_ string: String) -> Date? {
        // 7.27: one cached formatter, not one per listed file.
        AOMFormatters.rfc1123.date(from: string)
    }

    private final class Delegate: NSObject, XMLParserDelegate {
        struct Properties {
            var isCollection: Bool?
            var length: Int64?
            var modified: String?

            mutating func merge(_ other: Self) {
                isCollection = other.isCollection ?? isCollection
                length = other.length ?? length
                modified = other.modified ?? modified
            }
        }

        struct PropertyStatus {
            var succeeded: Bool?
            var properties = Properties()
        }

        struct Response {
            var href = ""
            var succeeded: Bool?
            var propstats: [PropertyStatus] = []

            var allProperties: Properties {
                propstats.reduce(into: Properties()) { $0.merge($1.properties) }
            }

            var verifiedProperties: Properties? {
                guard succeeded != false else { return nil }
                let good = propstats.filter { $0.succeeded == true }
                guard !good.isEmpty else { return nil }
                // A 404 optional property is normal. Do not use its values
                // to establish type, size or modification time.
                return good.reduce(into: Properties()) { $0.merge($1.properties) }
            }
        }

        var responses: [Response] = []
        var validRoot = false
        private var depth = 0
        private var current: Response?
        private var propstat: PropertyStatus?
        private var inResourceType = false
        private var text = ""

        private static func successful(_ value: String) -> Bool {
            let fields = value.split(whereSeparator: \.isWhitespace)
            guard fields.count >= 2, fields[0].hasPrefix("HTTP/"), fields[1].utf8.count == 3,
                  let code = Int(fields[1]) else { return false }
            return (200..<300).contains(code)
        }

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                    attributes: [String: String] = [:]) {
            if depth == 0 { validRoot = name == "multistatus" && namespaceURI == "DAV:" }
            depth += 1
            text = ""
            guard namespaceURI == "DAV:" else { return }
            switch (depth, name) {
            case (2, "response"): current = Response()
            case (3, "propstat") where current != nil: propstat = PropertyStatus()
            case (5, "resourcetype") where propstat != nil:
                inResourceType = true
                propstat?.properties.isCollection = false
            case (6, "collection") where inResourceType: propstat?.properties.isCollection = true
            default: break
            }
        }
        func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }
        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            defer { depth -= 1; text = "" }
            guard namespaceURI == "DAV:" else { return }
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            switch (depth, name) {
            case (3, "href"): if current?.href.isEmpty == true { current?.href = text }
            case (3, "status"):
                if current?.succeeded != false { current?.succeeded = Self.successful(value) }
            case (4, "status"):
                if propstat?.succeeded != false { propstat?.succeeded = Self.successful(value) }
            case (5, "getcontentlength"): propstat?.properties.length = Int64(value).flatMap { $0 >= 0 ? $0 : nil }
            case (5, "getlastmodified"): propstat?.properties.modified = value
            case (5, "resourcetype"): inResourceType = false
            case (3, "propstat"):
                if let propstat { current?.propstats.append(propstat) }
                propstat = nil
            case (2, "response"):
                if let current { responses.append(current) }
                current = nil
            default: break
            }
        }
    }
}

// MARK: - S3 (Signature V4)

public struct S3Client: RemoteClient {
    public let endpoint: URL
    public let bucket: String
    public let region: String
    let accessKey: String
    let secretKey: String
    private var session: URLSession { RemoteHTTPPolicy.session(for: endpoint, kind: .s3) }
    public var now: @Sendable () -> Date = { Date() }

    /// 9.2: the whole tree from one flat list, a thousand files to a request.
    /// It was asked for folder by folder, each with a request of its own.
    public func listRecursively(_ path: String, limit: Int, found: (Int) -> Void) async throws -> RemoteListing {
        guard let root = RemotePath.canonicalFolder(path) else { throw RemoteError.invalidPath }
        let prefix = Self.key(RemotePath.folder(root))
        var files: [RemoteItem] = []
        var token: String?
        var seen = Set<String>()
        var skipped = 0
        var complete = true
        repeat {
            var query = [("list-type", "2"), ("prefix", prefix)]
            if let token { query.append(("continuation-token", token)) }
            let (data, response) = try await session.data(for: signed("GET", key: "", query: query))
            do { try check(response, data) } catch RemoteError.notFound {
                return RemoteListing(flat: [], under: root, complete: false)
            }
            let page = S3ListParser.listing(data)
            files += page.listing.items
            found(files.count)
            skipped += page.listing.skippedUnsafeCount
            complete = complete && page.listing.complete
            token = page.next
            if let token, !seen.insert(token).inserted || files.count >= limit || seen.count >= limit / 100 + 100 {
                complete = false
                break
            }
        } while token != nil
        if files.count > limit { files.removeLast(files.count - limit); complete = false }
        return RemoteListing(flat: files, under: root, skipped: skipped, complete: complete)
    }

    /// Path-style: endpoint/bucket/key — works with AWS and S3-compatible stores.
    public func url(key: String, query: [(String, String)] = []) -> URL {
        var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false) ?? URLComponents()
        components.percentEncodedPath = "/" + S3Signer.encode(bucket) + (key.isEmpty ? "" : "/" + S3Signer.encodePath(key))
        if !query.isEmpty {
            components.percentEncodedQuery = query.sorted { $0.0 < $1.0 }
                .map { S3Signer.encode($0.0) + "=" + S3Signer.encode($0.1) }.joined(separator: "&")
        }
        return components.url ?? endpoint
    }

    public func shareURL(path: String, seconds: Int) -> URL? {
        guard endpoint.scheme?.lowercased() == "https", !accessKey.isEmpty, !secretKey.isEmpty,
              let base = try? RemoteHTTPPolicy.destination(url(key: Self.key(path)), from: endpoint) else { return nil }
        return S3Signer.presign(base, accessKey: accessKey, secretKey: secretKey, region: region, date: now(), seconds: seconds)
    }

    func signed(_ method: String, key: String, query: [(String, String)] = []) throws -> URLRequest {
        let destination = try RemoteHTTPPolicy.destination(url(key: key, query: query), from: endpoint)
        var request = URLRequest(url: destination)
        request.httpMethod = method
        request.httpShouldHandleCookies = false
        request.timeoutInterval = 120
        S3Signer.sign(&request, accessKey: accessKey, secretKey: secretKey, region: region, date: now())
        return request
    }

    private static func key(_ path: String) -> String {
        path.utf8.first == 47 ? String(decoding: path.utf8.dropFirst(), as: UTF8.self) : path
    }

    private func check(_ response: URLResponse, _ data: Data = Data()) throws {
        guard let http = response as? HTTPURLResponse else { throw RemoteError.badHTTPResponse }
        if (200..<300).contains(http.statusCode) { return }
        if http.statusCode == 404 { throw RemoteError.notFound }
        if (300..<400).contains(http.statusCode) { throw RemoteError.unsafeRedirect }
        throw RemoteError.http(http.statusCode, S3ListParser.errorMessage(data) ?? "")
    }

    public func list(_ path: String) async throws -> [RemoteItem] {
        try await listDirectory(path).items
    }

    public func listDirectory(_ path: String) async throws -> RemoteDirectoryListing {
        guard let folder = RemotePath.canonicalFolder(path) else { throw RemoteError.invalidPath }
        let prefix = Self.key(RemotePath.folder(folder))
        var items: [RemoteItem] = []
        var token: String?
        var seen = Set<String>()
        var skipped = 0
        var complete = true
        repeat {
            var query = [("list-type", "2"), ("delimiter", "/"), ("prefix", prefix)]
            if let token { query.append(("continuation-token", token)) }
            let (data, response) = try await session.data(for: signed("GET", key: "", query: query))
            try check(response, data)
            let page = S3ListParser.listing(data)
            items += page.listing.items
            skipped += page.listing.skippedUnsafeCount
            complete = complete && !page.listing.isCut
            token = page.next
            if let token, !seen.insert(token).inserted || seen.count >= 100 || items.count >= 20_000 {
                complete = false
                break
            }
        } while token != nil
        return RemoteDirectoryListing(items: items, skippedUnsafeCount: skipped, complete: complete).checked(in: folder)
    }

    public func download(_ path: String, to local: URL, moved: @escaping @Sendable (Int64) -> Void) async throws {
        let (temporary, response) = try await session.download(for: signed("GET", key: Self.key(path)), delegate: RemoteHTTPMeter(received: moved))
        do { try check(response) } catch {
            try? FileManager.default.removeItem(at: temporary)
            throw error
        }
        try RemoteHTTPPolicy.place(temporary, at: local, from: response)
    }

    public func upload(_ local: URL, to path: String, moved: @escaping @Sendable (Int64) -> Void) async throws {
        let (data, response) = try await session.upload(for: signed("PUT", key: Self.key(path)), fromFile: local, delegate: RemoteHTTPMeter(sent: moved))
        try check(response, data)
    }

    public func delete(_ path: String) async throws {
        let (data, response) = try await session.data(for: signed("DELETE", key: Self.key(path)))
        try check(response, data)
    }

    /// 9.3.1: a folder is there while a key begins with its name, and S3 answers
    /// "deleted" to a key it never had: a folder with files in it was said to
    /// be gone, and stayed. The empty object that stands for one goes.
    public func deleteFolder(_ path: String) async throws {
        guard let parts = RemotePath.absoluteSegments(path, allowsFolderSuffix: true), !parts.isEmpty else { throw RemoteError.invalidPath }
        let marker = parts.joined(separator: "/") + "/"
        let (data, response) = try await session.data(for: signed("GET", key: "", query: [("list-type", "2"), ("max-keys", "2"), ("prefix", marker)]))
        try check(response, data)
        guard let keys = S3ListParser.keys(data) else { throw RemoteError.badHTTPResponse }
        guard keys.allSatisfy({ $0.utf8.elementsEqual(marker.utf8) }) else { throw RemoteError.folderNotEmpty }
        let (answer, result) = try await session.data(for: signed("DELETE", key: marker))
        try check(result, answer)
    }

    /// S3 has no folders; an empty "name/" object stands for one.
    public func makeFolder(_ path: String) async throws {
        var request = try signed("PUT", key: Self.key(RemotePath.folder(path)))
        request.httpBody = Data()
        let (data, response) = try await session.data(for: request)
        try check(response, data)
    }
}

/// Pure: AWS Signature Version 4 for S3, with the same authenticated URL policy.
public enum S3Signer {
    public static let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    public static func encode(_ string: String) -> String {
        string.addingPercentEncoding(withAllowedCharacters: unreserved) ?? string
    }

    static func encodePath(_ key: String) -> String {
        RemotePath.pieces(key.utf8).map(encode).joined(separator: "/")
    }

    public static func sign(_ request: inout URLRequest, accessKey: String, secretKey: String, region: String, date: Date) {
        guard let url = request.url, (try? RemoteHTTPPolicy.origin(url)) != nil, let host = url.host else {
            // A caller may have reused a request built for a previous URL.
            request.setValue(nil, forHTTPHeaderField: "Authorization")
            request.setValue(nil, forHTTPHeaderField: "x-amz-date")
            request.setValue(nil, forHTTPHeaderField: "x-amz-content-sha256")
            return
        }
        let amzDate = timestamp(date)
        let day = String(amzDate.prefix(8))
        let hostHeader = url.port.map { "\(host):\($0)" } ?? host
        let payload = "UNSIGNED-PAYLOAD"
        request.setValue(amzDate, forHTTPHeaderField: "x-amz-date")
        request.setValue(payload, forHTTPHeaderField: "x-amz-content-sha256")
        let headers = [("host", hostHeader), ("x-amz-content-sha256", payload), ("x-amz-date", amzDate)]
        let signedHeaders = headers.map(\.0).joined(separator: ";")
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let canonical = [request.httpMethod ?? "GET",
                         components?.percentEncodedPath.isEmpty == false ? components!.percentEncodedPath : "/",
                         components?.percentEncodedQuery ?? "",
                         headers.map { "\($0.0):\($0.1)\n" }.joined(),
                         signedHeaders,
                         payload].joined(separator: "\n")
        let scope = "\(day)/\(region)/s3/aws4_request"
        let signature = sign(canonical, timestamp: amzDate, scope: scope, secret: secretKey, day: day, region: region)
        request.setValue("AWS4-HMAC-SHA256 Credential=\(accessKey)/\(scope), SignedHeaders=\(signedHeaders), Signature=\(signature)",
                         forHTTPHeaderField: "Authorization")
    }

    static func presign(_ url: URL, accessKey: String, secretKey: String, region: String, date: Date, seconds: Int) -> URL? {
        guard (1...604_800).contains(seconds), let origin = try? RemoteHTTPPolicy.origin(url, endpoint: true),
              origin.scheme == "https", var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let host = components.host else { return nil }
        let time = timestamp(date)
        let day = String(time.prefix(8))
        let scope = "\(day)/\(region)/s3/aws4_request"
        let query = [("X-Amz-Algorithm", "AWS4-HMAC-SHA256"),
                     ("X-Amz-Credential", accessKey + "/" + scope), ("X-Amz-Date", time),
                     ("X-Amz-Expires", String(seconds)), ("X-Amz-SignedHeaders", "host")]
            .map { $0.0 + "=" + encode($0.1) }.joined(separator: "&")
        let hostHeader = components.port.map { "\(host):\($0)" } ?? host
        let path = components.percentEncodedPath.isEmpty ? "/" : components.percentEncodedPath
        let canonical = ["GET", path, query, "host:\(hostHeader)\n", "host", "UNSIGNED-PAYLOAD"].joined(separator: "\n")
        let signature = sign(canonical, timestamp: time, scope: scope, secret: secretKey, day: day, region: region)
        components.percentEncodedQuery = query + "&X-Amz-Signature=" + signature
        return components.url
    }

    private static func timestamp(_ date: Date) -> String {
        AOMFormatters.date("yyyyMMdd'T'HHmmss'Z'", timeZone: TimeZone(identifier: "UTC")!).string(from: date)
    }

    private static func sign(_ canonical: String, timestamp: String, scope: String, secret: String, day: String, region: String) -> String {
        let toSign = ["AWS4-HMAC-SHA256", timestamp, scope, hex(SHA256.hash(data: Data(canonical.utf8)))].joined(separator: "\n")
        var key = SymmetricKey(data: Data("AWS4\(secret)".utf8))
        for part in [day, region, "s3", "aws4_request"] {
            key = SymmetricKey(data: Data(HMAC<SHA256>.authenticationCode(for: Data(part.utf8), using: key)))
        }
        return hex(HMAC<SHA256>.authenticationCode(for: Data(toSign.utf8), using: key))
    }

    public static func hex<D: Sequence>(_ bytes: D) -> String where D.Element == UInt8 {
        bytes.hex
    }
}

/// Pure: ListObjectsV2 results.
public enum S3ListParser {
    public static func parse(_ data: Data) -> (items: [RemoteItem], next: String?) {
        let result = listing(data)
        return (result.listing.items, result.next)
    }

    /// Nil when it isn't a listing.
    private static func read(_ data: Data) -> Delegate? {
        let delegate = Delegate()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.shouldResolveExternalEntities = false
        parser.delegate = delegate
        guard parser.parse(), delegate.validRoot, delegate.encoding == nil || delegate.encoding == "url" else { return nil }
        return delegate
    }

    /// Every key of a page as it is, the objects that stand for folders too.
    static func keys(_ data: Data) -> [String]? {
        read(data).map { page in page.objects.map { page.encoding == "url" ? $0.key.removingPercentEncoding ?? $0.key : $0.key } }
    }

    static func listing(_ data: Data) -> (listing: RemoteDirectoryListing, next: String?) {
        guard let delegate = read(data) else { return (RemoteDirectoryListing(complete: false), nil) }
        // With no EncodingType, XMLParser has already decoded XML entities
        // and percentages are literal key bytes. Only URL-encoded key and
        // prefix fields have one extra decoding step; pagination tokens never do.
        func key(_ raw: String) -> String? {
            delegate.encoding == "url" ? raw.removingPercentEncoding : raw
        }
        var skipped = 0
        let iso = AOMFormatters.iso8601Fractional
        func item(_ name: String, isFolder: Bool, size: Int64, modified: Date?) -> RemoteItem? {
            guard !name.isEmpty, name.utf8.last == 47 || !isFolder,
                  let parts = RemotePath.absoluteSegments("/" + name, allowsFolderSuffix: isFolder),
                  let leaf = parts.last else { skipped += 1; return nil }
            return RemoteItem(path: "/" + parts.joined(separator: "/"), name: leaf, isFolder: isFolder,
                              size: size, modified: modified)
        }
        var items = delegate.prefixes.compactMap { prefix -> RemoteItem? in
            guard let decoded = key(prefix) else { skipped += 1; return nil }
            return item(decoded, isFolder: true, size: 0, modified: nil)
        }
        for object in delegate.objects {
            guard let decoded = key(object.key) else { skipped += 1; continue }
            if decoded.utf8.last == 47 {
                if object.size != 0 || RemotePath.absoluteSegments("/" + decoded, allowsFolderSuffix: true) == nil { skipped += 1 }
                continue // A validated folder marker is not synced as a file.
            }
            if let entry = item(decoded, isFolder: false, size: object.size,
                                modified: iso.date(from: object.modified) ?? AOMFormatters.iso8601.date(from: object.modified)) {
                items.append(entry)
            }
        }
        let next = delegate.truncated == true ? delegate.next.flatMap { $0.isEmpty ? nil : $0 } : nil
        return (RemoteDirectoryListing(items: items, skippedUnsafeCount: skipped,
                                       complete: delegate.truncated == false || next != nil), next)
    }

    public static func errorMessage(_ data: Data) -> String? {
        guard let text = String(data: data, encoding: .utf8),
              let start = text.range(of: "<Message>"), let end = text.range(of: "</Message>"), start.upperBound <= end.lowerBound else { return nil }
        return String(text[start.upperBound..<end.lowerBound])
    }

    private final class Delegate: NSObject, XMLParserDelegate {
        struct Object { var key = ""; var size: Int64 = 0; var modified = "" }
        var objects: [Object] = []
        var prefixes: [String] = []
        var truncated: Bool?
        var next: String?
        var encoding: String?
        var validRoot = false
        private var depth = 0
        private var current: Object?
        private var inPrefixes = false
        private var text = ""

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                    attributes: [String: String] = [:]) {
            if depth == 0 { validRoot = name == "ListBucketResult" }
            depth += 1
            text = ""
            if name == "Contents" { current = Object() }
            if name == "CommonPrefixes" { inPrefixes = true }
        }
        func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }
        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            depth -= 1
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            switch name {
            case "Key": current?.key = text
            case "Size": current?.size = Int64(value) ?? 0
            case "LastModified": current?.modified = value
            case "Contents": if let current { objects.append(current) }; current = nil
            case "Prefix": if inPrefixes { prefixes.append(text) }
            case "CommonPrefixes": inPrefixes = false
            case "IsTruncated": truncated = value == "true" ? true : (value == "false" ? false : nil)
            case "NextContinuationToken": next = text
            case "EncodingType": encoding = value
            default: break
            }
            text = ""
        }
    }
}

// MARK: - SFTP (system sftp, batch mode)

public struct SFTPClient: RemoteClient {
    public let destination: String
    public let port: Int
    /// A server program on this Mac to talk to instead, for the tests.
    var program: String?

    public init(destination: String, port: Int) { (self.destination, self.port) = (destination, port) }

    /// A file takes as long as it takes: a connection that died is noticed
    /// within half a minute, and the task it is in can be stopped. Five minutes
    /// were for everything, so a big file on a slow line never arrived.
    static let transferLimit: TimeInterval = 24 * 3_600

    /// user@host, host or a ~/.ssh/config name: no leading "-" (it would be
    /// read as an option such as -oProxyCommand=…), no spaces or control
    /// characters.
    static func isSafeDestination(_ destination: String) -> Bool {
        !destination.isEmpty && !destination.hasPrefix("-")
            && !destination.unicodeScalars.contains { CharacterSet.whitespacesAndNewlines.contains($0) || CharacterSet.controlCharacters.contains($0) }
    }

    /// Pure: what sftp said, in words a person can act on.
    public static func explain(_ message: String, destination: String) -> String {
        if message.contains("Host key verification failed") || message.contains("No ED25519 host key is known")
            || message.contains("No RSA host key is known") || message.contains("REMOTE HOST IDENTIFICATION HAS CHANGED") {
            return "This server's key isn't in ~/.ssh/known_hosts yet (or it changed). Run ssh \(destination) in Terminal once, check the fingerprint, then try again."
        }
        // With the ways to sign in after it; without them it is about a file.
        if message.contains("Permission denied (") {
            return "The server refused the sign-in. SFTP here uses your SSH keys or ssh-agent (no passwords)."
        }
        for (words, reason) in [("Could not resolve hostname", ConnectFailureReason.cannotFindServer(nil)), ("Connection refused", .refused(nil)),
                                ("timed out", .timeout), ("Network is unreachable", .offline)] where message.contains(words) {
            return reason.sentence
        }
        if message.contains("Permission denied") { return "The server doesn't allow this here." }
        // 9.3: sftp ends with "Connection closed"; why is in the line before it.
        let lines = message.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return lines.last { !$0.hasPrefix("Connection closed") } ?? lines.last ?? ""
    }

    /// Runs only the fixed commands built by the typed methods below. A task
    /// that is cancelled ends it.
    private func run(_ commands: [String], for limit: TimeInterval = 300) async throws -> String {
        guard Self.isSafeDestination(destination) else { throw RemoteError.badAddress }
        try Task.checkCancellation()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: directory) }
        let batch = directory.appendingPathComponent("batch")
        try (commands.joined(separator: "\n") + "\n").write(to: batch, atomically: true, encoding: .utf8)
        var arguments = ["-b", batch.path]
        if let program {
            arguments += ["-D", program]
        } else {
            // A connection that died, in a sleep for one, is noticed in half a minute.
            arguments += ["-o", "BatchMode=yes", "-o", "ConnectTimeout=15", "-o", "ServerAliveInterval=15", "-o", "ServerAliveCountMax=2"]
            if port > 0 { arguments += ["-P", String(port)] }
            arguments += Self.sharing(destination: destination, port: port, in: FileManager.default.temporaryDirectory)
            arguments += ["--", destination]
        }
        let result = await AOMProcessRunner.run("/usr/bin/sftp", arguments, timeout: limit)
        if result.cancelled { throw CancellationError() }
        if result.timedOut { throw RemoteError.sftp("SFTP transfer timed out.") }
        if result.launchError == nil, result.status == 0 { return result.stdoutText }
        throw RemoteError.sftp(Self.explain(result.launchError ?? result.stderrText, destination: destination))
    }

    /// 9.2: one connection for the commands to a server, kept for a minute
    /// after the last. Every folder read and every file copied signed in anew,
    /// some 300 times for a sync of 100 folders and 200 files. The socket is
    /// AOM's own, in the user's private temporary folder.
    static func sharing(destination: String, port: Int, in temporary: URL) -> [String] {
        let folder = temporary.appendingPathComponent("aom-ssh", isDirectory: true)
        let name = SHA256.hash(data: Data("\(destination):\(port)".utf8)).prefix(6).hex
        let socket = folder.appendingPathComponent(name).path
        // macOS takes 103 bytes for a socket's path, and ssh adds 17 at first.
        guard socket.utf8.count <= 86, !socket.contains("%"), !socket.contains(" "),
              (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                        attributes: [.posixPermissions: 0o700])) != nil else { return [] }
        return ["ControlMaster=auto", "ControlPath=\(socket)", "ControlPersist=60"].flatMap { ["-o", $0] }
    }

    /// Quoting handles spaces, not OpenSSH's separate glob expansion.
    /// Refuse unsupported pattern characters rather than risk matching more
    /// than one file; this app only exposes literal, single-path operations.
    static func supportsSinglePath(_ path: String) -> Bool {
        !path.utf8.contains { byte in
            switch byte {
            case 42, 63, 91, 93, 123, 125: true // *, ?, brackets and braces
            default: false
            }
        }
    }

    /// A path as one sftp batch argument. Refuse control characters so the
    /// argument cannot start another line. Quotes and backslashes are escaped.
    public static func quote(_ path: String) throws -> String {
        guard !path.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
            throw RemoteError.sftp("The path contains a line break or control character.")
        }
        guard supportsSinglePath(path) else { throw RemoteError.sftp("SFTP here cannot address names with wildcard characters.") }
        return "\"" + path.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    private static func quoteAbsolutePath(_ path: String, allowsFolderSuffix: Bool = false,
                                          allowsRoot: Bool = false) throws -> String {
        guard let parts = RemotePath.absoluteSegments(path, allowsFolderSuffix: allowsFolderSuffix),
              allowsRoot || !parts.isEmpty else { throw RemoteError.invalidPath }
        return try quote(path)
    }

    public func list(_ path: String) async throws -> [RemoteItem] {
        SFTPListParser.items(try await directoryText(path), in: path)
    }

    public func listDirectory(_ path: String) async throws -> RemoteDirectoryListing {
        guard let folder = RemotePath.canonicalFolder(path) else { throw RemoteError.invalidPath }
        return SFTPListParser.syncListing(try await directoryText(folder), in: folder)
    }

    public func browseDirectory(_ path: String) async throws -> RemoteDirectoryListing {
        guard let folder = RemotePath.canonicalFolder(path) else { throw RemoteError.invalidPath }
        let output = try await directoryText(folder)
        return SFTPListParser.browserListing(output, in: folder)
    }

    private func directoryText(_ path: String) async throws -> String {
        let argument = try Self.quoteAbsolutePath(path, allowsFolderSuffix: true, allowsRoot: true)
        let output: String
        do { output = try await run(["ls -la " + argument]) } catch RemoteError.sftp(let message) where message.contains("not found") {
            throw RemoteError.notFound
        }
        return output
    }

    public func download(_ path: String, to local: URL, moved: @escaping @Sendable (Int64) -> Void) async throws {
        guard local.isFileURL else { throw RemoteError.invalidPath }
        let source = try Self.quoteAbsolutePath(path)
        let destination = try Self.quoteAbsolutePath(local.path)
        try FileManager.default.createDirectory(at: local.deletingLastPathComponent(), withIntermediateDirectories: true)
        // sftp says nothing while it runs a batch: the file it writes tells.
        let watch = Task.detached {
            while (try? await Task.sleep(nanoseconds: 500_000_000)) != nil {
                var info = stat()
                if stat(local.path, &info) == 0 { moved(Int64(info.st_size)) }
            }
        }
        defer { watch.cancel() }
        _ = try await run(["get -p " + source + " " + destination], for: Self.transferLimit)
    }

    private enum Naming { case done, refused, asideOnly }

    /// 9.3: a file gets its name on the server when all of it is there. One that
    /// was stopped, or whose connection was lost, left a part of itself under
    /// the name, in place of the file that had it.
    public func upload(_ local: URL, to path: String, moved: @escaping @Sendable (Int64) -> Void) async throws {
        guard local.isFileURL, let parts = RemotePath.absoluteSegments(path, allowsFolderSuffix: false), !parts.isEmpty else {
            throw RemoteError.invalidPath
        }
        let source = try Self.quoteAbsolutePath(local.path)
        let destination = try Self.quoteAbsolutePath(path)
        let mark = UUID().uuidString.prefix(8), asideName = ".aom-old-" + mark
        let staged = try Self.quoteAbsolutePath("/" + (parts.dropLast() + [".aom-part-" + mark]).joined(separator: "/"))
        let aside = try Self.quoteAbsolutePath("/" + (parts.dropLast() + [asideName]).joined(separator: "/"))
        // "-" lets a mkdir of a folder that exists fail quietly; every
        // missing level is made, top down. Validate before preparing a batch.
        let folders = try RemotePath.ancestors(path).map { "-mkdir " + (try Self.quoteAbsolutePath($0)) }
        let name = "rename " + staged + " " + destination
        // What tidies up isn't a part of the task, which may have been stopped.
        func remove() async { await Task.detached { _ = try? await run(["-rm " + staged], for: 20) }.value }
        do {
            _ = try await run(folders + ["put -p " + source + " " + staged], for: Self.transferLimit)
            // A server without OpenSSH's own rename gives no name that is in use.
            // 9.6.2: the old file steps aside and goes when the new one has its
            // name, or comes back; it was deleted first, and an upload that
            // broke off there left neither. A Stop doesn't come between.
            let naming = await Task.detached { () -> Naming in
                if (try? await run([name])) != nil { return .done }
                guard (try? await run(["rename " + destination + " " + aside])) != nil else { return .refused }
                if (try? await run([name])) != nil {
                    _ = try? await run(["-rm " + aside], for: 20)
                    return .done
                }
                return (try? await run(["rename " + aside + " " + destination])) != nil ? .refused : .asideOnly
            }.value
            switch naming {
            case .done: break
            case .asideOnly: throw RemoteError.sftp("The new file couldn't get its name. The old one is on the server as “\(asideName)”.")
            case .refused:
                // One that takes files and nothing else: under its name at once,
                // but never over a file that is there.
                var isThere = true
                do { _ = try await run(["ls -la " + destination]) } catch RemoteError.sftp(let message)
                    where message.contains("not found") || message.contains("doesn't allow") {
                    // It isn't, or this is a server that shows nothing; the
                    // person was asked about that one.
                    isThere = false
                }
                guard !isThere else {
                    throw RemoteError.sftp("This server doesn't allow replacing “\(parts.last ?? "")”; the file there is as it was. Choose Keep Both.")
                }
                _ = try await run(["put -p " + source + " " + destination], for: Self.transferLimit)
                await remove()
            }
        } catch {
            await remove()
            throw error
        }
    }

    public func delete(_ path: String) async throws {
        _ = try await run(["rm " + (try Self.quoteAbsolutePath(path))])
    }

    /// 9.3.1: `rm` takes no folder, so none could ever be deleted here.
    public func deleteFolder(_ path: String) async throws {
        let folder = try Self.quoteAbsolutePath(path, allowsFolderSuffix: true)
        do { _ = try await run(["rmdir " + folder]) } catch RemoteError.sftp(let reason) where Self.isFull(reason) { throw RemoteError.folderNotEmpty }
    }

    /// Pure: the protocol has no word for "not empty"; OpenSSH's server says
    /// only "Failure", others may have it in theirs.
    static func isFull(_ reason: String) -> Bool { reason.hasSuffix("Failure") || reason.lowercased().hasSuffix("not empty") }

    public func makeFolder(_ path: String) async throws {
        let folder = try Self.quoteAbsolutePath(path, allowsFolderSuffix: true)
        // -mkdir also suppresses real failures. Keep existing directories
        // idempotent, but require a usable directory before reporting success.
        _ = try await run(["-mkdir " + folder, "cd " + folder])
    }
}

/// Pure: `ls -la` output from sftp → items.
public enum SFTPListParser {
    public static func items(_ output: String, in folder: String, now: Date = Date()) -> [RemoteItem] {
        output.split(separator: "\n").compactMap { raw -> RemoteItem? in
            let line = String(raw)
            guard let kind = line.first, "-dl".contains(kind) else { return nil }
            let fields = line.split(separator: " ", maxSplits: 8, omittingEmptySubsequences: true)
            guard fields.count == 9 else { return nil }
            var name = String(fields[8])
            if kind == "l", let arrow = name.range(of: " -> ") { name = String(name[..<arrow.lowerBound]) }
            // sftp prints full paths when given a path; keep the last part.
            if name.contains("/") { name = name.split(separator: "/").last.map(String.init) ?? name }
            guard name != ".", name != ".." else { return nil }
            return RemoteItem(path: RemotePath.join(folder, name), name: name, isFolder: kind == "d",
                              size: Int64(fields[4]) ?? 0,
                              modified: date(month: String(fields[5]), day: String(fields[6]), yearOrTime: String(fields[7]), now: now))
        }
    }

    /// Everything the browser shows, links too. Only a row that isn't among
    /// them leaves the list uncertain: nearly every home folder has a link.
    static func browserListing(_ output: String, in folder: String, now: Date = Date()) -> RemoteDirectoryListing {
        let strict = syncListing(output, in: folder, now: now), shown = items(output, in: folder, now: now)
        let hidden = max(0, strict.skippedUnsafeCount - max(0, shown.count - strict.items.count))
        return RemoteDirectoryListing(items: shown, skippedUnsafeCount: hidden, complete: !strict.isCut, mayHideAddressableItems: hidden > 0)
    }

    /// The browser can show a link or best-effort name. Sync cannot follow
    /// links or treat an unparseable row as proof of a missing file.
    static func syncListing(_ output: String, in folder: String, now: Date = Date()) -> RemoteDirectoryListing {
        guard let root = RemotePath.canonicalFolder(folder),
              let rootParts = RemotePath.absoluteSegments(root, allowsFolderSuffix: false) else {
            return RemoteDirectoryListing(complete: false)
        }
        let prefix = RemotePath.folder(root)
        var result: [RemoteItem] = []
        var skipped = 0
        var sawSelf = false
        for line in output.split(separator: "\n") {
            if line.hasPrefix("sftp> ") { continue } // OpenSSH batch echo
            if line.hasPrefix("total "), let count = Int(line.dropFirst(6)), count >= 0 { continue }
            let fields = line.split(separator: " ", maxSplits: 8, omittingEmptySubsequences: true)
            guard let kind = line.first, kind == "-" || kind == "d", fields.count == 9,
                  let size = Int64(fields[4]), size >= 0,
                  let modified = date(month: String(fields[5]), day: String(fields[6]), yearOrTime: String(fields[7]), now: now)
            else { skipped += 1; continue }
            // Do not trim away filename bytes or flatten arbitrary full paths.
            let suffix = line[fields[7].endIndex...].utf8
            guard suffix.first == 32 else { skipped += 1; continue }
            let name = String(decoding: suffix.dropFirst(), as: UTF8.self)
            if kind == "d", name == "." || name.utf8.elementsEqual((prefix + ".").utf8) { sawSelf = true; continue }
            if kind == "d", name == ".." || name.utf8.elementsEqual((prefix + "..").utf8) { continue }
            var leaf = name
            if name.utf8.first == 47 {
                guard let parts = RemotePath.absoluteSegments(name, allowsFolderSuffix: kind == "d"),
                      parts.count == rootParts.count + 1, RemotePath.starts(parts, with: rootParts),
                      let last = parts.last else { skipped += 1; continue }
                leaf = last
            }
            guard leaf.utf8.first != 32, SFTPClient.supportsSinglePath(leaf)
            else { skipped += 1; continue }
            result.append(RemoteItem(path: prefix + leaf, name: leaf, isFolder: kind == "d", size: size, modified: modified))
        }
        return RemoteDirectoryListing(items: result, skippedUnsafeCount: skipped, complete: sawSelf || !result.isEmpty,
                                      mayHideAddressableItems: skipped > 0).checked(in: root)
    }

    /// "Nov 28 12:00" (this year, or last year if that is in the future) or "Nov 28 2025".
    public static func date(month: String, day: String, yearOrTime: String, now: Date) -> Date? {
        // 7.27: cached formatters (an SFTP listing parsed one per line).
        if yearOrTime.contains(":") {
            let year = Calendar.current.component(.year, from: now)
            guard let date = AOMFormatters.date("MMM d yyyy HH:mm").date(from: "\(month) \(day) \(year) \(yearOrTime)") else { return nil }
            return date > now.addingTimeInterval(86_400) ? Calendar.current.date(byAdding: .year, value: -1, to: date) : date
        }
        return AOMFormatters.date("MMM d yyyy").date(from: "\(month) \(day) \(yearOrTime)")
    }
}
