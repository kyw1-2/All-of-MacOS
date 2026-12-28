import Foundation
import XCTest
@testable import AllOfMacOS

final class ClipBytes911Tests: XCTestCase {
    private func previousFold(_ text: String) -> [UInt8] {
        var bytes = Array(text.utf8)
        if bytes.allSatisfy({ $0 < 0x80 }) {
            for index in bytes.indices where bytes[index] >= 0x41 && bytes[index] <= 0x5A { bytes[index] |= 0x20 }
            return bytes
        }
        return Array(text.precomposedStringWithCompatibilityMapping
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
            .precomposedStringWithCanonicalMapping.utf8)
    }

    private func previous(_ parts: [String]) -> [UInt8] {
        var bytes: [UInt8] = []
        for part in parts { bytes += previousFold(part); bytes.append(0) }
        return bytes
    }

    func testByteIdentityAcrossBoundaries() {
        for length in 0...33 {
            let base = String(repeating: "Z", count: length)
            for suffix in ["", "A", "¼", "ẞ", "한글", "e\u{301}", "Ａ", "👩‍💻", "\0", "\r\n"] {
                let parts = [base + suffix, suffix + base, base + suffix + base, ""]
                XCTAssertEqual(ClipboardTextIndex.searchBytes(parts), previous(parts))
            }
        }
        let ascii = String(decoding: Array(UInt8(0)...UInt8(127)), as: UTF8.self)
        XCTAssertEqual(ClipboardTextIndex.folded(ascii), previousFold(ascii))
    }

    func testBuildAndStorage() {
        let inputs = (0..<512).map { i in
            ["Item \(i)", "Notes", String(repeating: "Example ABC 1234", count: 200 + (i % 128))]
        }
        let a = inputs.map(previous)
        let b = inputs.map(ClipboardTextIndex.searchBytes)
        XCTAssertTrue(a == b)
        print("PROBE clip-utf8-capacity-512 before=\(a.reduce(0) { $0 + $1.capacity }) after=\(b.reduce(0) { $0 + $1.capacity })")
        Speed99.compare("clip-index-512", before: { inputs.map(self.previous) },
                        after: { inputs.map(ClipboardTextIndex.searchBytes) })
    }
}
