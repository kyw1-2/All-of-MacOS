import AppKit
import Foundation
import ImageIO

/// What a link card shows when the user lets AOM look the page up (parity
/// gap P03): the page title, the site's name and a preview image.
public struct ClipboardLinkCard: Equatable {
    public var title: String?
    public var siteName: String?
    public var imageURL: URL?

    public var isEmpty: Bool { title == nil && siteName == nil && imageURL == nil }
}

/// Which links a card may look up. Only http(s) without a user name or
/// password, never a local-network host, and never a link that looks like it
/// carries a secret, a signature or a one-time token, which a GET could leak
/// or use up.
public enum ClipboardLinkPolicy {
    public static func fetchableURL(for entry: ClipboardEntry) -> URL? {
        guard entry.kind == .link, let text = entry.text else { return nil }
        return fetchableURL(text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    public static func fetchableURL(_ text: String) -> URL? {
        guard !text.isEmpty, text.utf8.count <= 2_048, !text.contains(where: \.isWhitespace),
              let url = URL(string: text), let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              url.user == nil, url.password == nil,
              let host = url.host?.lowercased(), !host.isEmpty, !isLocal(host),
              !ClipboardSecretScanner.containsSecret(inText: text) else { return nil }
        return url
    }

    /// 7.27: every address the host resolves to is public. A public name can
    /// resolve to 127.0.0.1 (AOM's own router listens there), 169.254.169.254
    /// or a LAN address (DNS rebinding); the name test alone let those through.
    /// Blocking: call off the main thread.
    public static func resolvesToPublicAddresses(_ host: String) -> Bool {
        var hints = addrinfo(ai_flags: 0, ai_family: AF_UNSPEC, ai_socktype: SOCK_STREAM, ai_protocol: 0,
                             ai_addrlen: 0, ai_canonname: nil, ai_addr: nil, ai_next: nil)
        var result: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &result) == 0, let first = result else { return false }
        defer { freeaddrinfo(result) }
        var found = false
        var pointer: UnsafeMutablePointer<addrinfo>? = first
        while let info = pointer {
            defer { pointer = info.pointee.ai_next }
            guard let address = info.pointee.ai_addr else { continue }
            found = true
            if isLocal(address: address) { return false }
        }
        return found
    }

    /// Pure: a resolved address in a loopback, private, link-local, shared,
    /// multicast or unspecified range (IPv4, IPv6 and IPv4-mapped IPv6).
    public static func isLocal(address: UnsafePointer<sockaddr>) -> Bool {
        switch Int32(address.pointee.sa_family) {
        case AF_INET:
            let raw = address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
            return isLocal(ipv4: raw)
        case AF_INET6:
            let bytes = address.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { pointer -> [UInt8] in
                withUnsafeBytes(of: pointer.pointee.sin6_addr) { Array($0) }
            }
            return isLocal(ipv6: bytes)
        default:
            return true
        }
    }

    public static func isLocal(ipv4 value: UInt32) -> Bool {
        let a = value >> 24, b = (value >> 16) & 0xFF
        switch (a, b) {
        case (0, _), (10, _), (127, _), (169, 254), (192, 168): return true
        case (172, 16...31), (100, 64...127): return true
        default: return a >= 224
        }
    }

    public static func isLocal(ipv6 bytes: [UInt8]) -> Bool {
        guard bytes.count == 16 else { return true }
        if bytes.allSatisfy({ $0 == 0 }) { return true }                              // ::
        if bytes[0..<15].allSatisfy({ $0 == 0 }) && bytes[15] == 1 { return true }    // ::1
        if bytes[0..<10].allSatisfy({ $0 == 0 }) && bytes[10] == 0xFF && bytes[11] == 0xFF { // ::ffff:a.b.c.d
            let v4 = UInt32(bytes[12]) << 24 | UInt32(bytes[13]) << 16 | UInt32(bytes[14]) << 8 | UInt32(bytes[15])
            return isLocal(ipv4: v4)
        }
        if bytes[0] & 0xFE == 0xFC { return true }                                    // fc00::/7
        if bytes[0] == 0xFE && bytes[1] & 0xC0 == 0x80 { return true }                // fe80::/10
        if bytes[0] == 0xFF { return true }                                           // multicast
        return false
    }

    /// Hosts on this Mac or its network, including bare intranet names and
    /// every IP literal in a private, loopback, link-local or shared range.
    /// IPv6 literals are treated as local, and so is any numeric spelling
    /// other than a plain dotted quad (hex, octal or short forms such as
    /// `0x7f.1` or `0177.0.0.1`, which resolvers read as 127.0.0.1).
    public static func isLocal(_ host: String) -> Bool {
        let host = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]."))
        if host.contains(":") { return true }
        let localSuffixes = [".localhost", ".local", ".internal", ".lan", ".home.arpa", ".intranet", ".corp"]
        if host == "localhost" || localSuffixes.contains(where: host.hasSuffix) || !host.contains(".") { return true }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        let numeric = parts.allSatisfy { part in
            !part.isEmpty && (part.allSatisfy { $0.isASCII && $0.isNumber } || part.lowercased().hasPrefix("0x"))
        }
        guard numeric else { return false }
        let canonical = parts.count == 4 && parts.allSatisfy { $0 == "0" || !$0.hasPrefix("0") }
        let numbers = parts.compactMap { Int($0) }
        guard canonical, numbers.count == 4, numbers.allSatisfy({ (0...255).contains($0) }) else { return true }
        switch (numbers[0], numbers[1]) {
        case (0, _), (10, _), (127, _), (169, 254), (192, 168): return true
        case (172, 16...31), (100, 64...127): return true
        default: return numbers[0] >= 224
        }
    }
}

