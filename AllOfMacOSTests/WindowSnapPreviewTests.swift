import AppKit
import XCTest
@testable import AllOfMacOS

final class WindowSnapPreviewTests: XCTestCase {
    func testPointerTooltipIsNotRepeatedInsideTheSameFrame() {
        let destination = CGRect(x: 0, y: 24, width: 640, height: 720)
        let inside = CGPoint(x: 160, y: 240)
        let outside = CGPoint(x: 900, y: 240)
        let place = SwishSnap.Place(.leftHalf)
        XCTAssertNil(SnapPreviewOverlay.destinationLabel(place: place, frame: destination, tooltipAt: inside, enabled: true))
        XCTAssertEqual(SnapPreviewOverlay.destinationLabel(place: place, frame: destination, tooltipAt: outside, enabled: true), "Left Half")
        XCTAssertNil(SnapPreviewOverlay.destinationLabel(place: place, frame: destination, tooltipAt: outside, enabled: false))
    }

    func testDoubleTapRestoreAndTinyDestinations() {
        let frame = CGRect(x: -1440, y: 0, width: 700, height: 480)
        XCTAssertEqual(SnapPreviewOverlay.destinationLabel(place: nil, frame: frame, tooltipAt: nil, enabled: true), "Restore")
        XCTAssertEqual(SnapPreviewOverlay.destinationLabel(place: .center, frame: frame, tooltipAt: nil, enabled: true), "Center")
        XCTAssertNil(SnapPreviewOverlay.destinationLabel(place: nil, frame: frame, tooltipAt: nil, enabled: false))
        XCTAssertNil(SnapPreviewOverlay.destinationLabel(place: .center, frame: .zero, tooltipAt: nil, enabled: true))
    }
}
