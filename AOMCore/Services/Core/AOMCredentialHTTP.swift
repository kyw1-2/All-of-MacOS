import Foundation

/// The same unambiguous HTTPS (or numeric loopback HTTP) authority accepted
/// for AOM's file-service credentials. Paths do not extend a key to another
/// host, scheme or port. Loopback requests must not go via a system proxy.
public enum AOMCredentialHTTP {
    public static func origin(_ url: URL) -> String? {
        guard let authority = try? RemoteHTTPPolicy.origin(url) else { return nil }
        return "\(authority.scheme)://\(authority.host):\(authority.port)"
    }

    public static func configuration(literalLoopback: Bool) -> URLSessionConfiguration {
        RemoteHTTPPolicy.configuration(literalLoopback: literalLoopback)
    }
}