/// Reads a card from the head of an HTML page: Open Graph and Twitter tags,
/// then `<title>` and touch icons.
public enum ClipboardLinkMetadataParser {
    private static let metaTag = try! NSRegularExpression(pattern: "<meta\\b[^>]{0,2000}>", options: [.caseInsensitive])
    private static let linkTag = try! NSRegularExpression(pattern: "<link\\b[^>]{0,2000}>", options: [.caseInsensitive])
    private static let titleTag = try! NSRegularExpression(pattern: "<title\\b[^>]{0,500}>([\\s\\S]{0,2000}?)</title>", options: [.caseInsensitive])
    private static let attribute = try! NSRegularExpression(
        pattern: "([A-Za-z_:][-A-Za-z0-9_:.]*)\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)'|([^\\s\"'>]+))")

    public static func parse(html: String, baseURL: URL) -> ClipboardLinkCard {
        let prefix = String(html.prefix(400_000))
        let head = prefix.range(of: "</head>", options: .caseInsensitive).map { String(prefix[..<$0.lowerBound]) } ?? prefix
        var meta: [String: String] = [:]
        for tag in tags(metaTag, in: head) {
            let attributes = attributes(of: tag)
            guard let key = (attributes["property"] ?? attributes["name"] ?? attributes["itemprop"])?.lowercased(),
                  let content = attributes["content"], meta[key] == nil else { continue }
            meta[key] = content
        }
        let title = clean(meta["og:title"] ?? meta["twitter:title"] ?? firstTitle(in: head))
        let site = clean(meta["og:site_name"] ?? meta["application-name"] ?? meta["apple-mobile-web-app-title"])
        let image = meta["og:image:secure_url"] ?? meta["og:image"] ?? meta["og:image:url"]
            ?? meta["twitter:image"] ?? meta["twitter:image:src"] ?? touchIcon(in: head)
        let imageURL = image.flatMap { raw -> URL? in
            let value = (ClipboardSecretScanner.referenceDecoded(raw) ?? raw).trimmingCharacters(in: .whitespacesAndNewlines)
            guard let url = URL(string: value, relativeTo: baseURL)?.absoluteURL,
                  ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return nil }
            return url
        }
        return ClipboardLinkCard(title: title, siteName: site, imageURL: imageURL)
    }

    private static func tags(_ expression: NSRegularExpression, in text: String) -> [String] {
        expression.matches(in: text, range: NSRange(text.startIndex..., in: text)).prefix(400)
            .compactMap { Range($0.range, in: text).map { String(text[$0]) } }
    }

    public static func attributes(of tag: String) -> [String: String] {
        var result: [String: String] = [:]
        for match in attribute.matches(in: tag, range: NSRange(tag.startIndex..., in: tag)) {
            guard let nameRange = Range(match.range(at: 1), in: tag) else { continue }
            let value = (2...4).lazy.compactMap { Range(match.range(at: $0), in: tag) }.first.map { String(tag[$0]) } ?? ""
            let name = tag[nameRange].lowercased()
            if result[name] == nil { result[name] = value }
        }
        return result
    }

    private static func firstTitle(in head: String) -> String? {
        guard let match = titleTag.firstMatch(in: head, range: NSRange(head.startIndex..., in: head)),
              let range = Range(match.range(at: 1), in: head) else { return nil }
        return String(head[range])
    }

    private static func touchIcon(in head: String) -> String? {
        let links = tags(linkTag, in: head).map(attributes(of:))
        let ranked = links.filter { $0["href"] != nil }.sorted { rank($0["rel"]) < rank($1["rel"]) }
        guard let best = ranked.first, rank(best["rel"]) < 3 else { return nil }
        return best["href"]
    }

    private static func rank(_ rel: String?) -> Int {
        let rel = rel?.lowercased() ?? ""
        if rel.contains("apple-touch-icon") { return 0 }
        if rel.contains("icon") && !rel.contains("mask") { return 1 }
        return 3
    }

    /// Character references decoded, whitespace collapsed, at most 300 characters.
    public static func clean(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let decoded = ClipboardSecretScanner.referenceDecoded(raw) ?? raw
        let collapsed = decoded.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return collapsed.isEmpty ? nil : String(collapsed.prefix(300))
    }
}

