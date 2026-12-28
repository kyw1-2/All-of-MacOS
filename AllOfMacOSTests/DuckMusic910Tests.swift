import XCTest
@testable import AllOfMacOS

final class DuckMusic910Tests: XCTestCase {
    func testUserSilenceIsNeverRounding() {
        let owed = DuckMusic.Owed(before: 80, lowered: 2)
        XCTAssertFalse(owed.isUntouched(0))
        XCTAssertTrue(owed.isUntouched(2))
        let silent = DuckMusic.Owed(before: 80, lowered: 0)
        XCTAssertTrue(silent.isUntouched(0))
        XCTAssertFalse(silent.isUntouched(1))
    }
}
