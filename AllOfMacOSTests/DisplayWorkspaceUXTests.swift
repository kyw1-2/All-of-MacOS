import CoreFoundation
import CoreGraphics
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// Pure UI policy tests: no physical displays or screen capture are involved.
final class DisplayWorkspaceUXTests: XCTestCase {
    func testThePathFollowsHowCombinedBrightnessWrites() {
        XCTAssertEqual(DisplayBrightnessPath.resolve(builtIn: true, native: true, ddc: false), .backlight)
        XCTAssertEqual(DisplayBrightnessPath.resolve(builtIn: false, native: false, ddc: false), .software)
        XCTAssertEqual(DisplayBrightnessPath.resolve(builtIn: false, native: false, ddc: true), .combined)
        XCTAssertEqual(DisplayBrightnessPath.resolve(builtIn: false, native: true, ddc: true), .combined)
    }

    func testSoftwareDimmingCannotPromiseZeroOrInventNativeReadings() {
        XCTAssertEqual(DisplayBrightnessPath.software.percent(0), 10)
        XCTAssertEqual(DisplayBrightnessPath.software.percent(nil), 100)
        XCTAssertEqual(DisplayBrightnessPath.combined.percent(0), 0)
        XCTAssertEqual(DisplayBrightnessPath.backlight.percent(0.377), 38)
        XCTAssertEqual(DisplayBrightnessPath.backlight.percent(1.2), 100)
        XCTAssertNil(DisplayBrightnessPath.backlight.percent(nil))
        XCTAssertNil(DisplayBrightnessPath.combined.percent(.nan))
        XCTAssertNil(DisplayBrightnessPath.software.percent(.infinity))
    }

    private func display(_ id: UInt32, _ rect: CGRect, main: Bool = false, mirrored: Bool = false) -> DisplayWorkspaceScreen {
        let target = DisplayTarget(id: "test-\(id)", displayID: id, name: "Studio Display", isBuiltIn: false)
        return DisplayWorkspaceScreen(target: target, number: Int(id), bounds: rect, isMain: main, mirrored: mirrored)
    }

    func testMapUsesQuartzCoordinatesWithoutFlippingTopOrClippingNegativeOrigins() throws {
        let main = display(1, CGRect(x: 0, y: 0, width: 1400, height: 900), main: true)
        let portrait = display(2, CGRect(x: -900, y: -500, width: 900, height: 1400))
        let top = display(3, CGRect(x: 0, y: -900, width: 1400, height: 900))
        let size = CGSize(width: 500, height: 124)
        let frames = try XCTUnwrap(DisplayWorkspaceScreen.layout([main, portrait, top], in: size))
        XCTAssertEqual(frames.count, 3)
        XCTAssertLessThan(frames[1].maxX, frames[0].minX)
        XCTAssertLessThan(frames[2].maxY, frames[0].minY)
        XCTAssertEqual(frames[2].midX, frames[0].midX, accuracy: 0.001)
        XCTAssertEqual(frames[2].height, frames[0].height, accuracy: 0.001)
        XCTAssertGreaterThan(frames[1].height, frames[1].width)
        XCTAssertTrue(frames.allSatisfy { CGRect(origin: .zero, size: size).contains($0) })
        XCTAssertEqual(portrait.location(relativeTo: main), "left of main display")
        XCTAssertEqual(top.location(relativeTo: main), "above main display")
    }

    func testMapNeverOffersOverlappingOrUnusableTargets() {
        let bounds = CGRect(x: 0, y: 0, width: 1000, height: 700)
        let main = display(1, bounds, main: true, mirrored: true)
        let mirror = display(2, bounds, mirrored: true)
        let external = display(3, bounds.offsetBy(dx: 1000, dy: 0))
        let size = CGSize(width: 360, height: 124)
        XCTAssertNil(DisplayWorkspaceScreen.summary([]))
        XCTAssertEqual(DisplayWorkspaceScreen.summary([main]), "1 active, mirroring on")
        XCTAssertEqual(DisplayWorkspaceScreen.summary([external]), "1 active")
        XCTAssertEqual(DisplayWorkspaceScreen.summary([external, display(4, .zero)]), "2 active")
        XCTAssertEqual(main.location(relativeTo: main), "Main, mirroring")
        XCTAssertEqual(mirror.location(relativeTo: main), "Mirroring")
        XCTAssertNil(DisplayWorkspaceScreen.layout([main], in: size))
        XCTAssertNil(DisplayWorkspaceScreen.layout([main, mirror], in: size))
        XCTAssertNil(DisplayWorkspaceScreen.layout([main, display(4, .zero)], in: size))
        XCTAssertNil(DisplayWorkspaceScreen.layout([main, display(4, .infinite)], in: size))
        XCTAssertNil(DisplayWorkspaceScreen.layout([main, external], in: CGSize(width: 34, height: 28)))
        XCTAssertNotNil(DisplayWorkspaceScreen.layout([main, external], in: size))
    }

    func testAnEqualNumberOnANewBrightnessPathIsNotTheSameSetting() throws {
        let a = DisplayBrightnessReading(path: .combined, level: 65)
        let b = DisplayBrightnessReading(path: .software, level: 65)
        let notice = try XCTUnwrap(b.invalidation(since: a))
        XCTAssertTrue(notice.contains(a.path.label))
        XCTAssertTrue(notice.contains(b.path.label))
        XCTAssertNil(a.invalidation(since: a))
        XCTAssertNotNil(DisplayBrightnessReading(path: .combined, level: 66).invalidation(since: a))
        XCTAssertEqual(a.comparison(draft: 65), "65%")
        XCTAssertEqual(a.comparison(draft: 80), "Last known 65% → Draft 80%")
        let unavailable = DisplayBrightnessReading(path: .combined, level: nil)
        XCTAssertNil(unavailable.comparison(draft: 100))
        XCTAssertNotNil(unavailable.invalidation(since: a))
    }

