import Foundation
import AOMCore
import XCTest
@testable import AllOfMacOS

/// Bench-only branch. Fixture construction and equality checks are outside
/// each interval. No Finder access or system Trash; only inert local paths.
final class FilesShelfUndoBenchmarkTests: XCTestCase {
    private typealias Row = (index: Int, item: FilesShelfItem)

    @inline(never)
    private func run(indexed: Bool, rows: [Row], trashed: [FilesTransfer.Move], back: FilesTransfer,
                     key: (String) -> String) -> [Row] {
        if indexed {
            return FilesShelfPanelController.itemsToRestore(rows, trashed: trashed, putBack: back, pathKey: key)
        }
        // bb6bbb7c: the same key function is injected into both code paths.
        return rows.compactMap { row in
            let source = key(row.item.path)
            guard let move = trashed.first(where: { key($0.from.path) == source }) else { return row }
            if back.done.contains(where: { key($0.from.path) == key(move.to.path) }) { return row }
            guard FilesShelfPanelController.isStill(move) else { return nil }
            var updated = row.item
            updated.path = key(move.to.path)
            return (row.index, updated)
        }
    }

    private func compare(count: Int, received: Int, loops: Int, resolving: Bool, root: URL) throws {
        let source = root.appendingPathComponent("Received", isDirectory: true)
        let trash = root.appendingPathComponent("StandIn", isDirectory: true)
        let now = Date(timeIntervalSince1970: 1)
        var rows: [Row] = []
        var moves: [FilesTransfer.Move] = []
        for i in 0..<count {
            let from = source.appendingPathComponent(String(i), isDirectory: false)
            if i < received {
                if resolving { try Data([0]).write(to: from) }
                let to = trash.appendingPathComponent(String(i), isDirectory: false)
                moves.append(.init(from: from, to: to))
            }
            rows.append((i, FilesShelfItem(path: from.path, added: now, received: i < received)))
        }
        let back = FilesTransfer(done: moves.map { .init(from: $0.to, to: $0.from) })
        func path(_ raw: String) -> String { resolving ? FilesPath.key(raw) : raw }
        func validate(_ result: [Row]) {
            XCTAssertTrue(result.elementsEqual(rows) { $0.index == $1.index && $0.item == $1.item })
        }
        func warm(_ indexed: Bool) -> Int {
            var calls = 0
            let result = run(indexed: indexed, rows: rows, trashed: moves, back: back) {
                calls += 1
                return path($0)
            }
            validate(result)
            return calls
        }
        let oldCalls = warm(false)
        let newCalls = warm(true)
        XCTAssertEqual(oldCalls, count + (count - received) * received + 3 * (received * (received + 1) / 2))
        XCTAssertEqual(newCalls, count + 3 * received)
        var old: [UInt64] = [], current: [UInt64] = []
        for pair in 0..<20 {
            for indexed in (pair.isMultiple(of: 2) ? [false, true] : [true, false]) {
                autoreleasepool {
                    var results: [[Row]] = []
                    results.reserveCapacity(loops)
                    let start = DispatchTime.now().uptimeNanoseconds
                    for _ in 0..<loops {
                        results.append(run(indexed: indexed, rows: rows, trashed: moves, back: back, key: path))
                    }
                    let elapsed = DispatchTime.now().uptimeNanoseconds - start
                    results.forEach(validate)
                    if indexed { current.append(elapsed) } else { old.append(elapsed) }
                }
            }
        }
        let mode = resolving ? "resolved" : "lookup"
        print("SHELF_UNDO_AB_NANO n=\(count) r=\(received) loops=\(loops) mode=\(mode) oldCalls=\(oldCalls) newCalls=\(newCalls) old=\(old) new=\(current)")
    }

    func testSuccessfulUndoPathMembership() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Received"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("StandIn"), withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        // Successful rows: source paths exist and Trash destinations no longer do.
        // Membership-only tests never resolve or touch any additional fixtures.
        try compare(count: 1, received: 1, loops: 64, resolving: true, root: root)
        try compare(count: 16, received: 16, loops: 2, resolving: true, root: root)
        try compare(count: 384, received: 384, loops: 1, resolving: true, root: root)
        try compare(count: 1, received: 1, loops: 1_000, resolving: false, root: root)
        try compare(count: 1_000, received: 1_000, loops: 1, resolving: false, root: root)
        try compare(count: 10_000, received: 16, loops: 1, resolving: false, root: root)
        try compare(count: 50_000, received: 16, loops: 1, resolving: false, root: root)
    }
}
