import CoreGraphics
import Foundation
import XCTest
@testable import AOMCore

/// Mock I2C acknowledgement and Get VCP independently. No screen or audio
/// device is probed or written when these tests run.
final class AudioDDCVolumeReadbackTests: XCTestCase {
    private final class VolumeBus: MonitorBus {
        enum Report { case target, unchanged, unavailable }
        let report: Report
        private let lock = NSLock()
        private var requested: UInt16?

        init(_ report: Report) { self.report = report }

        func ports(for ids: [CGDirectDisplayID]) -> [CGDirectDisplayID: CFTypeRef] { [1: NSNumber(value: 1)] }
        func probe(_ feature: MonitorVCP, on port: CFTypeRef) -> MonitorVCP.Reading? {
            guard feature == .volume else { return nil }
            return lock.withLock {
                guard let requested else { return .init(current: 25, maximum: 100) }
                switch report {
                case .target: return .init(current: requested, maximum: 100)
                case .unchanged: return .init(current: 25, maximum: 100)
                case .unavailable: return nil
                }
            }
        }
        func send(_ packet: [UInt8], to port: CFTypeRef) -> Bool {
            guard packet.count == 6, packet[2] == MonitorVCP.volume.rawValue else { return false }
            lock.withLock { requested = UInt16(packet[3]) << 8 | UInt16(packet[4]) }
            return true
        }
    }

    private func run(_ report: VolumeBus.Report, routed: Bool, expected: MonitorControls.WriteResult, level: Float) {
        let controls = MonitorControls(bus: VolumeBus(report))
        let ready = expectation(description: "Volume capability")
        controls.reset(displays: [1]) { ready.fulfill() }
        wait(for: [ready], timeout: 3)
        controls.bindOutput(device: 7, uid: "mock-output", display: 1)
        XCTAssertEqual(controls.outputLevel(device: 7, uid: "mock-output"), 0.25)

        let result = expectation(description: "Volume command completed")
        let verify: (() -> Bool)? = routed ? { true } : nil
        XCTAssertTrue(controls.request(1, .volume, 0.7, verifyOutput: verify) { actual in
            switch (actual, expected) {
            case (.applied, .applied), (.failed, .failed): break
            default: XCTFail("Unexpected DDC result: \(actual)")
            }
            XCTAssertEqual(controls.outputLevel(device: 7, uid: "mock-output"), level)
            result.fulfill()
        })
        wait(for: [result], timeout: 3)
    }

    func testReadableRoutedVolumeRequiresMatchingGetVCP() {
        run(.target, routed: true, expected: .applied, level: 0.7)
        run(.unchanged, routed: true, expected: .failed, level: 0.25)
        run(.unavailable, routed: true, expected: .failed, level: 0.25)
    }

    func testGenericMonitorControlRetainsItsAcknowledgementContract() {
        run(.unavailable, routed: false, expected: .applied, level: 0.7)
    }
}
