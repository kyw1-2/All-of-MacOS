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
}