/// Fetches and remembers link cards for the session. Nothing is written to
/// disk: results live in memory (200 pages), failures are remembered so a
/// page is asked at most once, and the network is touched only while both
/// switches are on.
@MainActor
public final class ClipboardLinkMetadataStore {
    public static let shared = ClipboardLinkMetadataStore()

    /// Fetches up to `limit` bytes. Injectable so tests never touch the network.
    public typealias Loader = @Sendable (URLRequest, Int) async throws -> (Data, URLResponse)
    public var loader: Loader = { request, limit in try await ClipboardLinkMetadataStore.fetch(request, limit: limit) }

    public nonisolated static let pageByteLimit = 512 * 1_024
    public nonisolated static let imageByteLimit = 2 * 1_024 * 1_024
    public static let capacity = 200

    private var cards: [URL: ClipboardLinkCard] = [:]
    /// 9.2: 20 MB of them, and none when memory runs short.
    private let images: NSCache<NSURL, CGImage> = {
        let cache = NSCache<NSURL, CGImage>()
        cache.totalCostLimit = 20 * 1_024 * 1_024
        return cache
    }()
    /// 7.27: when each URL last failed; forgotten after `failureLifetime`
    /// (a page that was offline is tried again) and bounded in number.
    private var failures: [URL: Date] = [:]
    public static let failureLifetime: TimeInterval = 300
    /// Bumped by removeAll, so a request it cancelled records nothing.
    private var generation = 0

    private func recentlyFailed(_ url: URL) -> Bool {
        guard let at = failures[url] else { return false }
        if Date().timeIntervalSince(at) < Self.failureLifetime { return true }
        failures[url] = nil
        return false
    }

    private func noteFailure(_ url: URL) {
        failures[url] = Date()
        if failures.count > Self.capacity {
            let now = Date()
            failures = failures.filter { now.timeIntervalSince($0.value) < Self.failureLifetime }
            if failures.count > Self.capacity { failures.removeAll() }
        }
    }
    private var inFlight: [URL: Task<ClipboardLinkCard?, Never>] = [:]
    private var imageTasks: [URL: Task<CGImage?, Never>] = [:]
    private var recent: [URL] = []
    /// Requests sent, for tests.
    public private(set) var requestCount = 0

    public func cachedCard(for url: URL) -> ClipboardLinkCard? { cards[url] }

