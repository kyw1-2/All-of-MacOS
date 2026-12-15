import CFNetwork
import Foundation
import XCTest
@testable import AOMCore

final class RemoteHTTPPolicyTests: XCTestCase {
    func testWebDAVHttpNonLoopbackRejected() throws {
        let address = "http://dav.example.invalid/remote.php/dav/files/user/"
        let profile = RemoteConnection(name: "fixture", kind: .webdav, address: address, user: "fixture")
        XCTAssertThrowsError(try RemoteClients.make(profile)) { error in
            guard let remoteError = error as? RemoteError, case .insecureTransport = remoteError else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
        // Factory validation is not the last line of defense: direct value
        // construction also fails before forming an Authorization header.
        let client = WebDAVClient(base: try XCTUnwrap(URL(string: address)), user: "fixture", password: "fixture-value")
        XCTAssertThrowsError(try client.request("PROPFIND", "/")) { error in
            guard let remoteError = error as? RemoteError, case .insecureTransport = remoteError else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testOnlyCanonicalNumericLoopbackHTTPIsAllowed() {
        for allowed in ["http://127.0.0.1:8080/dav/", "http://127.88.4.3/", "http://[::1]:9010/",
                        "http://[0:0:0:0:0:0:0:1]/", "HTTPS://dav.example.invalid:8443/"] {
            XCTAssertNoThrow(try RemoteHTTPPolicy.endpoint(allowed), allowed)
        }
        for denied in ["http://localhost/", "http://localhost.example.invalid/", "http://127.0.0.1.example.invalid/",
                       "http://192.0.2.44/", "http://127.1/", "http://127.00.0.1/", "http://[::]/",
                       "http://[::ffff:127.0.0.1]/", "http://[2001:db8::1]/", "http://127.0.0.1:0/",
                       "http://user@127.0.0.1/", "file:///tmp/folder/", "httpx://dav.example.invalid/",
                       "https://user:fixture@dav.example.invalid/", "https://dav.example.invalid/path?key=fixture",
                       "https://dav.example.invalid/path#fragment"] {
            XCTAssertThrowsError(try RemoteHTTPPolicy.endpoint(denied), denied)
        }
    }

    func testS3ChecksTransportBeforeSigningAndDoesNotShareCleartext() throws {
        let unsafe = "http://s3.example.invalid"
        let profile = RemoteConnection(name: "fixture", kind: .s3, address: unsafe, user: "fixture", bucket: "b")
        XCTAssertThrowsError(try RemoteClients.make(profile))
        let client = S3Client(endpoint: try XCTUnwrap(URL(string: unsafe)), bucket: "b", region: "us-east-1",
                              accessKey: "fixture", secretKey: "fixture-value")
        XCTAssertThrowsError(try client.signed("GET", key: "a"))
        XCTAssertNil(client.shareURL(path: "/a", seconds: 60))

        var request = URLRequest(url: try XCTUnwrap(URL(string: unsafe)))
        request.setValue("stale", forHTTPHeaderField: "Authorization")
        request.setValue("stale", forHTTPHeaderField: "x-amz-date")
        S3Signer.sign(&request, accessKey: "fixture", secretKey: "fixture-value", region: "us-east-1", date: .distantPast)
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
        XCTAssertNil(request.value(forHTTPHeaderField: "x-amz-date"))
        XCTAssertNil(request.value(forHTTPHeaderField: "x-amz-content-sha256"))

        let loopback = S3Client(endpoint: try XCTUnwrap(URL(string: "http://127.1.2.3:9000")), bucket: "b", region: "us-east-1",
                               accessKey: "fixture", secretKey: "fixture-value")
        XCTAssertNotNil(try loopback.signed("GET", key: "a", query: [("prefix", "a")])
            .value(forHTTPHeaderField: "Authorization"))
        XCTAssertNil(loopback.shareURL(path: "/a", seconds: 60))
    }

    func testAllRedirectsAreBoundToOriginalAuthorityAndProtocol() throws {
        let start = try XCTUnwrap(URL(string: "https://dav.example.invalid/files"))
        var original = URLRequest(url: start)
        original.httpMethod = "PROPFIND"
        original.httpBody = Data("fixture".utf8)
        original.setValue("Basic fixture", forHTTPHeaderField: "Authorization")

        func proposed(_ raw: String, method: String = "PROPFIND") throws -> URLRequest {
            var request = URLRequest(url: try XCTUnwrap(URL(string: raw)))
            request.httpMethod = method
            return request
        }

        let same = try proposed("https://dav.example.invalid:443/files/")
        let accepted = RemoteHTTPPolicy.redirect(same, original: original, responseURL: start, kind: .webdav)
        XCTAssertEqual(accepted?.url, same.url)
        XCTAssertEqual(accepted?.httpBody, original.httpBody)
        XCTAssertEqual(accepted?.value(forHTTPHeaderField: "Authorization"), "Basic fixture")
        XCTAssertNil(RemoteHTTPPolicy.redirect(same, original: original, responseURL: start, kind: .s3))
        XCTAssertNil(RemoteHTTPPolicy.redirect(same, original: original, responseURL: nil, kind: .webdav))
        XCTAssertNil(RemoteHTTPPolicy.redirect(same, original: nil, responseURL: start, kind: .webdav))
        for raw in ["http://dav.example.invalid/files/", "http://127.0.0.1/files/", "https://other.example.invalid/files/",
                    "https://dav.example.invalid:444/files/", "https://extra@dav.example.invalid/files/"] {
            XCTAssertNil(RemoteHTTPPolicy.redirect(try proposed(raw), original: original, responseURL: start, kind: .webdav), raw)
        }
        let rewrite = try proposed("https://dav.example.invalid/files/", method: "GET")
        XCTAssertNil(RemoteHTTPPolicy.redirect(rewrite, original: original, responseURL: start, kind: .webdav))
        original.httpMethod = "PUT"
        let mutation = try proposed("https://dav.example.invalid/files/", method: "PUT")
        XCTAssertNil(RemoteHTTPPolicy.redirect(mutation, original: original, responseURL: start, kind: .webdav))
    }

    func testLoopbackSessionDisablesProxyAndImplicitCredentialStorage() {
        let loopback = RemoteHTTPPolicy.configuration(literalLoopback: true)
        for key in [kCFNetworkProxiesHTTPEnable, kCFNetworkProxiesHTTPSEnable, kCFNetworkProxiesSOCKSEnable,
                    kCFNetworkProxiesProxyAutoConfigEnable, kCFNetworkProxiesProxyAutoDiscoveryEnable] {
            XCTAssertEqual(loopback.connectionProxyDictionary?[key as String] as? Int, 0)
        }
        for configuration in [loopback, RemoteHTTPPolicy.configuration(literalLoopback: false)] {
            XCTAssertNil(configuration.urlCredentialStorage)
            XCTAssertNil(configuration.httpCookieStorage)
            XCTAssertFalse(configuration.httpShouldSetCookies)
        }
    }
}
