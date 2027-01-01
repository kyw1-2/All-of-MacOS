import XCTest
@testable import AOMCore

final class AOM920ArchiveTests: XCTestCase {
    func testZip64LocatorAtSignedLimitThrows() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        var bytes = Data([0x50, 0x4b, 0x06, 0x07, 0, 0, 0, 0])
        bytes.append(contentsOf: [255, 255, 255, 255, 255, 255, 255, 127, 1, 0, 0, 0])
        bytes.append(contentsOf: [0x50, 0x4b, 0x05, 0x06])
        bytes.append(Data(count: 18))
        try bytes.write(to: url)
        XCTAssertThrowsError(try ZipArchive.entries(of: url))
    }
}

extension AOM920ArchiveTests {
    func testArchiveCannotReplaceAnExplicitInput() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("Report.zip")
        let bytes = Data([1, 2, 3])
        try bytes.write(to: url)
        XCTAssertThrowsError(try AOMArchive.create([url], format: .zip, to: url, over: AOMFileSlot(url)))
        XCTAssertEqual(try Data(contentsOf: url), bytes)
    }
}

extension AOM920ArchiveTests {
    func testCombiningMarkCannotConcealAPathSeparator() {
        let path = String(decoding: [46, 46, 47, 0xcc, 0x81, 120], as: UTF8.self)
        XCTAssertNil(AOMArchive.safeRelativePath(path))
        XCTAssertNil(ZipArchive.safeComponents(path))
        XCTAssertFalse(AOMArchive.linkStaysInside(path, from: []))
        XCTAssertFalse(AOMArchive.linkStaysInside("/\u{301}x", from: ["folder"]))
        XCTAssertEqual(ZipArchive.safeComponents("한/\u{301}x"), ["한", "\u{301}x"])
    }
}

extension AOM920ArchiveTests {
    func testRememberedArchiveFolderCannotBecomeALink() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        var known = Set<String>()
        let dir = try XCTUnwrap(AOMArchive.makeFolders(["docs"], in: root, mark: nil, known: &known))
        let other = root.appendingPathComponent("other")
        try fm.moveItem(at: dir, to: other)
        try fm.createSymbolicLink(at: dir, withDestinationURL: other)
        XCTAssertNil(AOMArchive.makeFolders(["docs", "sub"], in: root, mark: nil, known: &known))
        XCTAssertFalse(fm.fileExists(atPath: other.appendingPathComponent("sub").path))
    }

    func testCancelledExtractionKeepsAReplacementAtThePartialPath() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        let input = root.appendingPathComponent("input"), zip = root.appendingPathComponent("input.zip")
        let output = root.appendingPathComponent("out"), target = output.appendingPathComponent("input")
        try Data(repeating: 7, count: 4096).write(to: input)
        try AOMArchive.create([input], format: .zip, to: zip)
        var stopped = false
        let result = AOMArchive.unpack(zip, to: output, isCancelled: { stopped }) { _ in
            guard !stopped, fm.fileExists(atPath: target.path) else { return }
            do { try Data([9]).write(to: target, options: .atomic); stopped = true } catch { XCTFail(error.localizedDescription) }
        }
        XCTAssertEqual(result.problem, .cancelled)
        XCTAssertEqual(try Data(contentsOf: target), Data([9]))
    }
}

extension AOM920ArchiveTests {
    func testSelectiveZipNeverPublishesOrDeletesASubstitutedTemporary() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        let input = root.appendingPathComponent("input"), zip = root.appendingPathComponent("test.zip")
        try Data(repeating: 7, count: 4096).write(to: input)
        try AOMArchive.create([input], format: .zip, to: zip)
        let entries = try ZipArchive.entries(of: zip)
        let out = root.appendingPathComponent("out")
        try fm.createDirectory(at: out, withIntermediateDirectories: false)
        var replaced: URL?
        let result = ZipArchive.extract(entries, from: zip, into: out, report: { _ in
            guard replaced == nil else { return }
            do {
                let files = try fm.contentsOfDirectory(at: out, includingPropertiesForKeys: nil)
                if let partial = files.first(where: { $0.lastPathComponent.hasPrefix(".aom-unzip-") }) {
                    try Data([9]).write(to: partial, options: .atomic)
                    replaced = partial
                }
            } catch { XCTFail(error.localizedDescription) }
        })
        XCTAssertTrue(result.written.isEmpty)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(replaced)), Data([9]))
    }
}

