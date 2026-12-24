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

    // MARK: Uninstall

    /// macOS keeps an app from the App Store in its place; its data stays with it.
    func testAnAppThatCannotGoKeepsItsFiles() {
        let app = URL(fileURLWithPath: "/Applications/Fixture.app")
        let bundle = CleanupCandidate(url: app, size: 100, note: "App")
        let data = ["Containers/a", "Preferences/b"].map { CleanupCandidate(url: URL(fileURLWithPath: "/Fixture/Library/\($0)"), size: 10, note: "") }
        var asked: [[String]] = []
        func trash(refusing refused: Set<String>) -> ([CleanupCandidate]) -> CleanupTools.TrashOutcome {
            { items in
                asked.append(items.map(\.url.lastPathComponent))
                var outcome = CleanupTools.TrashOutcome()
                for item in items {
                    if refused.contains(item.id) { outcome.failures.append("\(item.url.lastPathComponent): no permission"); continue }
                    outcome.moved.append(item.url)
                    outcome.freed += item.size
                }
                return outcome
            }
        }
        // The app is checked first wherever it stands in the list.
        let kept = CleanupTools.moveToTrash(app: app, andItsFiles: data + [bundle], move: trash(refusing: [bundle.id]))
        XCTAssertEqual(asked, [["Fixture.app"]], "its data went to the Trash with the app still there")
        XCTAssertTrue(kept.moved.isEmpty)
        XCTAssertEqual(kept.failures.count, 2)
        asked = []
        let gone = CleanupTools.moveToTrash(app: app, andItsFiles: data + [bundle], move: trash(refusing: []))
        XCTAssertEqual(asked, [["Fixture.app"], ["a", "b"]])
        XCTAssertEqual(gone.moved.count, 3)
        XCTAssertEqual(gone.freed, 120)
        asked = []
        _ = CleanupTools.moveToTrash(app: app, andItsFiles: data, move: trash(refusing: []))
        XCTAssertEqual(asked, [["a", "b"]], "the data alone, when that is what was checked")
    }
}
