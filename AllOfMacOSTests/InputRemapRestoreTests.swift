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

    func testQuitQueuesRestoreBehindUnfinishedFirstMapping() {
        let escape = HIDKeyMapping.pair(0x39, 0x29)
        let hyper = HIDKeyMapping.pair(0x39, HIDKeyMapping.f18)
        let owned = AOMLocked<[HIDMappingPair]>([]), displaced = AOMLocked<[HIDMappingPair]>([])
        let mapping = AOMLocked(HIDKeyMapping.json([escape]))
        let writing = DispatchSemaphore(value: 0), finish = DispatchSemaphore(value: 0)
        let service = InputRemapService(hidutil: { args in
            if args[1] == "--get" { return mapping.value }
            if args[2] == HIDKeyMapping.json([hyper]) {
                writing.signal()
                _ = finish.wait(timeout: .now() + 5)
            }
            mapping.value = args[2]
            return "ok"
        }, loadOwned: { owned.value }, saveOwned: { owned.value = $0 },
           loadDisplaced: { displaced.value }, saveDisplaced: { displaced.value = $0 })
        service.hand([hyper])
        XCTAssertEqual(writing.wait(timeout: .now() + 2), .success)
        XCTAssertFalse(service.giveBackOwnedMappings(timeout: 0), "not yet restored")
        finish.signal()
        let done = expectation(description: "restore finished")
        service.whenIdle { done.fulfill() }
        wait(for: [done], timeout: 3)
        XCTAssertEqual(mapping.value, HIDKeyMapping.json([escape]))
    }
}
