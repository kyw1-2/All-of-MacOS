import CFNetwork
import Darwin
import Foundation

/// The only egress policy for WebDAV Basic credentials and S3 signatures.
/// Cleartext is restricted to unambiguous numeric loopback addresses. No
/// DNS names (including localhost) or permissive URL forms authorize it.
enum RemoteHTTPPolicy {
    struct Origin: Equatable {
        let scheme: String
        let host: String
        let port: Int
    }

    static func endpoint(_ raw: String) throws -> URL {
        guard let url = URL(string: raw) else { throw RemoteError.badAddress }
        _ = try origin(url, endpoint: true)
        // Inspect the user-provided authority too, before any URL parser
        // normalization of shorthand or numeric host syntax.
        if url.scheme?.lowercased() == "http", !validLoopbackAuthority(raw) {
            throw RemoteError.insecureTransport
        }
        return url
    }

    static func origin(_ url: URL, endpoint: Bool = false) throws -> Origin {
        guard url.baseURL == nil,
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = parts.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let encodedHost = parts.percentEncodedHost, !encodedHost.isEmpty, !encodedHost.contains("%"),
              parts.user == nil, parts.password == nil, parts.fragment == nil,
              !endpoint || parts.percentEncodedQuery == nil else { throw RemoteError.badAddress }
        let host = encodedHost.lowercased()
        let port = parts.port ?? (scheme == "https" ? 443 : 80)
        guard (1...65535).contains(port) else { throw RemoteError.badAddress }
        if scheme == "http", !validLoopbackAuthority(url.absoluteString) { throw RemoteError.insecureTransport }
        return Origin(scheme: scheme, host: host, port: port)
    }

    private static func validLoopbackAuthority(_ raw: String) -> Bool {
        guard raw.prefix(7).lowercased() == "http://" else { return false }
        let authority = raw.dropFirst(7).prefix { $0 != "/" && $0 != "?" && $0 != "#" }
        if authority.first == "[" {
            guard let closing = authority.firstIndex(of: "]"),
                  validPortSuffix(authority[authority.index(after: closing)...]) else { return false }
            let address = String(authority[authority.index(after: authority.startIndex)..<closing])
            var ipv6 = in6_addr()
            guard inet_pton(AF_INET6, address, &ipv6) == 1 else { return false }
            return withUnsafeBytes(of: &ipv6) { bytes in
                bytes.count == 16 && bytes.dropLast().allSatisfy { $0 == 0 } && bytes.last == 1
            }
        }
        let separator = authority.firstIndex(of: ":") ?? authority.endIndex
        guard validPortSuffix(authority[separator...]) else { return false }
        let host = authority[..<separator]
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 4 && parts.first == "127" && parts.allSatisfy {
            !$0.isEmpty && $0.utf8.allSatisfy { (48...57).contains($0) }
                && ($0.count == 1 || $0.first != "0") && UInt8($0) != nil
        }
    }

    private static func validPortSuffix(_ suffix: Substring) -> Bool {
        if suffix.isEmpty { return true }
        guard suffix.first == ":" else { return false }
        let port = suffix.dropFirst()
        guard port.utf8.allSatisfy({ (48...57).contains($0) }), let value = UInt16(port) else { return false }
        return value > 0
    }

    static func destination(_ url: URL, from endpoint: URL) throws -> URL {
        let expected = try origin(endpoint, endpoint: true)
        guard try origin(url) == expected else { throw RemoteError.badAddress }
        return url
    }

    /// Allow same-origin read redirects only for WebDAV. S3 signs the
    /// method/host/path/query: neither reuse nor automatically resign it.
    /// Do not replay mutations, even to the same origin.
    static func redirect(_ proposed: URLRequest, original: URLRequest?, responseURL: URL?,
                         kind: RemoteConnection.Kind) -> URLRequest? {
        guard kind == .webdav, let original, let method = original.httpMethod,
              method == "GET" || method == "PROPFIND", method == proposed.httpMethod,
              let startURL = original.url, let start = try? origin(startURL),
              let previousURL = responseURL, (try? origin(previousURL)) == start,
              let nextURL = proposed.url, (try? origin(nextURL)) == start else { return nil }
        // Use the original read, with its explicit Basic header and body,
        // only after validating every redirect against the original origin.
        var next = original
        next.url = nextURL
        next.httpShouldHandleCookies = false
        return next
    }

