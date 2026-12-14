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
public struct RemoteConnection: Codable, Identifiable, Equatable {
    public enum Kind: String, Codable, CaseIterable, Identifiable {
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

public struct RemoteItem: Equatable, Identifiable {
    public var path: String          // absolute on the server, "/" separated, no trailing slash for files
    public var name: String
    public var isFolder: Bool
    public var size: Int64
    public var modified: Date?
    public var id: String { path }
}

public enum RemoteError: LocalizedError {
    case badAddress, http(Int, String), sftp(String), notFound
    public var errorDescription: String? {
        switch self {
        case .badAddress: return "The address isn't a valid URL."
        case .http(let code, let detail):
            // 7.62 (P1): 401/403, 429 and 5xx by their reason.
            let head = ConnectFailureReason.classify(status: code)?.title ?? "The server answered \(code)"
            return head + (detail.isEmpty ? "." : ": \(detail).")
        case .sftp(let detail): return detail.isEmpty ? "sftp failed." : detail
        case .notFound: return "Not found on the server."
        }
    }
}

public protocol RemoteClient {
    func list(_ path: String) async throws -> [RemoteItem]
    func download(_ path: String, to local: URL) async throws
    func upload(_ local: URL, to path: String) async throws
    func delete(_ path: String) async throws
    func makeFolder(_ path: String) async throws
}

/// 7.35 (P0-01): a recursive listing and the folders it didn't reach.
public struct RemoteListing {
    public var items: [String: RemoteItem] = [:]
    /// Folders left unlisted when the limit was reached.
    var unlisted: [String] = []
    public var complete: Bool { unlisted.isEmpty }
}

extension RemoteClient {
    /// Every file under `path`, recursively, keyed by path relative to it.
    /// 7.35 (P0-01): at the limit it stops and says which folders it left,
    /// instead of returning a list that looks whole.
    public func listRecursively(_ path: String, limit: Int = 20_000) async throws -> RemoteListing {
        var listing = RemoteListing()
        var folders = [path]
        let base = RemotePath.folder(path)
        while let folder = folders.popLast() {
            if listing.items.count >= limit {
                listing.unlisted = [folder] + folders
                break
            }
            let items: [RemoteItem]
            do { items = try await list(folder) } catch RemoteError.notFound where folder == path {
                // A folder that isn't there yet (the first sync into it) is empty.
                return RemoteListing()
            }
            for item in items {
                if item.isFolder { folders.append(item.path) } else {
                    listing.items[String(item.path.dropFirst(base.count))] = item
                }
            }
        }
        return listing
    }
}

public enum RemotePath {
    /// "/a/b" → "/a/b/" (a folder prefix), "/" stays "/".
    public static func folder(_ path: String) -> String { path.hasSuffix("/") ? path : path + "/" }
    public static func join(_ folder: String, _ name: String) -> String { self.folder(folder) + name }
    /// The folders above a path, top down, without "/": "/a/b/c.txt" → ["/a", "/a/b"].
    static func ancestors(_ path: String) -> [String] {
        var result: [String] = []
        var folder = parent(path)
        while folder != "/" { result.insert(folder, at: 0); folder = parent(folder) }
        return result
    }

    public static func parent(_ path: String) -> String {
        let trimmed = path.hasSuffix("/") && path.count > 1 ? String(path.dropLast()) : path
        guard let slash = trimmed.lastIndex(of: "/"), slash != trimmed.startIndex else { return "/" }
        return String(trimmed[..<slash])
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
        let secret = RemoteKeychain.secret(for: connection.id) ?? ""
        switch connection.kind {
        case .webdav:
            guard let url = URL(string: connection.address), url.scheme?.hasPrefix("http") == true else { throw RemoteError.badAddress }
            return WebDAVClient(base: url, user: connection.user, password: secret)
        case .s3:
            let endpoint = connection.address.isEmpty ? "https://s3.\(connection.region.isEmpty ? "us-east-1" : connection.region).amazonaws.com" : connection.address
            guard let url = URL(string: endpoint) else { throw RemoteError.badAddress }
            return S3Client(endpoint: url, bucket: connection.bucket, region: connection.region.isEmpty ? "us-east-1" : connection.region,
                            accessKey: connection.user, secretKey: secret)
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
    public var session: URLSession = .shared

    public func url(_ path: String) -> URL {
        let encoded = path.split(separator: "/", omittingEmptySubsequences: true)
            .map { String($0).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))) ?? String($0) }
            .joined(separator: "/")
        var string = base.absoluteString
        if string.hasSuffix("/") { string.removeLast() }
        return URL(string: string + "/" + encoded + (path.hasSuffix("/") && !encoded.isEmpty ? "/" : "")) ?? base
    }

