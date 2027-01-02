import AOMCore
import Combine
import Foundation
@testable import AllOfMacOS
import XCTest

@MainActor
final class BackendPermissionDemand20270102Tests: XCTestCase {
    private struct Counts { var calls = 0; var active = 0; var peak = 0 }

    func testUnlockStartsAnIdlePermissionClockUsingThePublishedValue() async {
        let session = NotificationCenter()
        let screen = AOMScreenUse(workspace: NotificationCenter(), session: session, locked: true)
        let started = expectation(description: "permission read after unlock")
        let watch = AOMAccessWatch(screen: screen, interval: 30) {
            started.fulfill()
            return []
        }
        let follower = Task { await watch.follow() }
        await Task.yield()
        session.post(name: Notification.Name("com.apple.screenIsUnlocked"), object: nil)
        await fulfillment(of: [started], timeout: 3)
        follower.cancel()
        await follower.value
    }

    func testVisibilityChangesWaitForUninterruptiblePermissionRead() async {
        let session = NotificationCenter()
        let screen = AOMScreenUse(workspace: NotificationCenter(), session: session)
        let counts = AOMLocked(Counts())
        let entered = expectation(description: "old permission read")
        let updated = expectation(description: "new permission read published")
        let release = DispatchSemaphore(value: 0)
        let watch = AOMAccessWatch(screen: screen, interval: 30) {
            let call = counts.withValue { state -> Int in
                state.calls += 1
                state.active += 1
                state.peak = max(state.peak, state.active)
                return state.calls
            }
            defer { counts.withValue { $0.active -= 1 } }
            if call == 1 {
                entered.fulfill()
                _ = release.wait(timeout: .now() + 5)
                return [.init(permission: .accessibility, status: .denied)]
            }
            return [.init(permission: .accessibility, status: .granted)]
        }
        let observation = watch.$entries.sink {
            if $0.first?.status == .granted { updated.fulfill() }
        }
        let follower = Task { await watch.follow() }
        defer { observation.cancel(); follower.cancel() }
        await fulfillment(of: [entered], timeout: 3)
        for _ in 0..<12 {
            session.post(name: Notification.Name("com.apple.screenIsLocked"), object: nil)
            session.post(name: Notification.Name("com.apple.screenIsUnlocked"), object: nil)
        }
        XCTAssertEqual(counts.value.calls, 1)
        release.signal()
        await fulfillment(of: [updated], timeout: 5)
        XCTAssertEqual(counts.value.peak, 1)
        XCTAssertNil(watch.blocking)
        follower.cancel()
        await follower.value
    }
}
