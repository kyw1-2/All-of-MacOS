import XCTest
@testable import AOMCore
@testable import AllOfMacOS

@MainActor
final class AOM916PersistenceTests: XCTestCase {
    private func folder() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }

    func testUnavailableLinkIsNotAnEmptyFirstRun() throws {
        let file = try folder().appendingPathComponent("history.json")
        XCTAssertNil(try AOMCheckedFile.readIfPresent(file))
        try FileManager.default.createSymbolicLink(atPath: file.path, withDestinationPath: "unavailable")
        XCTAssertThrowsError(try AOMCheckedFile.readIfPresent(file))
        let loaded = AOMCheckedFile.load(file, owner: "History") { $0 }
        XCTAssertEqual(loaded.problem("History")?.blocksSaving, true)
        XCTAssertTrue(AOMPathPolicy.isSymlink(file))
    }
}
