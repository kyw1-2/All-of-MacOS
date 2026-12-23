import AppKit
import AVFoundation
import CoreImage
import XCTest
@testable import AOMCore

/// 9.2 (re-review 01-6, 02-9, 02-10): what a recording's preview and export
/// drew and encoded over again.
final class AOM92StudioTests: XCTestCase {
    private let context = CIContext(options: [.cacheIntermediates: false])

    private func color(_ image: CIImage, at point: CGPoint) -> [Int] {
        var pixel = [UInt8](repeating: 0, count: 4)
        context.render(image, toBitmap: &pixel, rowBytes: 4, bounds: CGRect(origin: point, size: CGSize(width: 1, height: 1)),
                       format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        return pixel.map(Int.init)
    }

    func testTheBackdropIsDrawnOnceAndLooksTheSame() throws {
        AOMStudioRenderer.forgetPlates()
        defer { AOMStudioRenderer.forgetPlates() }
        let video = CIImage(color: CIColor(red: 1, green: 0, blue: 0)).cropped(to: CGRect(x: 0, y: 0, width: 320, height: 180))
        var background = AOMVideoBackground(kind: .solid, color: AOMRGBAColor(red: 0.2, green: 0.4, blue: 0.6), padding: 0.1)
        let size = CGSize(width: 640, height: 360)
        let first = AOMStudioRenderer.onCanvas(video, size: size, background: background)
        XCTAssertEqual(AOMStudioRenderer.plates.value.count, 1)
        let plate = try XCTUnwrap(AOMStudioRenderer.plates.value.first).image
        let second = AOMStudioRenderer.onCanvas(video, size: size, background: background)
        XCTAssertTrue(try XCTUnwrap(AOMStudioRenderer.plates.value.first).image === plate, "the next frame takes the same picture")
        for image in [first, second] {
            XCTAssertEqual(image.extent, CGRect(origin: .zero, size: size))
            let corner = color(image, at: CGPoint(x: 1, y: 358)), middle = color(image, at: CGPoint(x: 320, y: 180))
            for (value, wanted) in zip(corner, [51, 102, 153, 255]) { XCTAssertEqual(Double(value), Double(wanted), accuracy: 3) }
            for (value, wanted) in zip(middle, [255, 0, 0, 255]) { XCTAssertEqual(Double(value), Double(wanted), accuracy: 3) }
        }
        background.shadow = 0
        _ = AOMStudioRenderer.onCanvas(video, size: size, background: background)
        XCTAssertEqual(AOMStudioRenderer.plates.value.count, 1, "a plain colour needs no picture")
        AOMStudioRenderer.forgetPlates()
        XCTAssertTrue(AOMStudioRenderer.plates.value.isEmpty)
    }
}
