import AppKit
import XCTest
@testable import AllOfMacOS

final class HUDPresenterTimingTests: XCTestCase {
    @MainActor private final class Clock {
        var now: TimeInterval = 0
        var queued: [(deadline: TimeInterval, action: @MainActor () -> Void)] = []
        var cancellations = 0

        var timing: HUDExpiry.Timing {
            .init(now: { self.now }, schedule: { delay, action in
                self.queued.append((self.now + delay, action))
                return { self.cancellations += 1 }
            })
        }

        @discardableResult
        func deliver(at time: TimeInterval) -> Bool {
            now = time
            guard !queued.isEmpty else { return false }
            queued.removeFirst().action()
            return true
        }
    }

    @MainActor func testTenTicksShareOneTimerAndExpireAfterTheLastTick() async {
        let clock = Clock()
        let expiry = HUDExpiry(timing: clock.timing)
        var dismissCount = 0
        for tick in 0..<10 {
            clock.now = Double(tick) / 10
            expiry.refresh { dismissCount += 1 }
        }
        XCTAssertEqual(clock.queued.count, 1)
        XCTAssertEqual(clock.queued.first?.deadline, 1.2)
        XCTAssertTrue(clock.deliver(at: 1.2))
        XCTAssertEqual(dismissCount, 0)
        XCTAssertEqual(clock.queued.count, 1)
        XCTAssertEqual(clock.queued.first?.deadline ?? 0, 2.1, accuracy: 0.0001)
        XCTAssertTrue(clock.deliver(at: 2.101))
        XCTAssertEqual(dismissCount, 1)
        XCTAssertTrue(clock.queued.isEmpty)
    }

    @MainActor func testCancelledOldDeadlineCannotHideANewHUD() async {
        let clock = Clock()
        let expiry = HUDExpiry(timing: clock.timing)
        var received: [String] = []
        expiry.refresh { received.append("old") }
        expiry.cancel()
        XCTAssertEqual(clock.cancellations, 1)
        clock.now = 0.5
        expiry.refresh { received.append("new") }
        // Deliver the cancelled callback anyway, as if cancellation raced its delivery.
        XCTAssertTrue(clock.deliver(at: 1.2))
        XCTAssertEqual(received, [])
        XCTAssertTrue(clock.deliver(at: 1.701))
        XCTAssertEqual(received, ["new"])
    }

    func testAnchorUsesSafeAreaBelowMenuAndClampsOnSecondDisplay() throws {
        let screen = CGRect(x: -1000, y: 0, width: 1000, height: 700)
        let visible = CGRect(x: -1000, y: 38, width: 1000, height: 636)
        let usable = HUDAnchorLayout.usableFrame(screen: screen, visible: visible,
                                                insets: NSEdgeInsets(top: 34, left: 0, bottom: 0, right: 0))
        let item = CGRect(x: -50, y: 674, width: 20, height: 24)
        let frame = try XCTUnwrap(HUDAnchorLayout.frame(size: CGSize(width: 160, height: 36),
                                                       usable: usable, placement: .menuItem, statusItem: item))
        XCTAssertTrue(usable.contains(frame))
        XCTAssertLessThan(frame.maxY, item.minY)
        XCTAssertLessThan(frame.maxX, screen.maxX)
    }
}
