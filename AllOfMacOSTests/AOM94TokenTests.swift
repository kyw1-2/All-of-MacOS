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
}
