import Foundation
import XCTest
@testable import AOMCore

final class FileRankPrefixTests: XCTestCase {
    private func files(_ count: Int, dates: Int) -> [FilesRecentFile] {
        (0..<count).map { i in
            let name = (i * 379) % 197
            let stamp = Date(timeIntervalSince1970: Double((i * 541) % dates))
            return FilesRecentFile(url: URL(fileURLWithPath: "/fixture/\(i)/자료 \(name).pdf", isDirectory: false),
                                   added: stamp, size: Int64(i), isFolder: i.isMultiple(of: 3))
        }
    }

    private func hits(_ count: Int) -> [FileNameHit] {
        (0..<count).map { i in
            let folder = (i * 71) % 64
            return FileNameHit(path: "/folder\(folder)/문서 \(i * 101 % 217).txt",
                               isFolder: i.isMultiple(of: 3), rank: i % 6)
        }
    }

    private func previous(_ hits: [FileNameHit], _ limit: Int) -> [FileNameHit] {
        Array(hits.map { ($0, $0.path.utf8.count) }.sorted {
            ($0.0.rank, $0.1, $0.0.path) < ($1.0.rank, $1.1, $1.0.path)
        }.prefix(limit).map(\.0))
    }

    func testExactStablePrefix() {
        let input = files(1103, dates: 5)
        let mixed = hits(1103)
        let names = [FileNameHit(path: "/same", isFolder: true), FileNameHit(path: "/same", isFolder: false)]
        let all = names + mixed + names
        let expected = FilesRecentScanner.sorted(input)
        let ranked = previous(all, all.count)
        for limit in [0, 1, 2, 3, 12, 20, 100, 200, 275, 276, 1300] {
            XCTAssertEqual(FilesRecentScanner.newest(input, limit: limit), Array(expected.prefix(limit)))
            XCTAssertEqual(FileNameIndex.best(all, limit), Array(ranked.prefix(limit)))
        }
        let tied = files(512, dates: 1)
        XCTAssertEqual(FilesRecentScanner.newest(tied, limit: 20), Array(FilesRecentScanner.sorted(tied).prefix(20)))
        XCTAssertTrue(FilesRecentScanner.newest([], limit: 12).isEmpty)
    }

    func testFileRankingCost() {
        let many = hits(16000)
        Speed99.compare("file-hits-16000-200", before: { self.previous(many, 200) },
                       after: { FileNameIndex.best(many, 200) })
        for dates in [1, 12001] {
            let input = files(10000, dates: dates)
            Speed99.compare("recent-10000-12-dates\(dates)",
                            before: { Array(FilesRecentScanner.sorted(input).prefix(12)) },
                            after: { FilesRecentScanner.newest(input, limit: 12) })
        }
    }
}
