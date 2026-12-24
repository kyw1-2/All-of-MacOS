import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.3.1, reader 23: the file tools, folders on a server and their sync, and
/// what is kept of each.
final class AOM931Read23Tests: XCTestCase {
    private func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("aom-read23-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    // MARK: What a server says

    /// A challenge that is cancelled ends the request as "cancelled".
    func testAServerThatWantsASignInGetsNoneAndIsHeard() {
        XCTAssertEqual(RemoteHTTPPolicy.answer(to: NSURLAuthenticationMethodServerTrust), .performDefaultHandling)
        for method in [NSURLAuthenticationMethodHTTPBasic, NSURLAuthenticationMethodHTTPDigest, NSURLAuthenticationMethodNTLM,
                       NSURLAuthenticationMethodNegotiate, NSURLAuthenticationMethodClientCertificate] {
            XCTAssertEqual(RemoteHTTPPolicy.answer(to: method), .rejectProtectionSpace, method)
        }
    }

    func testAServersPageIsNotItsReason() {
        func said(_ text: String) -> String { WebDAVParser.errorMessage(Data(text.utf8)) }
        XCTAssertEqual(said("<html><head><title>502 Bad Gateway</title></head><body>nginx</body></html>"), "")
        XCTAssertEqual(said("""
        <?xml version="1.0" encoding="utf-8"?>
        <d:error xmlns:d="DAV:" xmlns:s="http://sabredav.org/ns"><s:exception>Sabre\\DAV\\Exception</s:exception>
          <s:message>The quota
            is reached.</s:message></d:error>
        """), "The quota is reached")
        XCTAssertEqual(said("Out of space\r\n"), "Out of space")
        XCTAssertEqual(said(""), "")
        XCTAssertEqual(said(String(repeating: "a", count: 5_000)).count, 200)
    }

    // MARK: A folder on a server

    /// S3 says "deleted" to any key, so what a folder holds is looked at first.
    func testAnS3PageGivesTheObjectsThatStandForFoldersToo() {
        func page(_ keys: [String], encoded: Bool = false) -> Data {
            let contents = keys.map { "<Contents><Key>\($0)</Key><Size>0</Size></Contents>" }.joined()
            return Data(("<ListBucketResult>" + (encoded ? "<EncodingType>url</EncodingType>" : "") + contents
                + "<IsTruncated>false</IsTruncated></ListBucketResult>").utf8)
        }
        XCTAssertEqual(S3ListParser.keys(page(["photos/", "photos/sub/"])), ["photos/", "photos/sub/"])
        XCTAssertTrue(S3ListParser.listing(page(["photos/", "photos/sub/"])).listing.items.isEmpty, "a list of files shows neither")
        XCTAssertEqual(S3ListParser.keys(page(["my%20photos/"], encoded: true)), ["my photos/"])
        XCTAssertEqual(S3ListParser.keys(page([])), [])
        XCTAssertNil(S3ListParser.keys(Data("<html/>".utf8)))
    }

    func testSFTPSaysThatAFolderIsNotEmpty() {
        for reason in ["remote rmdir \"/a\": Failure", "Couldn't remove directory: Failure", "remote rmdir \"/a\": Directory not empty"] {
            XCTAssertTrue(SFTPClient.isFull(reason), reason)
        }
        XCTAssertFalse(SFTPClient.isFull("remote rmdir \"/not empty\": No such file or directory"))
        XCTAssertFalse(SFTPClient.isFull("The server doesn't allow this here."))
    }

    /// macOS's own sftp and its server, without a network between them.
    func testSFTPDeletesAnEmptyFolderAndNoOther() async throws {
        let program = "/usr/libexec/sftp-server"
        try XCTSkipUnless(FileManager.default.isExecutableFile(atPath: program))
        var client = SFTPClient(destination: "local", port: 0)
        client.program = program
        let photos = try folder().appendingPathComponent("My Photos", isDirectory: true), file = photos.appendingPathComponent("1.jpg")
        try FileManager.default.createDirectory(at: photos, withIntermediateDirectories: true)
        try Data("1".utf8).write(to: file)
        do {
            try await client.deleteFolder(photos.path)
            XCTFail("It holds a file.")
        } catch RemoteError.folderNotEmpty {} catch { XCTFail("\(error)") }
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        try await client.delete(file.path)
        try await client.deleteFolder(photos.path)
        XCTAssertFalse(FileManager.default.fileExists(atPath: photos.path))
    }
}
