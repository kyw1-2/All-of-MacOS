import AOMCore
import AppKit
import XCTest
@testable import AllOfMacOS

@MainActor
final class ClipboardSwatchTests: XCTestCase {
    func testRGBLiteralBecomesASwatchWithoutChangingCopiedText() throws {
        let input = "rgb(0, 128, 255)"
        let entry = ClipboardEntry.captured(
            items: [[NSPasteboard.PasteboardType.string.rawValue: Data(input.utf8)]],
            sourceName: nil, sourceBundleID: nil, at: .now
        )
        XCTAssertEqual(entry.kind, .color)
        XCTAssertEqual(entry.text, input)
        let color = try XCTUnwrap(ClipboardColorEditor.color(input))
        XCTAssertEqual(color.redComponent, 0, accuracy: 0.001)
        XCTAssertEqual(color.greenComponent, 128.0 / 255, accuracy: 0.001)
        XCTAssertEqual(color.blueComponent, 1, accuracy: 0.001)
    }

    func testRejectsNonLiteralsAndPreservesCSSAlphaOrder() throws {
        for input in ["rgb(1, 2)", "rgb(1, 2, 256)", "rgb(-1, 2, 3)", "code rgb(1, 2, 3)", "rgb(1, 2, 3) more"] {
            XCTAssertNil(ClipboardColorEditor.rgbColor(input), input)
        }
        let color = try XCTUnwrap(ClipboardColorEditor.color("#FF000080"))
        XCTAssertEqual(color.redComponent, 1, accuracy: 0.001)
        XCTAssertEqual(color.alphaComponent, 128.0 / 255, accuracy: 0.001)
        XCTAssertTrue(AOMSwatchContrast.prefersBlack(color.withAlphaComponent(1)))
    }
}
