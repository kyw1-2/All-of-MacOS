import Foundation
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

@MainActor
final class FileReturnLookupTests: XCTestCase {
    private struct Record: Codable {
        let identity: String
        var data = Data(repeating: 0, count: 512)
        let path: String
    }

    private final class Alerts: FileReturnAlerts {
        func install(_ handler: @escaping (UUID, Int, Bool) -> Bool) {}
        func permitted(ask: Bool) async -> Bool { false }
        func pending() async -> [UUID: Int] { [:] }
        func put(_ item: FileReturn) async throws {}
        func remove(_ id: UUID) {}
    }

    private func make(_ records: [Record]) throws -> FileReturnStore {
        let rows = try records.enumerated().map { i, record in
            FileReturn(name: "Sample", bookmark: try PropertyListEncoder().encode(record),
                       due: Date(timeIntervalSinceReferenceDate: Double(i)))
        }
        let files = FileReturnFiles(identity: { $0.lastPathComponent })
        return FileReturnStore(items: rows, alerts: Alerts(), files: files, now: Date.init, save: { _ in })
    }

    private func file(_ i: Int) -> URL { URL(fileURLWithPath: "/synthetic/sample\(i)", isDirectory: false) }

    func testLookupKeepsPriorityAndInvalidatesBothIndexes() async throws {
        let url = file(1), place = FileReturnFiles.place(url)
        let records = [Record(identity: "different", path: place), Record(identity: "sample1", path: "/old"),
                       Record(identity: "sample1", path: "/new"), Record(identity: "another", path: place)]
        let store = try make(records)
        let ids = store.items.map(\.id)
        for i in [1, 2, 0, 3] {
            XCTAssertEqual(store.existing(for: url)?.id, ids[i])
            store.finish(ids[i])
        }
        XCTAssertNil(store.existing(for: url))
        let large = try make((0..<1030).map { Record(identity: "sample\($0)", path: "/old") })
        XCTAssertEqual(large.existing(for: file(1028))?.id, large.items[1028].id)
        XCTAssertEqual(large.existing(for: file(1026))?.id, large.items[1026].id)
        XCTAssertNil(large.existing(for: file(9999)))
    }

    func testMenuLookupCost() async throws {
        let records = (0..<128).map { Record(identity: "sample\($0)", path: "/old/\($0)") }
        let store = try make(records)
        let files = FileReturnFiles(identity: { $0.lastPathComponent })
        let queries = [1, 101, 51, 200, 100, 34, 109, 155].map(file)
        let rows = store.items
        func previous(_ url: URL, _ rows: [FileReturn]) -> UUID? {
            guard let key = files.identity(url) else { return nil }
            let path = FileReturnFiles.place(url)
            return (rows.first { files.key($0.bookmark) == key } ?? rows.first { files.path($0.bookmark) == path })?.id
        }
        Speed99.compare("file-return-warm-128x8", before: { queries.map { previous($0, rows) } },
                        after: { queries.map { store.existing(for: $0)?.id } })
        Speed99.compare("file-return-cold-128x8", before: {
            let fresh = FileReturnStore(items: rows, alerts: Alerts(), files: files, now: Date.init, save: { _ in })
            return queries.map { previous($0, fresh.items) }
        }, after: {
            let fresh = FileReturnStore(items: rows, alerts: Alerts(), files: files, now: Date.init, save: { _ in })
            return queries.map { fresh.existing(for: $0)?.id }
        })
    }
}
