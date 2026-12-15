import SwiftUI
import XCTest
@testable import AllOfMacOS

@MainActor
final class DetachedDiagnosticsTests: XCTestCase {
    func testDetachedContentRendersWithoutMainWindowEnvironment() throws {
        // This is the actual detached content, not a substitute view. Render
        // through GeometryReader (including touch trails even with no input).
        // Do not open a panel, create AppState or activate any hardware.
        for scheme in [ColorScheme.light, .dark] {
            let content = DetachedDiagnosticsView()
                .frame(width: 320, height: 480)
                .accentColor(.orange)
                .tint(.orange)
                .environment(\.colorScheme, scheme)
            let renderer = ImageRenderer(content: content)
            renderer.scale = 1
            let image = try XCTUnwrap(renderer.cgImage)
            XCTAssertEqual(image.width, 320)
            XCTAssertEqual(image.height, 480)
        }
    }
}
