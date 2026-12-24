import AppKit
import PDFKit
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.3.1: System Tools' second part, read line by line.
@MainActor
final class AOM931Read04Tests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("AOM931Read04-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    // MARK: Folder Sizes

    /// "3 smaller items" has the address of the folder it is in.
    func testARowOfManySmallItemsIsNeverCollected() {
        let place = URL(fileURLWithPath: "/Users/x/Movies/Trip", isDirectory: true)
        let model = StorageMapModel(root: place)
        model.collect(StorageNode(name: "3 smaller items", url: place, kind: .smallerItems(3), size: 30))
        XCTAssertTrue(model.collected.isEmpty, "the whole folder went into the Collector")
        XCTAssertNotNil(model.collectorNote)
        XCTAssertNotNil(StorageMapModel.refusal(StorageNode(name: "Disk", url: place, kind: .otherVolume)))
        let film = StorageNode(name: "a.mov", url: place.appendingPathComponent("a.mov"), kind: .file, size: 1_000)
        XCTAssertNil(StorageMapModel.refusal(film))
        model.collect(film)
        XCTAssertEqual(model.collected.map(\.url.lastPathComponent), ["a.mov"])
    }

    /// Measured again, the map stays in the folder it showed, or the nearest one left.
    func testTheMapFindsItsFolderAgain() throws {
        let inner = folder.appendingPathComponent("A/B", isDirectory: true)
        try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: true)
        try Data(count: 100).write(to: inner.appendingPathComponent("file"))
        let root = try XCTUnwrap(StorageMap.scan(folder)).root
        XCTAssertEqual(StorageMapModel.folder(["A", "B"], in: root).name, "B")
        XCTAssertEqual(StorageMapModel.folder(["A", "Gone", "B"], in: root).name, "A")
        XCTAssertTrue(StorageMapModel.folder([], in: root) === root)
    }
}
