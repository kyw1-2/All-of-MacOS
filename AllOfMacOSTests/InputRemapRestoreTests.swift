import AOMCore
import XCTest
@testable import AllOfMacOS

final class InputRemapRestoreTests: XCTestCase {
    func testIdenticalExistingPairSurvivesRemappingAndQuit() {
        let escape = HIDKeyMapping.pair(0x39, 0x29)
        let hyper = HIDKeyMapping.pair(0x39, HIDKeyMapping.f18)
        let start = HIDKeyMapping.plan(current: [escape], previouslyOwned: [], displaced: [], desired: [escape])
        XCTAssertEqual(start.pairs, [escape])
        let off = HIDKeyMapping.plan(current: start.pairs, previouslyOwned: [escape], displaced: start.displaced, desired: [])
        XCTAssertEqual(off.pairs, [escape])

        let change = HIDKeyMapping.plan(current: start.pairs, previouslyOwned: [escape], displaced: start.displaced, desired: [hyper])
        let quit = HIDKeyMapping.plan(current: change.pairs, previouslyOwned: [hyper], displaced: change.displaced, desired: [])
        XCTAssertEqual(quit.pairs, [escape])
        XCTAssertTrue(quit.displaced.isEmpty)
    }
}
