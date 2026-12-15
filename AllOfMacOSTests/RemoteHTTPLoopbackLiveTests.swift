import Foundation
import XCTest
@testable import AOMCore

/// Positive coverage for the actual SwiftPM transport on CI. The fixture
/// process supplies throwaway loopback ports; no user-selected URL is read.
final class RemoteHTTPLoopbackLiveTests: XCTestCase {
    func testWebDAVAndS3OverNumericLoopback() async throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["GITHUB_ACTIONS"] == "true" && env["AOM_TEST_REMOTE_LOOPBACK_V4"] != nil,
                          "Run through scripts/ci-remote-loopback.py on CI only.")
        let nonce = try XCTUnwrap(env["AOM_TEST_REMOTE_LOOPBACK_NONCE"])
        guard nonce.utf8.count == 16, nonce.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else {
            return XCTFail("Missing CI fixture identifier")
        }
        for (host, variable) in [("127.0.0.1", "AOM_TEST_REMOTE_LOOPBACK_V4"), ("[::1]", "AOM_TEST_REMOTE_LOOPBACK_V6")] {
            let port = try XCTUnwrap(env[variable].flatMap { UInt16($0) }.flatMap { $0 > 0 ? $0 : nil })
            let endpoint = try RemoteHTTPPolicy.endpoint("http://\(host):\(port)")
            let dav = WebDAVClient(base: endpoint.appendingPathComponent("dav").appendingPathComponent(nonce, isDirectory: true),
                                  user: "ci-fixture", password: "ci-fixture-value")
            let webdav = try await dav.listDirectory("/")
            XCTAssertTrue(webdav.complete, host)
            XCTAssertEqual(webdav.items.map(\.path), ["/smoke.txt"], host)
            XCTAssertEqual(webdav.items.first?.size, 5, host)

            let s3 = S3Client(endpoint: endpoint, bucket: "fixture-\(nonce)", region: "us-east-1",
                              accessKey: "ci-fixture-key", secretKey: "ci-fixture-value")
            let objects = try await s3.listDirectory("/")
            XCTAssertTrue(objects.complete, host)
            XCTAssertEqual(objects.items.map(\.path), ["/smoke.txt"], host)
            XCTAssertEqual(objects.items.first?.size, 5, host)
        }
    }
}
