import AOMCore
import Foundation

/// The key and its approved network origin live together in *one* Keychain
/// item. A defaults edit can change the requested URL, never the approval.
/// The leading non-UTF8 byte makes an older app refuse, rather than sending
/// this record as a legacy string. Untouched legacy strings still work for
/// the provider's built-in origin; a custom server requires saving the key.
struct AOMAICredential: Codable {
    private let key: String
    let origin: String

    private static let marker = Data([0xff, 65, 79, 77, 1])
    static let addressProblem = "Use an HTTPS address, or numeric loopback HTTP, for an API key."
    static let approvalProblem = "This key belongs to another address. In Settings › AI & Agents, check the address and save the API key again."

    init?(key: String, base: String) {
        guard !key.isEmpty, let url = URL(string: base), url.query == nil,
              let origin = AOMCredentialHTTP.origin(url) else { return nil }
        self.key = key
        self.origin = origin
    }

    func stored() throws -> Data { Self.marker + (try JSONEncoder().encode(self)) }

    static func read(_ data: Data, provider: AOMAIProvider) -> Self? {
        if data.starts(with: marker) {
            return try? JSONDecoder().decode(Self.self, from: Data(data.dropFirst(marker.count)))
        }
        guard let legacy = String(data: data, encoding: .utf8) else { return nil }
        return Self(key: legacy, base: provider.defaultBaseURL)
    }

    func value(for url: URL) throws -> String {
        guard let requested = AOMCredentialHTTP.origin(url) else { throw AOMAIError(message: Self.addressProblem) }
        guard requested == origin else { throw AOMAIError(message: Self.approvalProblem) }
        return key
    }
}

/// A server may move its endpoint on the same site. A request for a model,
/// its credential and its chat history are never replayed to another origin.
final class AOMAIRedirectGuard: NSObject, URLSessionTaskDelegate {
    static func permits(from original: URL?, to next: URL?) -> Bool {
        guard let original, let next else { return false }
        if let origin = AOMCredentialHTTP.origin(original) { return AOMCredentialHTTP.origin(next) == origin }
        // An unkeyed, plain-HTTP LAN service (e.g. Ollama) can answer directly
        // at its configured URL. Don't follow redirects with weaker identity.
        return false
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(Self.permits(from: task.originalRequest?.url, to: request.url) ? request : nil)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let server = challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust
        completionHandler(server ? .performDefaultHandling : .rejectProtectionSpace, nil)
    }
}
