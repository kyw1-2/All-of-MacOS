import AOMCore
import XCTest

final class BackendRecentAgentFilesTests: XCTestCase {
    func testNewestHeapKeepsResultsAfterTheFormerFiveThousandCap() {
        var newest = AgentRecentFiles.Newest(limit: 3)
        let first = Date(timeIntervalSince1970: 1_000)
        // Deliberately insert out of descending order and include more than
        // the old walk cap. Result must be independent of enumeration order.
        for i in 0..<5_030 {
            let rank = (i * 7919) % 5030
            newest.add(.init(url: URL(fileURLWithPath: "/fake/\(rank).jsonl"),
                             date: first.addingTimeInterval(Double(rank))))
        }
        XCTAssertEqual(newest.sorted.map { $0.url.lastPathComponent }, ["5029.jsonl", "5028.jsonl", "5027.jsonl"])
    }

    func testTiesAndZeroLimitAreDeterministic() {
        let date = Date()
        var top = AgentRecentFiles.Newest(limit: 2), empty = AgentRecentFiles.Newest(limit: 0)
        for name in ["c", "a", "b"] {
            let item = AgentRecentFiles.Entry(url: URL(fileURLWithPath: "/fake/" + name), date: date)
            top.add(item)
            empty.add(item)
        }
        XCTAssertEqual(top.sorted.map { $0.url.lastPathComponent }, ["a", "b"])
        XCTAssertTrue(empty.sorted.isEmpty)
    }

    func testListingsSkipNonRecordsAndKeepOnlyNewestRegularFiles() throws {
        let fm = FileManager.default
        let home = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: home) }
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        func put(_ path: String, offset: TimeInterval) throws {
            let url = home.appendingPathComponent(path)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("{}".utf8).write(to: url)
            try fm.setAttributes([.modificationDate: date.addingTimeInterval(offset)], ofItemAtPath: url.path)
        }
        try put(".codex/sessions/2026/01/old.jsonl", offset: 1)
        try put(".codex/sessions/2025/01/resumed.jsonl", offset: 3)
        try put(".codex/sessions/2026/02/new.jsonl", offset: 2)
        try put("outside.jsonl", offset: 8)
        try fm.createSymbolicLink(at: home.appendingPathComponent(".codex/sessions/link.jsonl"),
                                  withDestinationURL: home.appendingPathComponent("outside.jsonl"))
        try fm.createDirectory(at: home.appendingPathComponent(".codex/sessions/folder.jsonl"), withIntermediateDirectories: true)
        let codex = AgentRecentFiles.listing(home: home, layout: .codex, limit: 2)
        XCTAssertTrue(codex.complete)
        XCTAssertEqual(codex.entries.map { $0.url.lastPathComponent }, ["resumed.jsonl", "new.jsonl"])
        try put(".claude/projects/p/a.jsonl", offset: 1)
        try put(".claude/projects/p/b.jsonl", offset: 2)
        try put(".claude/projects/p/memory/hidden.jsonl", offset: 3)
        try put(".claude/projects/root.jsonl", offset: 4)
        let claude = AgentRecentFiles.listing(home: home, layout: .claude, limit: 12)
        XCTAssertTrue(claude.complete)
        XCTAssertEqual(claude.entries.map { $0.url.lastPathComponent }, ["b.jsonl", "a.jsonl"])
        let expired = AgentRecentFiles.listing(home: home, layout: .claude, limit: 12, deadline: .distantPast)
        XCTAssertFalse(expired.complete)
        XCTAssertTrue(expired.entries.isEmpty)
        XCTAssertNil(expired.confirmedNewest, "a partial quota listing cannot prove freshness")
        XCTAssertEqual(codex.confirmedNewest, codex.entries)

        // ~/.codex kept elsewhere, as people with their settings in a repository do.
        let other = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: other, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: other) }
        for name in [".codex", ".claude"] {
            try fm.createSymbolicLink(at: other.appendingPathComponent(name), withDestinationURL: home.appendingPathComponent(name))
        }
        XCTAssertEqual(AgentRecentFiles.listing(home: other, layout: .codex, limit: 2).entries.map { $0.url.lastPathComponent }, ["resumed.jsonl", "new.jsonl"])
        XCTAssertEqual(AgentRecentFiles.listing(home: other, layout: .claude, limit: 12).entries.map { $0.url.lastPathComponent }, ["b.jsonl", "a.jsonl"])
    }
}
