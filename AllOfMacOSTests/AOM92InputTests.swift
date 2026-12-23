import AppKit
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.2 (re-review 07, 08): what drawings, mouse buttons and scrolling did
/// that their settings didn't say.
@MainActor
final class AOM92InputTests: XCTestCase {
    func testEveryStarterShapeIsRecognizedWhenItIsDrawnOnTheScreen() {
        let triggers = DrawingPatternLibrary.templates.map { template in
            var trigger = Trigger(name: template.name, input: .drawingPattern(template.name))
            trigger.drawingSamples = [template.samples]
            return trigger
        }
        for template in DrawingPatternLibrary.templates {
            // As the pointer draws it: the screen's y grows upwards.
            let stroke = template.samples.map { DrawingGestureMonitor.sample(at: CGPoint(x: 300 + $0.x * 240, y: 900 - $0.y * 240)) }
            XCTAssertEqual(DrawingRecognizer.bestMatch(stroke, among: triggers)?.name, template.name)
        }
    }

    func testMouseTimingCountsFromTheNextPress() throws {
        let suite = "AOM92Input-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let monitor = MouseButtonMonitor()
        monitor.timingDefaults = defaults
        monitor.globalEnabled = { true }
        monitor.frontmostBundleID = { nil }
        var fired = 0
        monitor.onFire = { _ in fired += 1 }
        defaults.set(200, forKey: TriggerTimingSettings.mouseDragThresholdKey)
        monitor.registerEntries([Trigger(name: "Drag", input: .mouse(MouseTriggerSpec(button: 3, kind: .dragLeft)))])
        func drag(_ distance: Double, at time: TimeInterval) {
            monitor.handle(MouseInputEvent(kind: .down, button: 3, x: 500, y: 100, time: time))
            monitor.handle(MouseInputEvent(kind: .dragged, button: 3, x: 500 - distance, y: 100, time: time + 0.1))
            monitor.handle(MouseInputEvent(kind: .up, button: 3, x: 500 - distance, y: 100, time: time + 0.2))
        }
        drag(100, at: 1)
        XCTAssertEqual(fired, 0)
        defaults.set(60, forKey: TriggerTimingSettings.mouseDragThresholdKey)
        drag(100, at: 5)
        XCTAssertEqual(fired, 1)
    }

    /// With no gesture to look for, a touch still ends as the tap it was, and
    /// one that begins to matter halfway is recognized from there.
    func testATouchWithNothingBoundIsOnlyCounted() {
        func fingers(_ count: Int, dx: Float = 0) -> [TouchPoint] {
            (0..<count).map { TouchPoint(id: $0, x: 0.3 + Float($0) * 0.1 + dx, y: 0.5, size: 0.5) }
        }
        func gestures(_ frames: [[TouchPoint]], pressed: Bool = false, enabled: (Int) -> Set<TrackpadGesture> = { _ in [] }) -> [TrackpadGesture] {
            var session = ContactGestureSession()
            return frames.enumerated().flatMap { index, points in
                session.update(points, timestamp: Double(index) * 0.01, pressed: pressed, enabled: enabled(index), restTime: 0.12,
                               minVelocity: { _ in 0 })
            }
        }
        let taps: [TrackpadGesture] = [.oneFingerTap, .twoFingerTap, .threeFingerTap, .fourFingerTap, .fiveFingerTap]
        for (index, tap) in taps.enumerated() {
            let touch = Array(repeating: fingers(index + 1), count: 8) + [[]]
            XCTAssertEqual(gestures(touch), [tap])
            XCTAssertEqual(gestures(touch, pressed: true), [], "a click isn't a tap")
        }
        XCTAssertEqual(gestures(Array(repeating: fingers(2), count: 60) + [[]]), [], "held too long")
        let slide = (0..<30).map { fingers(2, dx: Float($0) * 0.012) }
        XCTAssertEqual(gestures(slide + [[]]), [])
        XCTAssertEqual(gestures(slide + [[]]) { $0 < 5 ? [] : [.twoFingerSwipeRight] }, [.twoFingerSwipeRight])
        let rest = Array(repeating: fingers(2), count: 80) + [[]]
        XCTAssertEqual(gestures(rest) { $0 < 20 ? [] : [.twoFingerLongTouch] }, [.twoFingerLongTouch])
    }
}
