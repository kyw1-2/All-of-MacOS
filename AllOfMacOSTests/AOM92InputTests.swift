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
}