    func testDiscoveryRechecksTheSameDDCPathAndOnlyInvalidatesChangedReadings() {
        let before = DisplayBrightnessReading(path: .combined, level: 41)
        let unchanged = DisplayBrightnessReading(path: .combined, level: 41)
        let refreshed = DisplayBrightnessReading(path: .combined, level: 56)
        XCTAssertTrue(before.needsDiscoveryRead(unchanged.path))
        XCTAssertTrue(before.needsDiscoveryRead(refreshed.path))
        XCTAssertNil(unchanged.invalidation(since: before))
        XCTAssertNotNil(refreshed.invalidation(since: before))
        XCTAssertEqual(refreshed.comparison(draft: 56), "56%")
        XCTAssertTrue(before.needsDiscoveryRead(.software))
        XCTAssertFalse(DisplayBrightnessReading(path: .software, level: 100).needsDiscoveryRead(.software))
        XCTAssertFalse(DisplayBrightnessReading(path: .backlight, level: 44).needsDiscoveryRead(.backlight))
    }

    /// No real bus: A completes immediately; B cannot finish until A's
    /// readiness callback has examined the otherwise-empty B cache.
    private final class TwoPortBus: MonitorBus {
        let releaseB = DispatchSemaphore(value: 0)
        let secondLevel: UInt16

        init(secondLevel: UInt16) { self.secondLevel = secondLevel }

        func ports(for ids: [CGDirectDisplayID]) -> [CGDirectDisplayID: CFTypeRef] {
            [1: NSNumber(value: 1), 2: NSNumber(value: 2)]
        }

        func probe(_ feature: MonitorVCP, on port: CFTypeRef) -> MonitorVCP.Reading? {
            guard feature == .brightness, let id = port as? NSNumber else { return nil }
            if id.intValue == 2 {
                guard releaseB.wait(timeout: .now() + 5) == .success else { return nil }
                return .init(current: secondLevel, maximum: 100)
            }
            return .init(current: 25, maximum: 100)
        }

        func send(_ packet: [UInt8], to port: CFTypeRef) -> Bool {
            XCTFail("Discovery must not write to either display")
            return false
        }
    }

    func testEndingBrightnessFollowingWithdrawsQueuedDDCAndItsCachedTarget() {
        let controls = MonitorControls(bus: TwoPortBus(secondLevel: 50))
        let cancelled = expectation(description: "automatic brightness cancelled without sending")
        controls.reset(displays: [1]) {
            let session = MonitorControls.BrightnessSession()
            XCTAssertTrue(controls.request(1, .brightness, 0.8, verifyOutput: nil, session: session) { result in
                XCTAssertEqual(result, .cancelled)
                cancelled.fulfill()
            })
            session.end()
            XCTAssertEqual(controls.level(1, .brightness), 0.25)
        }
        wait(for: [cancelled], timeout: 4)
    }

    func testAReadyDoesNotTurnPendingBIntoSoftwareOrDiscardItsDraft() {
        for level: UInt16 in [50, 70] {
            let bus = TwoPortBus(secondLevel: level)
            let controls = MonitorControls(bus: bus)
            let first = expectation(description: "A ready while B is pending")
            let second = expectation(description: "B ready at \(level)")
            let before = DisplayBrightnessReading(path: .combined, level: 55) // 50% hardware, 55% combined
            controls.reset(displays: [1, 2, 3]) {
                XCTAssertFalse(controls.discoveryPending(1))
                XCTAssertFalse(controls.discoveryPending(3), "An unmatched display has no probe to wait for")
                if controls.discoveryPending(2) {
                    XCTAssertNil(controls.level(2, .brightness))
                    XCTAssertEqual(before.comparison(draft: 84), "Last known 55% → Draft 84%")
                    first.fulfill()
                    bus.releaseB.signal()
                } else {
                    guard let raw = controls.level(2, .brightness) else {
                        XCTFail("B must have its own cached value before it is ready")
                        second.fulfill()
                        return
                    }
                    let combined = MonitorCombinedBrightness.slider(hardware: raw, gain: 1)
                    let after = DisplayBrightnessReading(path: .combined, level: before.path.percent(combined))
                    XCTAssertEqual(after.level, level == 50 ? 55 : 73)
                    XCTAssertEqual(after.invalidation(since: before) == nil, level == 50)
                    second.fulfill()
                }
            }
            wait(for: [first, second], timeout: 4, enforceOrder: true)
        }
    }

    func testDraftNoticeSurvivesReconnectAndRejectsOldRowsEvenWhenIDsAreReused() {
        var state = DisplayDraftState()
        state.reload(parametersChanged: true)
        XCTAssertFalse(state.cleared)
        let old = state.generation
        state.mark(10, edited: true, generation: old)
        state.mark(20, edited: true, generation: old)
        state.mark(10, edited: false, generation: old)
        XCTAssertTrue(state.hasEdits)
        state.reload(parametersChanged: true)
        state.reload(parametersChanged: true)
        XCTAssertTrue(state.cleared)
        XCTAssertFalse(state.hasEdits)
        state.mark(20, edited: true, generation: old)
        XCTAssertFalse(state.hasEdits)
        state.mark(20, edited: true, generation: state.generation)
        state.mark(20, edited: false, generation: old)
        XCTAssertTrue(state.hasEdits)
        state.reload(parametersChanged: false)
        XCTAssertFalse(state.cleared)
        XCTAssertFalse(state.hasEdits)
    }
}
