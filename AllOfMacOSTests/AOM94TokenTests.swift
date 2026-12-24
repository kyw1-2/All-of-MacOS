import SwiftUI
import XCTest
@testable import AllOfMacOS

/// 9.4 (U18): sizes and states come from the tokens.
final class AOM94TokenTests: XCTestCase {
    func testRowsAreOneOfThreeHeights() {
        let heights = [true, false].flatMap { detail in [true, false].map { AOMSize.listRow(hasDetail: detail, compact: $0) } }
        XCTAssertEqual(Set(heights), [28, 36, 44])
        XCTAssertEqual([AOMSize.rowSingle, AOMSize.rowStandard, AOMSize.rowDouble, AOMSize.rowDetail, AOMSize.listRowDouble], [28, 36, 44, 44, 44])
        XCTAssertGreaterThanOrEqual(AOMSize.rowSingle, AOMIcon.hitArea)
    }

    func testKoreanIsOneStepLargerAtAGlance() {
        XCTAssertEqual(AOMFont.glance("회의 5분 전", AOMFont.callout, korean: AOMFont.body), AOMFont.body)
        XCTAssertEqual(AOMFont.glance("Meeting in 5", AOMFont.callout, korean: AOMFont.body), AOMFont.callout)
        XCTAssertEqual(AOMFont.glance("", AOMFont.callout, korean: AOMFont.body), AOMFont.callout)
    }

    /// What can't be used is dimmed the same everywhere.
    func testNoScreenDimsWithANumberOfItsOwn() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("AllOfMacOS/Views")
        let files = try XCTUnwrap(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil))
        var found: [String] = []
        for case let file as URL in files where file.pathExtension == "swift" {
            for line in try String(contentsOf: file, encoding: .utf8).split(separator: "\n")
            where line.contains(#/\.opacity\((action\.)?(isEnabled|isSelected|selected) \? 1 : 0?\.\d/#) {
                found.append("\(file.lastPathComponent): \(line.trimmingCharacters(in: .whitespaces))")
            }
        }
        XCTAssertEqual(found, [])
    }
}
