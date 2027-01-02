import XCTest
import AOMCore

final class DownloadSource20270102Tests: XCTestCase {
    func testOnlyWebURLsAreOfferedAndCredentialsNeverReturned() {
        let rows = DownloadSource.candidates(from: [
            "Subject: Invoice", "sender@example.org", "file:///tmp/hidden", "javascript:alert(1)",
            "https://user:secret@example.org/a?token=abc#private", "https://example.org/plain",
            "https://example.org/%0Aevil", "https://example.org/a\\b", "https:///no-host"
        ])
        XCTAssertEqual(rows.map { $0.address.absoluteString }, ["https://example.org/a", "https://example.org/plain"])
        XCTAssertEqual(rows[0].withQuery?.absoluteString, "https://example.org/a?token=abc#private")
        XCTAssertTrue(rows[0].cleaned)
        XCTAssertNil(rows[1].withQuery)
        XCTAssertFalse(rows[1].cleaned)
    }

    func testFileVersionAndMetadataAreRevalidated() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("test.txt")
        try Data("fixture".utf8).write(to: file)
        let raw = try PropertyListSerialization.data(fromPropertyList: ["https://example.org/a?private=1", "sender@example.org"], format: .binary, options: 0)
        guard FolderRuleMetadata.setAttribute(FolderRuleMetadata.whereFromsAttribute, raw, at: file.path) else { throw XCTSkip("No extended attributes") }
        let snapshot = try DownloadSource.read(file)
        XCTAssertEqual(snapshot.candidates.map { $0.address.absoluteString }, ["https://example.org/a"])
        XCTAssertTrue(snapshot.stillMatches())
        let new = try PropertyListSerialization.data(fromPropertyList: ["https://example.org/b"], format: .binary, options: 0)
        XCTAssertTrue(FolderRuleMetadata.setAttribute(FolderRuleMetadata.whereFromsAttribute, new, at: file.path))
        XCTAssertFalse(snapshot.stillMatches())
        try FileManager.default.removeItem(at: file)
        try FileManager.default.createSymbolicLink(at: file, withDestinationURL: dir)
        XCTAssertThrowsError(try DownloadSource.read(file))
    }

    func testMalformedAndNonURLMetadataHaveNoCandidates() throws {
        let bytes = Data([0, 1, 2, 3])
        XCTAssertTrue(DownloadSource.candidates(from: FolderRuleMetadata.decodeWhereFroms(bytes)).isEmpty)
        XCTAssertTrue(DownloadSource.candidates(from: ["", "mailto:someone@example.org", "https://example.org/\u{202E}bad"]).isEmpty)
    }
}
