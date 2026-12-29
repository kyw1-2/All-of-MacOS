import Darwin
import XCTest
@testable import AOMCore

/// All data are synthetic fixtures. No production key, Keychain or user history is opened.
final class ClipboardKeyFilePolicyTests: XCTestCase {
    private let data = Data(repeating: 0xA5, count: 32)

    private func withFixture(_ body: (URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true,
                                               attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }
        try body(root)
    }

    func testUnsafeKeyIsNotReadOrReplaced() throws {
        try withFixture { root in
            let key = root.appendingPathComponent("Keys").appendingPathComponent("key")
            XCTAssertNil(try ClipboardArchiveEncryption.readKeyFile(at: key))
            _ = try ClipboardArchiveEncryption.createKeyFile(at: key, data: data)
            XCTAssertEqual(chmod(key.path, 0o644), 0)
            XCTAssertThrowsError(try ClipboardArchiveEncryption.readKeyFile(at: key))
            XCTAssertThrowsError(try ClipboardArchiveEncryption.createKeyFile(at: key, data: Data(repeating: 0, count: 32)))
            XCTAssertEqual(try Data(contentsOf: key), data)
            XCTAssertEqual(chmod(key.path, 0o600), 0)
            XCTAssertEqual(chmod(key.deletingLastPathComponent().path, 0o755), 0)
            XCTAssertThrowsError(try ClipboardArchiveEncryption.readKeyFile(at: key))
        }
    }

    func testMissingLeafCanMigrateButNeitherLinkedFileNorLinkedDirectoryCan() throws {
        try withFixture { root in
            let folder = root.appendingPathComponent("Keys", isDirectory: true)
            let real = folder.appendingPathComponent("winner")
            _ = try ClipboardArchiveEncryption.createKeyFile(at: real, data: data)
            let link = folder.appendingPathComponent("link")
            let directoryLink = root.appendingPathComponent("linkedKeys", isDirectory: true)
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
            try FileManager.default.createSymbolicLink(at: directoryLink, withDestinationURL: folder)
            for invalid in [link, directoryLink.appendingPathComponent("winner")] {
                XCTAssertThrowsError(try ClipboardArchiveEncryption.readKeyFile(at: invalid))
                XCTAssertThrowsError(try ClipboardArchiveEncryption.createKeyFile(at: invalid, data: self.data))
            }
            try FileManager.default.removeItem(at: real)
            XCTAssertThrowsError(try ClipboardArchiveEncryption.readKeyFile(at: link), "a dangling link is not a missing key")
            XCTAssertNil(try ClipboardArchiveEncryption.readKeyFile(at: real))
        }
    }

    func testPortableExclusivePublicationKeepsAnExistingWinner() throws {
        try withFixture { root in
            let unsupported = ClipboardArchiveEncryption.ExclusiveNames(
                move: { _, _, _ in ENOTSUP }, link: { _, _, _ in ENOTSUP })
            let key = root.appendingPathComponent("key")
            XCTAssertEqual(try ClipboardArchiveEncryption.createKeyFile(at: key, data: data, names: unsupported), data)

            let linked = root.appendingPathComponent("linked")
            XCTAssertEqual(try ClipboardArchiveEncryption.createKeyFile(at: linked, data: data, names: .init(move: { _, _, _ in ENOTSUP })), data)
            XCTAssertEqual(try ClipboardArchiveEncryption.readKeyFile(at: linked), data)

            let winner = Data(repeating: 0x55, count: 32)
            let race = root.appendingPathComponent("race")
            let duringPublish = ClipboardArchiveEncryption.ExclusiveNames(move: { _, _, _ in
                XCTAssertTrue(FileManager.default.createFile(atPath: race.path, contents: winner, attributes: [.posixPermissions: 0o600]))
                return EINVAL
            }, link: { _, _, _ in ENOTSUP })
            XCTAssertEqual(try ClipboardArchiveEncryption.createKeyFile(at: race, data: data, names: duringPublish), winner)
            XCTAssertEqual(try ClipboardArchiveEncryption.readKeyFile(at: race), winner)
            XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: root.path)), ["key", "linked", "race"])
        }
    }

    func testSpecialFilesAndUnexpectedLengthsAreRefused() throws {
        try withFixture { root in
            let fifo = root.appendingPathComponent("not-a-key")
            XCTAssertEqual(mkfifo(fifo.path, 0o600), 0)
            XCTAssertThrowsError(try ClipboardArchiveEncryption.readKeyFile(at: fifo))
            let key = root.appendingPathComponent("key")
            try Data(repeating: 0, count: 33).write(to: key)
            XCTAssertEqual(chmod(key.path, 0o600), 0)
            XCTAssertThrowsError(try ClipboardArchiveEncryption.readKeyFile(at: key))
        }
    }
}
