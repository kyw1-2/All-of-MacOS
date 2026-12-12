import CoreFoundation
import CoreGraphics
import XCTest
@testable import AOMCore

final class MonitorWriteCompletionTests: XCTestCase {
    /// Re-enter the public API during send, while the first write is in
    /// flight and the control lock is released. No timing assumptions.
    private final class Bus: MonitorBus {
        var onSend: (([UInt8]) -> Bool)?

        func ports(for ids: [CGDirectDisplayID]) -> [CGDirectDisplayID: CFTypeRef] {
            [1: NSNumber(value: 1)]
        }

        func probe(_ feature: MonitorVCP, on port: CFTypeRef) -> MonitorVCP.Reading? {
            feature == .volume ? .init(current: 10, maximum: 100) : nil
        }

        func send(_ packet: [UInt8], to port: CFTypeRef) -> Bool {
            onSend?(packet) ?? false
        }
    }

    func testSupersededWriteCompletesOnceEvenWhenSendFails() {
        for (firstSucceeds, secondSucceeds) in [(false, true), (true, true), (false, false)] {
            let bus = Bus()
            let controls = MonitorControls(bus: bus)
            let done = expectation(description: "Replacement completes after first result \(firstSucceeds)")
            let expected: MonitorControls.WriteResult = secondSucceeds ? .applied : .failed
            var events: [MonitorControls.WriteResult] = []
            var writes: [[UInt8]] = []
            bus.onSend = { [weak controls] packet in
                writes.append(packet)
                guard writes.count == 1 else { return secondSucceeds }
                let accepted = controls?.request(1, .volume, 0.8) { result in
                    XCTAssertTrue(Thread.isMainThread)
                    XCTAssertEqual(result, expected)
                    events.append(result)
                    done.fulfill()
                }
                XCTAssertEqual(accepted, true)
                return firstSucceeds
            }
            controls.reset(displays: [1]) {
                XCTAssertTrue(controls.request(1, .volume, 0.3) { result in
                    XCTAssertTrue(Thread.isMainThread)
                    XCTAssertEqual(result, .cancelled)
                    events.append(result)
                })
            }
            // A's cancellation (and, before the fix, erroneous second
            // completion) is queued on main before B's serial send completes.
            wait(for: [done], timeout: 5)
            XCTAssertEqual(events, [.cancelled, expected])
            XCTAssertEqual(writes, [MonitorVCP.volume.request(value: 30), MonitorVCP.volume.request(value: 80)])
            XCTAssertEqual(controls.rawValue(1, .volume), secondSucceeds ? 80 : 10)
        }
    }
}
