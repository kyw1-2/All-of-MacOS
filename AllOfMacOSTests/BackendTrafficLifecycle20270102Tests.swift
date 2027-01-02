import AOMCore
import Combine
import Foundation
@testable import AllOfMacOS
import XCTest

@MainActor
final class BackendTrafficLifecycle20270102Tests: XCTestCase {
    private struct Activity {
        var calls = 0
        var active = 0
        var peak = 0
    }

    func testClosedAndReopenedViewDoesNotOverlapBlockingReadOrPublishOldRows() async {
        let session = NotificationCenter()
        let screen = AOMScreenUse(workspace: NotificationCenter(), session: session)
        let state = AOMLocked(Activity())
        let entered = expectation(description: "initial blocking read")
        let ready = expectation(description: "fresh pair published")
        let release = DispatchSemaphore(value: 0)
        let traffic = AppTraffic(reader: {
            let call = state.withValue { activity -> Int in
                activity.calls += 1
                activity.active += 1
                activity.peak = max(activity.peak, activity.active)
                return activity.calls
            }
            defer { state.withValue { $0.active -= 1 } }
            if call == 1 {
                entered.fulfill()
                _ = release.wait(timeout: .now() + 5)
                return AppTraffic.Reading(counters: [7: ("old", 1000, 1000)], time: Double(call))
            }
            return AppTraffic.Reading(counters: [8: ("new", Double(call * 1000), Double(call * 1000))], time: Double(call))
        })
        let observation = traffic.$hasRead.removeDuplicates().sink { if $0 { ready.fulfill() } }
        defer { observation.cancel(); traffic.stop() }
        traffic.start(following: screen)
        await fulfillment(of: [entered], timeout: 3)
        for _ in 0..<10 {
            session.post(name: Notification.Name("com.apple.screenIsLocked"), object: nil)
            session.post(name: Notification.Name("com.apple.screenIsUnlocked"), object: nil)
            traffic.refresh()
        }
        XCTAssertEqual(state.value.calls, 1)
        XCTAssertFalse(traffic.hasRead)
        release.signal()
        await fulfillment(of: [ready], timeout: 5)
        XCTAssertEqual(state.value.peak, 1)
        XCTAssertEqual(traffic.rows.map(\.pid), [8])
    }
}
