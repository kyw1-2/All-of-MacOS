import AOMMenuBarNative
import CFNetwork
import Foundation

/// A URLSession hostname preflight alone cannot constrain which destination
/// the later connect uses. Pass the hostname and its public numeric pins to
/// the system HTTP client separately, and check its socket before connect.
enum ClipboardLinkTransport {
    struct Hop {
        let url: URL
        let host: String
        let port: Int
        let addresses: [String]

        init?(url: URL, direct: (URL) -> Bool = { _ in true },
              resolve: (String) -> [String]? = ClipboardLinkPolicy.publicAddresses) {
            // The package's ATS policy has no cleartext exception for public
            // origins. The native transport must enforce this explicitly.
            guard url.scheme?.lowercased() == "https",
                  ClipboardLinkPolicy.fetchableURL(url.absoluteString) != nil,
                  let host = url.host?.lowercased(), !host.isEmpty,
                  host.utf8.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 46 }) else { return nil }
            let port = url.port ?? 443
            guard (1...65_535).contains(port), direct(url),
                  let addresses = resolve(host), !addresses.isEmpty else { return nil }
            self.url = url
            self.host = host
            self.port = port
            self.addresses = addresses
        }

        /// Called by CURLOPT_OPENSOCKETFUNCTION, not after a request has been sent.
        func permits(_ numericPeer: String, port: Int) -> Bool {
            self.port == port && addresses.contains(numericPeer)
        }
    }

    /// Two concurrent transfers across the whole feature, including blocking
    /// resolution, rather than one queue or process per card.
    private static let queue: OperationQueue = {
        let q = OperationQueue()
        q.name = "com.kyw.allofmacos.link-metadata"
        q.qualityOfService = .utility
        q.maxConcurrentOperationCount = 2
        return q
    }()

    /// A proxy (or a PAC script) can resolve its own remote target. Don't
    /// bypass a configured proxy, or silently give it an unrestricted GET:
    /// on a route that needs one the optional preview simply isn't loaded.
    private static func isDirectRoute(to url: URL) -> Bool {
        guard let settings = CFNetworkCopySystemProxySettings()?.takeRetainedValue(),
              let proxy = (CFNetworkCopyProxiesForURL(url as CFURL, settings).takeRetainedValue()
                as? [[String: Any]])?.first else { return false }
        return (proxy[kCFProxyTypeKey as String] as? String) == (kCFProxyTypeNone as String)
    }

    static func fetch(_ request: URLRequest, limit: Int) async throws -> (Data, URLResponse) {
        guard let start = request.url, (request.httpMethod ?? "GET") == "GET", limit > 0,
              limit <= ClipboardLinkMetadataStore.imageByteLimit else { throw URLError(.badURL) }
        let accept = request.value(forHTTPHeaderField: "Accept") ?? "*/*"
        guard accept.utf8.count <= 256, accept.utf8.allSatisfy({ (32..<127).contains($0) }) else { throw URLError(.badURL) }
        let flag = AOMLocked(false)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                queue.addOperation {
                    do {
                        let deadline = ProcessInfo.processInfo.systemUptime + 15
                        var url = start
                        for count in 0...4 {
                            guard !flag.value else { throw CancellationError() }
                            guard let hop = Hop(url: url, direct: isDirectRoute(to:)) else { throw URLError(.cannotConnectToHost) }
                            let ms = min(15_000, Int((deadline - ProcessInfo.processInfo.systemUptime) * 1000))
                            guard ms > 0 else { throw URLError(.timedOut) }
                            guard let result = AOMLinkHTTP.read(url, host: hop.host, port: hop.port, addresses: hop.addresses,
                                                               accept: accept, limit: UInt32(limit), timeoutMS: ms,
                                                               permits: { hop.permits($0, port: $1) }, cancelled: { flag.value })
                            else { throw flag.value ? URLError(.cancelled) : URLError(.cannotConnectToHost) }
                            if [301, 302, 303, 307, 308].contains(result.status), let location = result.location {
                                guard count < 4, let next = URL(string: location, relativeTo: url)?.absoluteURL,
                                      ClipboardLinkPolicy.fetchableURL(next.absoluteString) != nil,
                                      next.scheme?.lowercased() == "https"
                                else { throw URLError(.redirectToNonExistentLocation) }
                                url = next
                                continue
                            }
                            let headers = result.contentType.map { ["Content-Type": $0] } ?? [:]
                            guard !flag.value, let response = HTTPURLResponse(url: url, statusCode: result.status,
                                                                             httpVersion: nil, headerFields: headers)
                            else { throw URLError(.badServerResponse) }
                            continuation.resume(returning: (result.body, response))
                            return
                        }
                        throw URLError(.httpTooManyRedirects)
                    } catch { continuation.resume(throwing: error) }
                }
            }
        } onCancel: {
            flag.withValue { $0 = true }
        }
    }
}
