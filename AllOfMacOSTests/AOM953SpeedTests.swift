import AppKit
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.5.3: what is asked for often costs little.
@MainActor
final class AOM953SpeedTests: XCTestCase {
    /// A figure beside the rings moves every two seconds; the rings don't.
    func testTheRingsAreDrawnOnceForAReading() throws {
        var asked = 0
        let icon = NSImage(size: NSSize(width: 512, height: 512), flipped: false) { frame in
            asked += 1
            NSColor.systemTeal.setFill()
            frame.fill()
            return true
        }
        let rings = [AgentRing(agent: .claude, percent: 40), AgentRing(agent: .codex, percent: nil)]
        let first = AOMAgentRings.flat(rings) { _ in icon }
        let drawn = asked
        XCTAssertGreaterThan(drawn, 0)
        XCTAssertTrue(AOMAgentRings.flat(rings) { _ in icon } === first)
        let canvas = NSImage(size: first.size)
        canvas.lockFocus()
        for _ in 0..<4 { first.draw(in: NSRect(origin: .zero, size: first.size)) }
        canvas.unlockFocus()
        XCTAssertEqual(asked, drawn, "the icon isn't scaled down again")

        XCTAssertEqual(first.size.width, AOMAgentRings.width(count: 2))
        XCTAssertFalse(first.isTemplate, "the icons keep their colours")
        XCTAssertEqual(first.representations.map(\.pixelsWide), [Int(first.size.width), Int(first.size.width) * 2])
        let pixels = try XCTUnwrap(first.representations.last as? NSBitmapImageRep)
        let middle = try XCTUnwrap(pixels.colorAt(x: pixels.pixelsHigh / 2, y: pixels.pixelsHigh / 2))
        XCTAssertGreaterThan(middle.alphaComponent, 0.9, "the icon is in the ring")
        XCTAssertLessThan(try XCTUnwrap(pixels.colorAt(x: 0, y: 0)).alphaComponent, 0.1, "nothing around it")

        XCTAssertFalse(AOMAgentRings.flat([AgentRing(agent: .claude, percent: 41)]) { _ in icon } === first, "another reading")
        XCTAssertFalse(AOMAgentRings.flat(rings) { _ in nil } === first, "an app that went away")
    }

    /// Two frames for the panel to go, and longer only for an app that isn't
    /// in front yet.
    func testAChosenRowWaitsForItsAppOnly() {
        func waits(inFrontAfter arrival: TimeInterval) -> TimeInterval {
            var waited = 0.0
            while let wait = AOMLauncherController.settleWait(isInFront: waited >= arrival, waited: waited) { waited += wait }
            return waited
        }
        XCTAssertEqual(waits(inFrontAfter: 0), 0.034, accuracy: 0.0001)
        XCTAssertEqual(waits(inFrontAfter: 0.04), 0.047, accuracy: 0.0001)
        XCTAssertEqual(waits(inFrontAfter: 5), 0.06, accuracy: 0.0001, "as long as every row waited before")
    }
}