    /// A finished download where it goes, with the server's date for it. 9.2: it
    /// had the time it was downloaded, so the next sync took it for a change.
    static func place(_ temporary: URL, at local: URL, from response: URLResponse) throws {
        // Both clients request a whole object, never a byte range. In particular
        // a 206 is successful HTTP, but must not replace a complete local file.
        guard temporary.standardizedFileURL != local.standardizedFileURL else { throw RemoteError.invalidPath }
        var consumed = false
        defer { if !consumed { _ = unlink(temporary.path) } }
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.value(forHTTPHeaderField: "Content-Range") == nil else { throw IncompleteDownload() }
        if let length = http.value(forHTTPHeaderField: "Content-Length"),
           (http.value(forHTTPHeaderField: "Content-Encoding") ?? "identity").lowercased() == "identity" {
            // URLSession may decompress encoded content before it reaches us.
            guard let expected = Int64(length), let actual = FileTools.fingerprint(temporary),
                  expected == actual.size else { throw IncompleteDownload() }
        }
        let files = FileManager.default
        if let text = http.value(forHTTPHeaderField: "Last-Modified"), let date = WebDAVParser.httpDate(text) {
            try? files.setAttributes([.modificationDate: date], ofItemAtPath: temporary.path)
        }
        let parent = local.deletingLastPathComponent()
        try files.createDirectory(at: parent, withIntermediateDirectories: true)
        // Never unlink the old file first. rename also refuses a directory.
        if Darwin.rename(temporary.path, local.path) == 0 { consumed = true; return }
        let code = errno
        guard code == EXDEV else { throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO) }
        let stage = parent.appendingPathComponent(".aom-download-\(UUID().uuidString)", isDirectory: true)
        try files.createDirectory(at: stage, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: stage) }
        let copy = stage.appendingPathComponent("payload")
        try files.copyItem(at: temporary, to: copy)
        try Task.checkCancellation()
        guard Darwin.rename(copy.path, local.path) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    private struct IncompleteDownload: LocalizedError {
        var errorDescription: String? { "The server did not send the complete file." }
    }

    static func configuration(literalLoopback: Bool) -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCredentialStorage = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        if literalLoopback {
            // nil would inherit proxy settings (including automatic ones)
            // and could send a loopback HTTP request to a remote proxy.
            configuration.connectionProxyDictionary = [
                kCFNetworkProxiesHTTPEnable as String: 0,
                kCFNetworkProxiesHTTPSEnable as String: 0,
                kCFNetworkProxiesSOCKSEnable as String: 0,
                kCFNetworkProxiesProxyAutoConfigEnable as String: 0,
                kCFNetworkProxiesProxyAutoDiscoveryEnable as String: 0,
            ]
        }
        return configuration
    }

    // These are foreground sessions, so URLSession invokes the redirect
    // delegate for every data/download/upload redirect. They are not user
    // replaceable with a .shared session that bypasses the delegate.
    private static let davHTTPS = makeSession(kind: .webdav, literalLoopback: false)
    private static let davLoopback = makeSession(kind: .webdav, literalLoopback: true)
    private static let s3HTTPS = makeSession(kind: .s3, literalLoopback: false)
    private static let s3Loopback = makeSession(kind: .s3, literalLoopback: true)

    static func session(for url: URL, kind: RemoteConnection.Kind) -> URLSession {
        let loopback = url.scheme?.lowercased() == "http"
        return kind == .webdav ? (loopback ? davLoopback : davHTTPS) : (loopback ? s3Loopback : s3HTTPS)
    }

    private static func makeSession(kind: RemoteConnection.Kind, literalLoopback: Bool) -> URLSession {
        URLSession(configuration: configuration(literalLoopback: literalLoopback),
                   delegate: RedirectDelegate(kind: kind), delegateQueue: nil)
    }

    /// 9.3.1: what asks for a sign-in gets none, and the request ends with what
    /// the server says then (401, 407). To cancel the challenge ended the
    /// request instead: a wrong WebDAV password read "cancelled", and each file
    /// of an upload was sent to meet it.
    static func answer(to method: String) -> URLSession.AuthChallengeDisposition {
        method == NSURLAuthenticationMethodServerTrust ? .performDefaultHandling : .rejectProtectionSpace
    }

    /// A meter can be a request's own delegate beside this one: what it has no
    /// answer to is still asked here.
    private final class RedirectDelegate: NSObject, URLSessionTaskDelegate {
        let kind: RemoteConnection.Kind
        init(kind: RemoteConnection.Kind) { self.kind = kind }

        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(RemoteHTTPPolicy.redirect(request, original: task.originalRequest, responseURL: response.url, kind: kind))
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
            // Only the explicit request header carries remote credentials.
            // Preserve system TLS certificate validation; never answer a
            // server, TLS client-certificate or proxy credential challenge.
            completionHandler(RemoteHTTPPolicy.answer(to: challenge.protectionSpace.authenticationMethod), nil)
        }
    }
}

/// Tells how much of one request's file is over. It says nothing about
/// redirects and sign-ins; those stay with the session's delegate.
final class RemoteHTTPMeter: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let sent: (@Sendable (Int64) -> Void)?
    private let received: (@Sendable (Int64) -> Void)?
    private var watch: NSKeyValueObservation?

    init(sent: (@Sendable (Int64) -> Void)? = nil, received: (@Sendable (Int64) -> Void)? = nil) {
        self.sent = sent
        self.received = received
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64,
                    totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        sent?(totalBytesSent)
    }

    /// A download that is waited for tells no delegate how far it is, but its
    /// count can be watched.
    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        guard let received else { return }
        watch = task.observe(\.countOfBytesReceived) { task, _ in received(task.countOfBytesReceived) }
    }
}
