import AppKit
import XCTest
@testable import AllOfMacOS

/// 9.2 (re-review 02-6, 02-13, 02-14, 02-18): what a capture drew, asked for
/// and showed that wasn't so.
@MainActor
final class AOM92CaptureTests: XCTestCase {
    private func picture(_ width: Int, _ height: Int, _ color: CGColor, space: CGColorSpace = CGColorSpaceCreateDeviceRGB()) throws -> CGImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(color)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return try XCTUnwrap(context.makeImage())
    }

    private func color(_ image: CGImage, _ x: Int, _ y: Int) throws -> [CGFloat] {
        let color = try XCTUnwrap(NSBitmapImageRep(cgImage: image).colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB))
        return [color.redComponent, color.greenComponent, color.blueComponent, color.alphaComponent]
    }

    // MARK: One area, one or more displays

    func testAnAreaWithinOneDisplayIsItsPictureAsItCame() throws {
        let area = CGRect(x: 100, y: 50, width: 60, height: 40), wide = try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3))
        let whole = try picture(120, 80, CGColor(red: 1, green: 0, blue: 0, alpha: 1), space: wide)
        XCTAssertTrue(ScreenCaptureService.composed([(whole, area)], over: area, scale: 2) === whole)
    }

    func testAnAreaOverTwoDisplaysIsPutTogetherInTheirPlaces() throws {
        let area = CGRect(x: 90, y: 0, width: 20, height: 10), wide = try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3))
        // The left display is at 2x, the right one at 1x.
        let left = try picture(20, 20, CGColor(red: 1, green: 0, blue: 0, alpha: 1), space: wide)
        let right = try picture(10, 10, CGColor(red: 0, green: 0, blue: 1, alpha: 1))
        let image = try XCTUnwrap(ScreenCaptureService.composed([(left, CGRect(x: 90, y: 0, width: 10, height: 10)),
                                                                 (right, CGRect(x: 100, y: 0, width: 10, height: 10))], over: area, scale: 2))
        XCTAssertEqual([image.width, image.height], [40, 20])
        XCTAssertEqual(image.colorSpace?.name as String?, CGColorSpace.displayP3 as String)
        XCTAssertGreaterThan(try color(image, 5, 10)[0], 0.8)
        XCTAssertGreaterThan(try color(image, 35, 10)[2], 0.8)
        XCTAssertLessThan(try color(image, 35, 10)[0], 0.2)
    }

    func testAnAreaThatReachesPastItsDisplayKeepsItsSize() throws {
        let area = CGRect(x: 90, y: 0, width: 20, height: 10)
        let image = try XCTUnwrap(ScreenCaptureService.composed([(try picture(10, 10, CGColor(red: 1, green: 0, blue: 0, alpha: 1)),
                                                                  CGRect(x: 90, y: 0, width: 10, height: 10))], over: area, scale: 1))
        XCTAssertEqual([image.width, image.height], [20, 10])
        XCTAssertEqual(try color(image, 15, 5)[3], 0, accuracy: 0.01, "nothing is there")
    }

    // MARK: The list of windows

    func testTheWindowsAreListedAgainOnlyForOneThatIsMissing() {
        XCTAssertFalse(ScreenCaptureService.asksAgain(for: [], listed: [1, 2], age: 200))
        XCTAssertFalse(ScreenCaptureService.asksAgain(for: [2], listed: [1, 2], age: 200), "the scroll capture's own window is known")
        XCTAssertTrue(ScreenCaptureService.asksAgain(for: [2, 3], listed: [1, 2], age: 200))
        XCTAssertFalse(ScreenCaptureService.asksAgain(for: [2, 3], listed: [1, 2], age: 0.5), "asked a moment ago, and it isn't there")
    }

    // MARK: Freeze Screen

    func testAFrozenSelectionIsCutFromWhatWasFrozen() async throws {
        // Red on the left half, blue on the right, at 2x.
        let context = try XCTUnwrap(CGContext(data: nil, width: 200, height: 100, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: 100, height: 100))
        context.setFillColor(CGColor(red: 0, green: 0, blue: 1, alpha: 1)); context.fill(CGRect(x: 100, y: 0, width: 100, height: 100))
        let moment = Date(timeIntervalSince1970: 1_000)
        let desktop = FrozenDesktop(displays: [(try XCTUnwrap(context.makeImage()), CGRect(x: 0, y: 0, width: 100, height: 50))], at: moment)
        let rect = CGRect(x: 60, y: 10, width: 30, height: 20)
        let result = try XCTUnwrap(desktop.cut(to: rect))
        XCTAssertEqual([result.image.width, result.image.height], [60, 40])
        XCTAssertEqual(result.scale, 2)
        XCTAssertEqual(result.globalRect, rect)
        XCTAssertEqual(result.capturedAt, moment)
        XCTAssertGreaterThan(try color(result.image, 30, 20)[2], 0.8)
        XCTAssertNil(desktop.cut(to: CGRect(x: 300, y: 300, width: 10, height: 10)))

        let choice = CaptureOverlaySelection(rect: rect, mode: .area, window: nil, frozen: result)
        let live = try picture(60, 40, CGColor(red: 0, green: 1, blue: 0, alpha: 1))
        let taken = try await choice.capture(readArea: { _ in XCTFail("the screen has moved on"); return result })
        XCTAssertTrue(taken.image === result.image)
        let timed = try await choice.capture(after: {}, readArea: { CaptureResult(image: live, globalRect: $0, scale: 2, kind: .area) })
        XCTAssertTrue(timed.image === live, "a countdown is for what comes")
    }

    /// 9.2: a locked pin is looked after by how far the pointer is from it.
    func testALockedPinIsLookedAtLessTheFurtherThePointerIs() {
        let frame = CGRect(x: 100, y: 100, width: 200, height: 100)
        XCTAssertEqual(PinnedGeometry.distance(from: CGPoint(x: 150, y: 150), to: frame), 0)
        XCTAssertEqual(PinnedGeometry.distance(from: CGPoint(x: 340, y: 150), to: frame), 40)
        XCTAssertEqual(PinnedGeometry.distance(from: CGPoint(x: 70, y: 60), to: frame), 50)
        XCTAssertEqual(PinnedGeometry.lockedPinWait(distance: 0), 0.1)
        XCTAssertEqual(PinnedGeometry.lockedPinWait(distance: 79), 0.1)
        XCTAssertGreaterThan(PinnedGeometry.lockedPinWait(distance: 200), 0.1)
        XCTAssertGreaterThanOrEqual(PinnedGeometry.lockedPinWait(distance: 2_000), 0.5)
    }

    @MainActor
    func testTheControlsAreToldOnlyWhenTheyLookDifferent() {
        let tracker = AOMApproachTracker(), size = CGSize(width: 400, height: 300)
        var told = 0
        let watching = tracker.objectWillChange.sink { told += 1 }
        defer { watching.cancel() }
        for x in 100..<200 { tracker.moved(to: CGPoint(x: x, y: 150), in: size) }
        XCTAssertEqual(told, 1)
        XCTAssertEqual(tracker.level(focused: false), .near)
        tracker.moved(to: CGPoint(x: 10, y: 150), in: size)
        XCTAssertEqual(tracker.level(focused: false), .full)
        XCTAssertEqual(tracker.level(focused: true, locked: true), .hidden)
        tracker.moved(to: nil, in: size)
        XCTAssertEqual(tracker.level(focused: false), .hidden)
        XCTAssertEqual(tracker.level(focused: true), .full)
        XCTAssertEqual(told, 3)
    }
}
