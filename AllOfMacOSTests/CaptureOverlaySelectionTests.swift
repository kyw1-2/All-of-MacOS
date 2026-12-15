import CoreGraphics
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// Synthetic targets only. No screen access, clipboard, timer sleeps or permissions.
@MainActor
final class CaptureOverlaySelectionTests: XCTestCase {
    private let rect = CGRect(x: -120, y: 100, width: 100, height: 80)
    private let id = WindowHitSnapshot.Identity(windowID: 42, ownerPID: 7)

    private func result(_ kind: CaptureKind, at rect: CGRect) throws -> CaptureResult {
        let context = try XCTUnwrap(CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8,
                                             bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        return CaptureResult(image: try XCTUnwrap(context.makeImage()), globalRect: rect, scale: 1, kind: kind)
    }

    func testTimerResolvesSelectedWindowOnlyAfterDelayAndReturnsItsNewFrame() async throws {
        let choice = CaptureOverlaySelection(rect: rect, mode: .window, window: id)
        var steps: [String] = []
        let moved = rect.offsetBy(dx: 400, dy: 20)
        let received = try await choice.capture(after: { steps.append("countdown") }, readArea: { _ in
            XCTFail("A covered or moved window is never a desktop crop")
            throw CaptureError.cancelled
        }, readWindow: { selected in
            steps.append("resolve")
            XCTAssertEqual(selected, self.id)
            return try self.result(.window, at: moved)
        })
        XCTAssertEqual(steps, ["countdown", "resolve"])
        XCTAssertEqual(received.kind, .window)
        XCTAssertEqual(received.globalRect, moved)
    }

    func testExpiredOrMissingIdentityNeverFallsBackToArea() async throws {
        let recycled = WindowHitSnapshot.Identity(windowID: id.windowID, ownerPID: id.ownerPID + 1)
        for identity in [id, nil] {
            let choice = CaptureOverlaySelection(rect: rect, mode: .window, window: identity)
            var lookups = 0
            do {
                _ = try await choice.capture(readArea: { _ in
                    XCTFail("Missing or recycled identity must not read the desktop")
                    throw CaptureError.cancelled
                }, readWindow: { selected in
                    lookups += 1
                    guard selected.matches(windowID: recycled.windowID, ownerPID: recycled.ownerPID)
                    else { throw CaptureError.noWindowFound }
                    return try self.result(.window, at: self.rect)
                })
                XCTFail("The selection should be unavailable")
            } catch CaptureError.noWindowFound {}
            XCTAssertEqual(lookups, identity == nil ? 0 : 1)
        }
    }

    func testImmediateBarcodeReadUsesOnlyTheChosenTarget() async throws {
        for window in [true, false] {
            let choice = CaptureOverlaySelection(rect: rect, mode: window ? .window : .area, window: window ? id : nil)
            var reads = 0
            let received = try await choice.capture(readArea: { area in
                reads += 1
                XCTAssertFalse(window)
                XCTAssertEqual(area, self.rect)
                return try self.result(.area, at: area)
            }, readWindow: { selected in
                reads += 1
                XCTAssertTrue(window)
                XCTAssertEqual(selected, self.id)
                return try self.result(.window, at: self.rect)
            })
            XCTAssertEqual(reads, 1)
            XCTAssertEqual(received.kind, window ? .window : .area)
        }
    }

    func testCancellingTimerPreventsBothReads() async throws {
        for window in [true, false] {
            let choice = CaptureOverlaySelection(rect: rect, mode: window ? .window : .area, window: window ? id : nil)
            do {
                _ = try await choice.capture(after: { throw CaptureError.cancelled }, readArea: { _ in
                    XCTFail("Cancelled timer read the area")
                    throw CaptureError.cancelled
                }, readWindow: { _ in
                    XCTFail("Cancelled timer read the window")
                    throw CaptureError.cancelled
                })
                XCTFail("The countdown was cancelled")
            } catch CaptureError.cancelled {}
        }
    }

    func testScrollingRestrictsBothSpaceAndHintsAndRejectsAWindowAtCommit() {
        let scrolling = SelectionOverlayScope.scrollingArea
        XCTAssertNil(scrolling.spaceTarget(from: .area))
        XCTAssertFalse(scrolling.areaShortcuts.contains("Space"))
        XCTAssertTrue(scrolling.areaShortcuts.contains("Esc"))
        XCTAssertTrue(scrolling.areaInstruction.contains("scroll"))
        XCTAssertNil(CaptureOverlaySelection(rect: rect, mode: .window, window: id).fixedRegion)
        XCTAssertEqual(CaptureOverlaySelection(rect: rect, mode: .area, window: nil).fixedRegion, rect)
        let standard = SelectionOverlayScope.areaOrWindow
        XCTAssertEqual(standard.spaceTarget(from: .area), .window)
        XCTAssertEqual(standard.spaceTarget(from: .window), .area)
        XCTAssertTrue(standard.areaShortcuts.contains("Space"))
    }

    func testScreenTextTriggerCanOnlyWatchAnExplicitFixedRegion() {
        let trigger = SelectionOverlayScope.textTriggerRegion
        XCTAssertNil(trigger.spaceTarget(from: .area))
        XCTAssertFalse(trigger.areaShortcuts.contains("Space"))
        XCTAssertTrue(trigger.areaShortcuts.contains("Esc"))
        XCTAssertTrue(trigger.areaInstruction.contains("fixed region"))
        XCTAssertTrue(trigger.areaInstruction.contains("text"))
        XCTAssertEqual(CaptureOverlaySelection(rect: rect, mode: .area, window: nil).fixedRegion, rect)
        XCTAssertNil(CaptureOverlaySelection(rect: rect, mode: .area, window: id).fixedRegion)
        XCTAssertNil(CaptureOverlaySelection(rect: rect, mode: .window, window: id).fixedRegion)
        XCTAssertNil(CaptureOverlaySelection(rect: rect, mode: .window, window: nil).fixedRegion)
    }

    func testEscapeDuringTheLastFadePreventsCapture() async throws {
        for cancelDuringFade in [true, false] {
            let choice = CaptureOverlaySelection(rect: rect, mode: .area, window: nil)
            var events = ["selected"]
            var cancelled = false
            do {
                _ = try await choice.capture(after: {
                    try await CaptureCoordinator.runCountdown(1, cancelled: { cancelled },
                        show: { events.append("count \($0)") }, dismiss: { events.append("dismiss") },
                        sleep: { duration in
                            if duration == 150_000_000 {
                                events.append("fade")
                                cancelled = cancelDuringFade
                            }
                        })
                }, readArea: { area in
                    events.append("read")
                    return try self.result(.area, at: area)
                })
                XCTAssertFalse(cancelDuringFade)
            } catch CaptureError.cancelled {
                XCTAssertTrue(cancelDuringFade)
            }
            XCTAssertEqual(events, ["selected", "count 1", "dismiss", "fade"] + (cancelDuringFade ? [] : ["read"]))
        }
    }
}