    public func card(for url: URL, enabled: Bool) async -> ClipboardLinkCard? {
        guard enabled, ClipboardLinkPolicy.fetchableURL(url.absoluteString) != nil else { return nil }
        if let card = cards[url] { return card }
        if recentlyFailed(url) { return nil }
        if let task = inFlight[url] { return await task.value }
        let loader = loader
        requestCount += 1
        let task = Task { await Self.loadCard(url, loader: loader) }
        inFlight[url] = task
        let ticket = generation
        let card = await task.value
        guard ticket == generation else { return nil } // turned off meanwhile
        inFlight[url] = nil
        if let card { remember(url) { cards[url] = card } } else if !task.isCancelled { noteFailure(url) }
        return card
    }

    public func image(for card: ClipboardLinkCard, enabled: Bool) async -> CGImage? {
        guard enabled, let url = card.imageURL, ClipboardLinkPolicy.fetchableURL(url.absoluteString) != nil else { return nil }
        if let image = images.object(forKey: url as NSURL) { return image }
        if recentlyFailed(url) { return nil }
        if let task = imageTasks[url] { return await task.value }
        let loader = loader
        requestCount += 1
        let task = Task { await Self.loadImage(url, loader: loader) }
        imageTasks[url] = task
        let ticket = generation
        let image = await task.value
        guard ticket == generation else { return nil }
        imageTasks[url] = nil
        if let image { remember(url) { images.setObject(image, forKey: url as NSURL, cost: image.bytesPerRow * image.height) } } else if !task.isCancelled { noteFailure(url) }
        return image
    }

    /// Turning link cards off forgets everything fetched.
    public func removeAll() {
        for task in inFlight.values { task.cancel() }
        for task in imageTasks.values { task.cancel() }
        generation += 1
        inFlight.removeAll(); imageTasks.removeAll()
        cards.removeAll(); images.removeAllObjects(); failures.removeAll(); recent.removeAll()
    }

    private func remember(_ url: URL, store: () -> Void) {
        store()
        recent.removeAll { $0 == url }
        recent.append(url)
        while recent.count > Self.capacity {
            let old = recent.removeFirst()
            cards[old] = nil
            images.removeObject(forKey: old as NSURL)
        }
    }

