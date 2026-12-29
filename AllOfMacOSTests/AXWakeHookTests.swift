import AOMCore
import XCTest

final class AXWakeHookTests: XCTestCase {
    func testInFlightHookKeepsItsSnapshotAfterReplacement() {
        let original = AOMAX.willAsk
        defer { AOMAX.willAsk = original }
        let events = AOMLocked<[String]>([])
        AOMAX.willAsk = { _ in
            // Replacing the hook here must not deadlock.
            AOMAX.willAsk = { _ in events.withValue { $0.append("new") } }
            events.withValue { $0.append("old") }
        }
        let inFlight = AOMAX.willAsk
        inFlight(getpid())
        _ = AOMAX.app(getpid()) // creates the AX object but does not message it
        XCTAssertEqual(events.value, ["old", "new"])
    }
}
