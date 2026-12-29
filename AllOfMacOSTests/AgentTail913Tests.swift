import XCTest
@testable import AOMCore

final class AgentTail913Tests: XCTestCase {
    func testReplacementAtSamePathIsReadEvenWhenItIsTheSameSizeOrLarger() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        var tail = AgentRecordTail()
        for record in ["usage: A", "usage: B", "usage: C and more"] {
            try Data((record + "\n").utf8).write(to: file, options: .atomic)
            XCTAssertEqual(tail.lines(of: file.path, with: "usage"), [Data(record.utf8)])
            XCTAssertTrue(tail.lines(of: file.path, with: "usage").isEmpty)
        }
    }

    func testTailDoesNotPublishAFractionOfTheFirstLine() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let partial = String(repeating: "x", count: AgentRecordTail.first + 90) + "usage: partial\n"
        try Data((partial + "usage: whole\n").utf8).write(to: file)
        var tail = AgentRecordTail()
        let lines = tail.lines(of: file.path, with: "usage")
        XCTAssertEqual(lines.count, 1)
        XCTAssertEqual(lines.last, Data("usage: whole".utf8))
        let exact = "usage: aligned\n"
        let padding = String(repeating: "x", count: AgentRecordTail.first - exact.utf8.count - 1) + "\n"
        try Data(("older\n" + exact + padding).utf8).write(to: file, options: .atomic)
        XCTAssertEqual(tail.lines(of: file.path, with: "usage"), [Data("usage: aligned".utf8)])
    }
}