    private func request(_ method: String, _ path: String) -> URLRequest {
        var request = URLRequest(url: url(path))
        request.httpMethod = method
        if !user.isEmpty {
            request.setValue("Basic " + Data("\(user):\(password)".utf8).base64EncodedString(), forHTTPHeaderField: "Authorization")
        }
        request.timeoutInterval = 60
        return request
    }

    private func check(_ response: URLResponse, _ data: Data = Data()) throws {
        guard let http = response as? HTTPURLResponse else { return }
        guard (200..<300).contains(http.statusCode) else {
            if http.statusCode == 404 { throw RemoteError.notFound }
            throw RemoteError.http(http.statusCode, String(data: data.prefix(200), encoding: .utf8) ?? "")
        }
    }

    public func list(_ path: String) async throws -> [RemoteItem] {
        var request = request("PROPFIND", RemotePath.folder(path))
        request.setValue("1", forHTTPHeaderField: "Depth")
        request.setValue("application/xml", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(#"<?xml version="1.0"?><d:propfind xmlns:d="DAV:"><d:prop><d:resourcetype/><d:getcontentlength/><d:getlastmodified/></d:prop></d:propfind>"#.utf8)
        let (data, response) = try await session.data(for: request)
        try check(response, data)
        let basePath = base.path.hasSuffix("/") ? String(base.path.dropLast()) : base.path
        return WebDAVParser.items(data, basePath: basePath)
            .filter { RemotePath.folder($0.path) != RemotePath.folder(path) }
    }

    public func download(_ path: String, to local: URL) async throws {
        let (temporary, response) = try await session.download(for: request("GET", path))
        try check(response)
        try? FileManager.default.removeItem(at: local)
        try FileManager.default.createDirectory(at: local.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: temporary, to: local)
    }

    public func upload(_ local: URL, to path: String) async throws {
        var (data, response) = try await session.upload(for: request("PUT", path), fromFile: local)
        // 409: a parent folder is missing (a sync into new folders). Make
        // them, top down, and try once more.
        if (response as? HTTPURLResponse)?.statusCode == 409 {
            for folder in RemotePath.ancestors(path) { try await makeFolder(folder) }
            (data, response) = try await session.upload(for: request("PUT", path), fromFile: local)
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
        let delegate = Delegate()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.delegate = delegate
        parser.parse()
        return delegate.responses.compactMap { response in
            guard var href = response.href.removingPercentEncoding ?? Optional(response.href) else { return nil }
            if let url = URL(string: response.href), url.scheme != nil { href = url.path.removingPercentEncoding ?? url.path }
            if !basePath.isEmpty, href.hasPrefix(basePath) { href = String(href.dropFirst(basePath.count)) }
            if !href.hasPrefix("/") { href = "/" + href }
            let path = href.count > 1 && href.hasSuffix("/") ? String(href.dropLast()) : href
            let name = path.split(separator: "/").last.map(String.init) ?? "/"
            return RemoteItem(path: path, name: name, isFolder: response.isCollection, size: response.length,
                              modified: response.modified.flatMap(httpDate))
        }
    }

    static func httpDate(_ string: String) -> Date? {
        // 7.27: one cached formatter, not one per listed file.
        AOMFormatters.rfc1123.date(from: string)
    }

    private final class Delegate: NSObject, XMLParserDelegate {
        struct Response { var href = ""; var isCollection = false; var length: Int64 = 0; var modified: String? }
        var responses: [Response] = []
        private var current: Response?
        private var text = ""

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                    attributes: [String: String] = [:]) {
            text = ""
            if name == "response" { current = Response() }
            if name == "collection" { current?.isCollection = true }
        }
        func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }
        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            switch name {
            case "href": if current?.href.isEmpty == true { current?.href = value }
            case "getcontentlength": current?.length = Int64(value) ?? 0
            case "getlastmodified": current?.modified = value
            case "response": if let current { responses.append(current) }; current = nil
            default: break
            }
            text = ""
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
    public var session: URLSession = .shared
    public var now: () -> Date = Date.init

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
        guard endpoint.scheme?.lowercased() == "https", !accessKey.isEmpty, !secretKey.isEmpty else { return nil }
        let base = url(key: Self.key(path))
        return S3Signer.presign(base, accessKey: accessKey, secretKey: secretKey, region: region, date: now(), seconds: seconds)
    }

    private func signed(_ method: String, key: String, query: [(String, String)] = []) -> URLRequest {
        var request = URLRequest(url: url(key: key, query: query))
        request.httpMethod = method
        request.timeoutInterval = 120
        S3Signer.sign(&request, accessKey: accessKey, secretKey: secretKey, region: region, date: now())
        return request
    }

    private static func key(_ path: String) -> String { path.hasPrefix("/") ? String(path.dropFirst()) : path }

    private func check(_ response: URLResponse, _ data: Data = Data()) throws {
        guard let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) else { return }
        if http.statusCode == 404 { throw RemoteError.notFound }
        throw RemoteError.http(http.statusCode, S3ListParser.errorMessage(data) ?? "")
    }