extension AOM920ArchiveTests {
    func testCPIOBackfillCountsBytesAndProtectsAChangedPlaceholder() throws {
        var bytes = Data()
        func append(_ name: String, _ payload: [UInt8]) {
            let fields = [1, 0o100644, 0, 0, 2, 0, payload.count, 0, 0, 0, 0, name.utf8.count + 1, 0]
            bytes.append(contentsOf: "070701".utf8)
            for field in fields { bytes.append(contentsOf: String(format: "%08x", field).utf8) }
            bytes.append(contentsOf: name.utf8)
            bytes.append(0)
            while !bytes.count.isMultiple(of: 4) { bytes.append(0) }
            bytes.append(contentsOf: payload)
            while !bytes.count.isMultiple(of: 4) { bytes.append(0) }
        }
        append("first", [])
        append("second", [1, 2, 3, 4])
        append("TRAILER!!!", [])
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        let cpio = root.appendingPathComponent("links.cpio")
        try bytes.write(to: cpio)
        XCTAssertThrowsError(try AOMArchive.extract(cpio, to: root.appendingPathComponent("small"), freeSpace: { _ in 6 })) {
            XCTAssertEqual($0 as? AOMArchive.Failure, .noRoom("small"))
        }
        let out = root.appendingPathComponent("out")
        let first = out.appendingPathComponent("first")
        var changed = false
        let result = AOMArchive.unpack(cpio, to: out) { _ in
            guard !changed, fm.fileExists(atPath: first.path) else { return }
            do {
                try Data().write(to: first, options: .atomic)
                changed = true
            } catch { XCTFail(error.localizedDescription) }
        }
        XCTAssertTrue(changed)
        XCTAssertEqual(result.skipped.count, 1)
        XCTAssertEqual(try Data(contentsOf: first), Data())
        XCTAssertEqual(try Data(contentsOf: out.appendingPathComponent("second")), Data([1, 2, 3, 4]))
    }
}

extension AOM920ArchiveTests {
    func testCreatingAnArchiveDoesNotPublishAReplacedPartial() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        let input = root.appendingPathComponent("input"), output = root.appendingPathComponent("output.zip")
        try Data(repeating: 7, count: 4096).write(to: input)
        try Data([1]).write(to: output)
        var changed: URL?
        XCTAssertThrowsError(try AOMArchive.create([input], format: .zip, to: output, report: { _ in
            guard changed == nil else { return }
            do {
                let files = try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
                if let partial = files.first(where: { $0.pathExtension == "partial" }) {
                    try Data([9]).write(to: partial, options: .atomic)
                    changed = partial
                }
            } catch { XCTFail(error.localizedDescription) }
        }))
        XCTAssertEqual(try Data(contentsOf: output), Data([1]))
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(changed)), Data([9]))
    }
}

extension AOM920ArchiveTests {
    /// Downloads kept on another disk is often a link there.
    func testBothExtractorsUnpackIntoAChosenFolderThatIsALink() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let other = root.appendingPathComponent("other"), link = root.appendingPathComponent("out")
        try fm.createDirectory(at: other, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: link, withDestinationURL: other)
        let input = root.appendingPathComponent("input"), zip = root.appendingPathComponent("test.zip")
        try Data([1]).write(to: input)
        try AOMArchive.create([input], format: .zip, to: zip)
        XCTAssertEqual(ZipArchive.extract(try ZipArchive.entries(of: zip), from: zip, into: link).written.count, 1)
        try AOMArchive.extract(zip, to: link.appendingPathComponent("sub"))
        XCTAssertEqual(try Data(contentsOf: other.appendingPathComponent("input")), Data([1]))
        XCTAssertEqual(try Data(contentsOf: other.appendingPathComponent("sub/input")), Data([1]))
    }
}

extension AOM920ArchiveTests {
    func testZipProgressRefusesImpossibleLengthWithoutFreeSpaceEstimate() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let archive = root.appendingPathComponent("broken.zip")
        try Data([0x50, 0x4b]).write(to: archive)
        let entry = ZipArchive.Entry(id: 0, path: "bad", components: ["bad"], size: .max, compressedSize: 2,
                                     method: 8, crc: 0, localHeaderOffset: 0, isDirectory: false, modified: nil, unsupported: nil)
        let result = ZipArchive.extract([entry], from: archive, into: root, freeSpace: { _ in nil })
        XCTAssertNotNil(result.refusal)
        XCTAssertTrue(result.written.isEmpty)
    }
}
