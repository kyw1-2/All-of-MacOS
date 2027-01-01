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