    public func list(_ path: String) async throws -> [RemoteItem] {
        var prefix = Self.key(RemotePath.folder(path))
        if prefix == "/" || prefix.isEmpty { prefix = "" }
        var items: [RemoteItem] = []
        var token: String?
        repeat {
            var query = [("list-type", "2"), ("delimiter", "/"), ("prefix", prefix)]
            if let token { query.append(("continuation-token", token)) }
            let (data, response) = try await session.data(for: signed("GET", key: "", query: query))
            try check(response, data)
            let page = S3ListParser.parse(data)
            items += page.items.filter { $0.path != "/" + prefix }
            token = page.next
        } while token != nil
        return items
    }

    public func download(_ path: String, to local: URL) async throws {
        let (temporary, response) = try await session.download(for: signed("GET", key: Self.key(path)))
        try check(response)
        try? FileManager.default.removeItem(at: local)
        try FileManager.default.createDirectory(at: local.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: temporary, to: local)
    }

    public func upload(_ local: URL, to path: String) async throws {
        let (data, response) = try await session.upload(for: signed("PUT", key: Self.key(path)), fromFile: local)
        try check(response, data)
    }

    public func delete(_ path: String) async throws {
        let (data, response) = try await session.data(for: signed("DELETE", key: Self.key(path)))
        try check(response, data)
    }

    /// S3 has no folders; an empty "name/" object stands for one.
    public func makeFolder(_ path: String) async throws {
        var request = signed("PUT", key: Self.key(RemotePath.folder(path)))
        request.httpBody = Data()
        let (data, response) = try await session.data(for: request)
        try check(response, data)
    }
}

/// Pure: AWS Signature Version 4 for S3 (unsigned payload, over HTTPS).
public enum S3Signer {
    public static let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    public static func encode(_ string: String) -> String {
        string.addingPercentEncoding(withAllowedCharacters: unreserved) ?? string
    }

    static func encodePath(_ key: String) -> String {
        key.split(separator: "/", omittingEmptySubsequences: false).map { encode(String($0)) }.joined(separator: "/")
    }

