import Foundation
import XCTest
@testable import AOMCore

final class ExcelCSVCopyTests: XCTestCase {
    private typealias CSV = ExcelCSVCopy
    private let bom = Data([0xef, 0xbb, 0xbf])
    private let korean = Data([0xc7, 0xd1, 0xb1, 0xdb]) // 한글, common to EUC-KR and CP949

    private func fixture() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: root) }
        return root
    }

    func testUTF8AndBOM() throws {
        let csv = Data("이름;메모\r\n가;\"a,b\n\"\"b\"\"\"\r\n\t;😃\n".utf8)
        XCTAssertEqual(try CSV.convert(csv), .converted(bom + csv, .utf8))
        XCTAssertEqual(try CSV.convert(bom + csv), .alreadyCompatible)
        XCTAssertEqual(try CSV.convert(Data("a,b".utf8)), .converted(bom + Data("a,b".utf8), .utf8))
        XCTAssertEqual(try CSV.convert((bom + csv).dropFirst(3)), .converted(bom + csv, .utf8))
    }

    func testKoreanAndExtendedHangul() throws {
        let rest = Data(",123\r\n".utf8)
        XCTAssertEqual(try CSV.convert(korean + rest), .converted(bom + Data("한글".utf8) + rest, .cp949))
        let extended = korean + Data([0x81, 0x41]) + rest
        XCTAssertEqual(try CSV.convert(extended), .converted(bom + Data("한글갂".utf8) + rest, .cp949))
    }

    func testUTF16BothOrdersWithAndWithoutMark() throws {
        let text = "이름\t값\r\nA\t🍐\n"
        for (mark, codec, encoding) in [(Data([0xff, 0xfe]), String.Encoding.utf16LittleEndian, CSV.Encoding.utf16LE),
                                         (Data([0xfe, 0xff]), .utf16BigEndian, .utf16BE)] {
            let data = try XCTUnwrap(text.data(using: codec))
            XCTAssertEqual(try CSV.convert(mark + data), .converted(bom + Data(text.utf8), encoding))
            XCTAssertEqual(try CSV.convert(data), .converted(bom + Data(text.utf8), encoding))
        }
    }

    func testUnknownOrBrokenDataDoesNotUseLossyFallback() {
        for data in [Data(), Data([0xff]), Data([0x61, 0x00, 0x62]), Data([0xa1, 0xa1]),
                     Data([0xff, 0xfe, 0x00, 0xd8]), Data([0xfe, 0xff, 0x00]), bom + Data([0xc0, 0xa0]),
                     Data([0xff, 0xfe, 0, 0, 0x31, 0, 0, 0])] {
            XCTAssertThrowsError(try CSV.convert(data)) { XCTAssertEqual($0 as? CSV.Failure, .unknownEncoding) }
        }
    }

    func testBlockBoundaries() throws {
        let block = CSV.blockBytes
        XCTAssertLessThanOrEqual(block, 1024 * 1024)
        for split in 1...3 {
            let data = Data(repeating: 65, count: block - split) + Data("🥦,2".utf8)
            XCTAssertEqual(try CSV.convert(data), .converted(bom + data, .utf8))
        }
        let prefix = Data(repeating: 65, count: block - 1)
        XCTAssertEqual(try CSV.convert(prefix + korean), .converted(bom + prefix + Data("한글".utf8), .cp949))
        let text = String(repeating: "a", count: block / 2 - 1) + "🌳,3"
        let little = try XCTUnwrap(text.data(using: .utf16LittleEndian))
        XCTAssertEqual(try CSV.convert(Data([0xff, 0xfe]) + little), .converted(bom + Data(text.utf8), .utf16LE))
    }

    func testFileStreamsToNewNameAndPreservesExistingFiles() async throws {
        let folder = try fixture(), url = folder.appendingPathComponent("명세.csv")
        let first = folder.appendingPathComponent("명세-Excel.csv")
        let prefix = Data(repeating: 65, count: 3 * CSV.blockBytes - 1)
        let source = prefix + korean
        try source.write(to: url)
        try Data("keep".utf8).write(to: first)
        let outcome = try await CSV.makeCopy(of: url)
        guard case .created(let copy, .cp949) = outcome else { return XCTFail() }
        XCTAssertEqual(copy.lastPathComponent, "명세-Excel 2.csv")
        XCTAssertEqual(try Data(contentsOf: copy), bom + prefix + Data("한글".utf8))
        XCTAssertEqual(try Data(contentsOf: url), source)
        XCTAssertEqual(try Data(contentsOf: first), Data("keep".utf8))
        let unchanged = try await CSV.makeCopy(of: copy)
        XCTAssertEqual(unchanged, .alreadyCompatible)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).count, 3)
    }

    func testWriteFailureAndExplicitDestination() async throws {
        let source = try fixture().appendingPathComponent("a.csv"), output = try fixture()
        try Data("a,b\n".utf8).write(to: source)
        do { _ = try await CSV.makeCopy(of: source, in: source); XCTFail() }
        catch { XCTAssertEqual(error as? CSV.Failure, .cannotWrite) }
        let outcome = try await CSV.makeCopy(of: source, in: output)
        XCTAssertEqual(outcome, .created(output.appendingPathComponent("a-Excel.csv"), .utf8))
    }

    func testRejectsSymlinkAndUncertainFileWithoutOutput() async throws {
        let folder = try fixture(), source = folder.appendingPathComponent("a.csv"), link = folder.appendingPathComponent("link.csv")
        try Data([0xff]).write(to: source)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: source)
        do { _ = try await CSV.makeCopy(of: link); XCTFail() }
        catch { XCTAssertEqual(error as? CSV.Failure, .unreadable) }
        do { _ = try await CSV.makeCopy(of: source); XCTFail() }
        catch { XCTAssertEqual(error as? CSV.Failure, .unknownEncoding) }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).count, 2)
    }

    func testMetadataOnlyLimitAndOfflineGate() throws {
        try CSV.checkSource(size: 200_000_000, ubiquitous: false, status: nil, flags: 0)
        XCTAssertThrowsError(try CSV.checkSource(size: 200_000_001, ubiquitous: false, status: nil, flags: 0)) {
            XCTAssertEqual($0 as? CSV.Failure, .tooLarge)
        }
        XCTAssertThrowsError(try CSV.checkSource(size: 0, ubiquitous: true, status: .notDownloaded, flags: 0)) {
            XCTAssertEqual($0 as? CSV.Failure, .onlineOnly)
        }
        XCTAssertThrowsError(try CSV.checkSource(size: 20, ubiquitous: false, status: nil, flags: 0x4000_0000)) {
            XCTAssertEqual($0 as? CSV.Failure, .onlineOnly)
        }
    }

    func testCancelledBeforeReading() async throws {
        let source = try fixture().appendingPathComponent("a.csv")
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await CSV.makeCopy(of: source)
        }
        do { _ = try await task.value; XCTFail() }
        catch { XCTAssertEqual(error as? CSV.Failure, .cancelled) }
    }
}
