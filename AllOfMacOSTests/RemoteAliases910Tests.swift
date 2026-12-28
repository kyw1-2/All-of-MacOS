import XCTest
import AOMCore

final class RemoteAliases910Tests: XCTestCase {
    // Frozen forward walk. The spellings of every parent matter.
    private func reference(_ paths: [String], caseSensitive: Bool) -> Set<String> {
        func prefixes(_ path: String) -> [String] {
            let bytes = path.utf8
            return bytes.indices.filter { bytes[$0] == 47 }.map { index in
                String(decoding: bytes[..<index], as: UTF8.self)
            } + [path]
        }
        let invariantLocale = Locale(identifier: "en_US_POSIX")
        func key(_ path: String) -> String {
            let nfc = path.precomposedStringWithCanonicalMapping
            return caseSensitive ? nfc : nfc.folding(options: [.caseInsensitive], locale: invariantLocale)
        }
        var spellings: [String: String] = [:]
        var collisions = Set<String>()
        for path in paths {
            for prefix in prefixes(path) {
                let coordinate = key(prefix)
                if let seen = spellings[coordinate] {
                    if !seen.utf8.elementsEqual(prefix.utf8) { collisions.insert(coordinate) }
                } else {
                    spellings[coordinate] = prefix
                }
            }
        }
        guard !collisions.isEmpty else { return [] }
        return Set(paths.filter { path in prefixes(path).contains { collisions.contains(key($0)) } })
    }
    func testIdenticalParentsAndDifferentWireSpellings() {
        let names = ["team/Résumé/a", "team/Re\u{301}sume\u{301}/b", "team/other/c",
                     "팀/사진/one", "팀/사진/one", "team/OTHER/sub/d", "team/other",
                     "x/\u{301}foo", "X/b", "team", "a/ß/b", "a/SS/c"]
        for sensitive in [false, true] {
            for i in names.indices {
                let order = Array(names[i...]) + Array(names[..<i])
                let expected = reference(order, caseSensitive: sensitive)
                let actual = RemoteSyncLocalRoot.ambiguousNames(order, caseSensitive: sensitive)
                XCTAssertEqual(actual, expected)
                XCTAssertEqual(Set(actual.map { Data($0.utf8) }), Set(expected.map { Data($0.utf8) }))
            }
        }
    }

    func testPreviewForTwoMatchingTrees() {
        let files = (0..<1500).map { "Projects/팀/Archive/2026/Design/Week-\($0 % 10)/Item-\($0).pdf" }
        let paths = files + Array(files.reversed())
        Speed99.compare("sync-parent-aliases-3000", before: {
            self.reference(paths, caseSensitive: false)
        }, after: {
            RemoteSyncLocalRoot.ambiguousNames(paths, caseSensitive: false)
        })
    }
}