    public static func sign(_ request: inout URLRequest, accessKey: String, secretKey: String, region: String, date: Date) {
        guard let url = request.url, let host = url.host else { return }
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
        guard (1...604_800).contains(seconds), var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let host = components.host, !host.isEmpty, components.scheme == "https",
              components.user == nil, components.password == nil,
              components.query == nil, components.fragment == nil else { return nil }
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
        bytes.map { String(format: "%02x", $0) }.joined()
    }
}

/// Pure: ListObjectsV2 results.
public enum S3ListParser {
    public static func parse(_ data: Data) -> (items: [RemoteItem], next: String?) {
        let delegate = Delegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.parse()
        let iso = AOMFormatters.iso8601Fractional
        var items = delegate.prefixes.map { prefix -> RemoteItem in
            let path = "/" + (prefix.hasSuffix("/") ? String(prefix.dropLast()) : prefix)
            return RemoteItem(path: path, name: path.split(separator: "/").last.map(String.init) ?? path, isFolder: true, size: 0, modified: nil)
        }
        items += delegate.objects.filter { !$0.key.hasSuffix("/") }.map { object in
            let path = "/" + object.key
            return RemoteItem(path: path, name: path.split(separator: "/").last.map(String.init) ?? path, isFolder: false,
                              size: object.size, modified: iso.date(from: object.modified) ?? AOMFormatters.iso8601.date(from: object.modified))
        }
        return (items, delegate.truncated ? delegate.next : nil)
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
        var truncated = false
        var next: String?
        private var current: Object?
        private var inPrefixes = false
        private var text = ""

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                    attributes: [String: String] = [:]) {
            text = ""
            if name == "Contents" { current = Object() }
            if name == "CommonPrefixes" { inPrefixes = true }
        }
        func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }
        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            switch name {
            case "Key": current?.key = value
            case "Size": current?.size = Int64(value) ?? 0
            case "LastModified": current?.modified = value
            case "Contents": if let current { objects.append(current) }; current = nil
            case "Prefix": if inPrefixes { prefixes.append(value) }
            case "CommonPrefixes": inPrefixes = false
            case "IsTruncated": truncated = value == "true"
            case "NextContinuationToken": next = value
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

    /// user@host, host or a ~/.ssh/config name: no leading "-" (it would be
    /// read as an option such as -oProxyCommand=…), no spaces or control
    /// characters.
    static func isSafeDestination(_ destination: String) -> Bool {
        !destination.isEmpty && !destination.hasPrefix("-")
            && !destination.unicodeScalars.contains { CharacterSet.whitespacesAndNewlines.contains($0) || CharacterSet.controlCharacters.contains($0) }
    }

    /// Pure: sftp's last error line in words a person can act on.
    public static func explain(_ message: String, destination: String) -> String {
        if message.contains("Host key verification failed") || message.contains("No ED25519 host key is known")
            || message.contains("No RSA host key is known") || message.contains("REMOTE HOST IDENTIFICATION HAS CHANGED") {
            return "This server's key isn't in ~/.ssh/known_hosts yet (or it changed). Run ssh \(destination) in Terminal once, check the fingerprint, then try again."
        }
        if message.contains("Permission denied") {
            return "The server refused the sign-in. SFTP here uses your SSH keys or ssh-agent (no passwords)."
        }
        return message
    }

    /// Runs one batch of sftp commands; key authentication only.
    public func run(_ commands: [String]) async throws -> String {
        let destination = self.destination, port = self.port
        guard Self.isSafeDestination(destination) else { throw RemoteError.badAddress }
        return try await Task.detached(priority: .userInitiated) {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                    attributes: [.posixPermissions: 0o700])
            defer { try? FileManager.default.removeItem(at: directory) }
            let batch = directory.appendingPathComponent("batch")
            try (commands.joined(separator: "\n") + "\n").write(to: batch, atomically: true, encoding: .utf8)
            var arguments = ["-b", batch.path, "-o", "BatchMode=yes", "-o", "ConnectTimeout=15"]
            if port > 0 { arguments += ["-P", String(port)] }
            let result = FilesProcess.run("/usr/bin/sftp", arguments + ["--", destination], timeout: 300)
            if result.timedOut { throw RemoteError.sftp("SFTP transfer timed out.") }
            if result.succeeded { return result.stdout }
            let message = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            let last = message.split(separator: "\n").last.map(String.init) ?? message
            throw RemoteError.sftp(Self.explain(message.contains("Host key") ? message : last, destination: destination))
        }.value
    }

    /// A path as one sftp batch argument. Backslash and quote are escaped;
    /// a line break would end the command and start another one in the
    /// batch, so a path with any control character is refused.
    public static func quote(_ path: String) throws -> String {
        guard !path.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
            throw RemoteError.sftp("The path contains a line break or control character.")
        }
        return "\"" + path.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    public func list(_ path: String) async throws -> [RemoteItem] {
        let output: String
        do { output = try await run(["ls -la " + (try Self.quote(path))]) } catch RemoteError.sftp(let message) where message.contains("not found") {
            throw RemoteError.notFound
        }
        return SFTPListParser.items(output, in: path)
    }

    public func download(_ path: String, to local: URL) async throws {
        try FileManager.default.createDirectory(at: local.deletingLastPathComponent(), withIntermediateDirectories: true)
        _ = try await run(["get -p " + (try Self.quote(path)) + " " + (try Self.quote(local.path))])
    }

    public func upload(_ local: URL, to path: String) async throws {
        // "-" lets a mkdir of a folder that exists fail quietly; every
        // missing level is made, top down.
        let folders = try RemotePath.ancestors(path).map { "-mkdir " + (try Self.quote($0)) }
        _ = try await run(folders + ["put -p " + (try Self.quote(local.path)) + " " + (try Self.quote(path))])
    }

    public func delete(_ path: String) async throws { _ = try await run(["rm " + (try Self.quote(path))]) }
    public func makeFolder(_ path: String) async throws { _ = try await run(["-mkdir " + (try Self.quote(path))]) }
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