    nonisolated private static func request(_ url: URL, accept: String) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
        request.httpMethod = "GET"
        request.httpShouldHandleCookies = false
        request.setValue(accept, forHTTPHeaderField: "Accept")
        return request
    }

    public nonisolated static func loadCard(_ url: URL, loader: Loader) async -> ClipboardLinkCard? {
        guard let (data, response) = try? await loader(request(url, accept: "text/html,application/xhtml+xml;q=0.9"), pageByteLimit),
              let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return nil }
        let type = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        guard type.isEmpty || type.contains("html") else { return nil }
        let card = ClipboardLinkMetadataParser.parse(html: decode(data, contentType: type), baseURL: http.url ?? url)
        return card.isEmpty ? nil : card
    }

    public nonisolated static func loadImage(_ url: URL, loader: Loader) async -> CGImage? {
        guard let (data, response) = try? await loader(request(url, accept: "image/*"), imageByteLimit),
              let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              !data.isEmpty, data.count < imageByteLimit, // 7.21: an empty 200 body logged ImageIO "0 bytes" errors
              (http.value(forHTTPHeaderField: "Content-Type") ?? "image/").lowercased().hasPrefix("image/"),
              let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: 480]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// The page's charset when it names one, else UTF-8 (lossy).
    public nonisolated static func decode(_ data: Data, contentType: String) -> String {
        if let range = contentType.range(of: "charset=") {
            let name = contentType[range.upperBound...].split(separator: ";").first.map(String.init)?
                .trimmingCharacters(in: CharacterSet(charactersIn: "\"' ")) ?? ""
            let encoding = CFStringConvertIANACharSetNameToEncoding(name as CFString)
            if encoding != kCFStringEncodingInvalidId,
               let text = String(data: data, encoding: String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(encoding))) {
                return text
            }
        }
        return String(decoding: data, as: UTF8.self)
    }

    /// An ephemeral session: no cookies, cache or stored credentials, short
    /// timeouts, and redirects only to links the policy accepts.
    public nonisolated static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 8
        configuration.timeoutIntervalForResource = 15
        configuration.httpMaximumConnectionsPerHost = 2
        configuration.waitsForConnectivity = false
        return URLSession(configuration: configuration, delegate: redirectGuard, delegateQueue: nil)
    }()
    private nonisolated static let redirectGuard = RedirectGuard()

    public nonisolated static func fetch(_ request: URLRequest, limit: Int) async throws -> (Data, URLResponse) {
        guard let host = request.url?.host else { throw URLError(.cannotConnectToHost) }
        // 7.27.1: getaddrinfo blocks; off the cooperative pool it was run on.
        let isPublic = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                continuation.resume(returning: ClipboardLinkPolicy.resolvesToPublicAddresses(host))
            }
        }
        guard isPublic else { throw URLError(.cannotConnectToHost) }
        // 7.27: chunks as they arrive (a delegate), not one await per byte —
        // two million suspensions for a 2 MB image.
        return try await BoundedFetch(limit: limit).run(request, on: session)
    }

    /// Collects a response body up to `limit` bytes and then stops the transfer.
    private final class BoundedFetch: NSObject, URLSessionDataDelegate, @unchecked Sendable {
        private let limit: Int
        private let lock = NSLock()
        private var data = Data()
        private var response: URLResponse?
        private var continuation: CheckedContinuation<(Data, URLResponse), Error>?
        private var task: URLSessionDataTask?

        init(limit: Int) { self.limit = max(1, limit) }

        func run(_ request: URLRequest, on session: URLSession) async throws -> (Data, URLResponse) {
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<(Data, URLResponse), Error>) in
                    let task = session.dataTask(with: request)
                    task.delegate = self
                    lock.lock(); self.continuation = continuation; self.task = task; lock.unlock()
                    task.resume()
                }
            } onCancel: {
                lock.lock(); let task = self.task; lock.unlock()
                task?.cancel()
            }
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
            lock.lock(); self.response = response; lock.unlock()
            completionHandler(.allow)
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive chunk: Data) {
            lock.lock()
            let room = limit - data.count
            if room > 0 { data.append(chunk.prefix(room)) }
            let full = data.count >= limit
            let continuation = full ? self.continuation : nil
            if full { self.continuation = nil }
            let result = (data, response)
            lock.unlock()
            guard full else { return }
            // At the limit: answer with what arrived and stop the transfer.
            dataTask.cancel()
            if let continuation, let response = result.1 { continuation.resume(returning: (result.0, response)) }
            else { continuation?.resume(throwing: URLError(.badServerResponse)) }
        }

        // 7.27.1: answered here as well, so the redirect and login checks do
        // not depend on URLSession falling back from the task's delegate to
        // the session's (it does on macOS 27, checked with a 302 to loopback,
        // but this task delegate would otherwise be one method away from
        // silently replacing them).
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            ClipboardLinkMetadataStore.redirectGuard.urlSession(session, task: task, willPerformHTTPRedirection: response,
                                                                newRequest: request, completionHandler: completionHandler)
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
            ClipboardLinkMetadataStore.redirectGuard.urlSession(session, task: task, didReceive: challenge,
                                                                completionHandler: completionHandler)
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            lock.lock()
            let continuation = self.continuation
            self.continuation = nil
            let result = (data, response)
            lock.unlock()
            guard let continuation else { return }
            if let error { continuation.resume(throwing: error) }
            else if let response = result.1 { continuation.resume(returning: (result.0, response)) }
            else { continuation.resume(throwing: URLError(.badServerResponse)) }
        }
    }

    private final class RedirectGuard: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            guard let url = request.url, ClipboardLinkPolicy.fetchableURL(url.absoluteString) != nil,
                  let host = url.host, ClipboardLinkPolicy.resolvesToPublicAddresses(host) else { // 7.27: redirects too
                completionHandler(nil)
                return
            }
            var next = request
            next.httpShouldHandleCookies = false
            completionHandler(next)
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
            // Server trust is checked as usual; nothing ever answers a login prompt.
            if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust {
                completionHandler(.performDefaultHandling, nil)
            } else {
                completionHandler(.cancelAuthenticationChallenge, nil)
            }
        }
    }
}
