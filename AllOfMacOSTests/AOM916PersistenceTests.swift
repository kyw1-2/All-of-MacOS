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

    func testQuitKeepsDamagedRestHistoryAndClosesLegacyRest() throws {
        let root = try folder(), file = root.appendingPathComponent("rest.json")
        let broken = Data("{\"rests\":[".utf8)
        try broken.write(to: file)
        let logger = AOMRestLogger(url: file)
        logger.start()
        logger.stop()
        let kept = try XCTUnwrap(FileManager.default.contentsOfDirectory(atPath: root.path).first { $0.hasPrefix("rest.unreadable-") })
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent(kept)), broken)
        try Data(#"{"rests":[],"since":100}"#.utf8).write(to: file)
        let now = Date(timeIntervalSinceReferenceDate: 160)
        logger.start(now: now)
        logger.stop(now: now + 1)
        XCTAssertEqual(logger.log.rests, [DateInterval(start: now - 60, duration: 60)])
        XCTAssertEqual(try JSONDecoder().decode(AOMRestLog.self, from: Data(contentsOf: file)), logger.log)
    }
}
