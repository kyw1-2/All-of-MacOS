import AOMCore
import AppKit
import Darwin
import XCTest
@testable import AllOfMacOS

final class AnnotationCanvasDraftTests: XCTestCase {
    private let style = AnnotationStyle()

    // Keep the earlier canvas implementation as an independent oracle.
    private func previousBounds(_ points: [CGPoint]) -> CGRect {
        CGRect(x: points.map(\.x).min() ?? 0,
               y: points.map(\.y).min() ?? 0,
               width: (points.map(\.x).max() ?? 0) - (points.map(\.x).min() ?? 0),
               height: (points.map(\.y).max() ?? 0) - (points.map(\.y).min() ?? 0))
    }

    func testEveryPrefixKeepsExactBoundsPointsAndIdentity() throws {
        // Include retracing, zero-width and zero-height segments, mixed
        // signs and non-integral zoom coordinates.
        let a = CGPoint(x: 0.1, y: 3.5)
        var points = [a, a, CGPoint(x: 0.1, y: 7.75), CGPoint(x: -3, y: 7.75)]
        for i in 0..<72 {
            let x = CGFloat((i * 7) % 31 - 19) / 3
            let y = CGFloat((i * 23) % 11 - 7) / 13
            points.append(CGPoint(x: x, y: y))
        }
        for tool in [AnnotationKind.draw, .drawHighlight] {
            var live = AnnotationCanvasDraft()
            var expected: [CGPoint] = []
            var identifier: UUID?
            for point in points {
                live.append(point, tool: tool, style: style)
                expected.append(point)
                let stroke = try XCTUnwrap(live.object)
                if identifier == nil { identifier = stroke.id }
                XCTAssertEqual(stroke.id, identifier)
                XCTAssertEqual(stroke.kind, tool)
                XCTAssertEqual(stroke.style, style)
                XCTAssertEqual(stroke.rect, previousBounds(expected))
                XCTAssertEqual(stroke.points, expected)
            }
        }
    }

    func testReplacingDraftAfterEditsOrHistoryNeverReusesOldExtrema() throws {
        let bitmap = try XCTUnwrap(CGContext(data: nil, width: 32, height: 32, bitsPerComponent: 8, bytesPerRow: 0,
                                            space: CGColorSpaceCreateDeviceRGB(),
                                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        var document = AnnotationDocument(baseImage: try XCTUnwrap(bitmap.makeImage()))
        var live = AnnotationCanvasDraft()
        live.append(CGPoint(x: 4, y: 12), tool: .draw, style: style)
        live.append(CGPoint(x: 21, y: 14), tool: .draw, style: style)
        let original = try XCTUnwrap(live.object)
        document.add(original)
        live = AnnotationCanvasDraft()
        document.undo()
        XCTAssertTrue(document.objects.isEmpty)
        document.redo()
        XCTAssertEqual(document.objects, [original])

        var moved = try XCTUnwrap(document.objects.first).offsetBy(dx: -2.5, dy: 5)
        moved.points[0] = CGPoint(x: -1.25, y: -0.75) // same count and id, stale rect
        live = AnnotationCanvasDraft(moved)
        let end = CGPoint(x: 12, y: 20)
        live.append(end, tool: .draw, style: style)
        XCTAssertEqual(live.object?.id, original.id)
        XCTAssertEqual(live.object?.points, moved.points + [end])
        XCTAssertEqual(live.object?.rect, previousBounds(moved.points + [end]))
        XCTAssertEqual(document.objects, [original])

        XCTAssertTrue(document.resize(toPixelWidth: 56, height: 23, scale: 1))
        let resized = try XCTUnwrap(document.objects.first)
        live = AnnotationCanvasDraft(resized)
        live.append(end, tool: .draw, style: style)
        XCTAssertEqual(live.object?.rect, previousBounds(resized.points + [end]))
        XCTAssertEqual(live.object?.style, resized.style)
        XCTAssertEqual(live.object?.points, resized.points + [end])
        document.undo()
        XCTAssertEqual(document.objects, [original])
        document.redo()
        XCTAssertEqual(document.objects, [resized])

        live.append(end, tool: .drawHighlight, style: style)
        XCTAssertEqual(live.object?.points, [end])
        XCTAssertNotEqual(live.object?.id, original.id)
        live = AnnotationCanvasDraft()
        live.append(end, tool: .draw, style: style)
        XCTAssertEqual(live.object?.rect, CGRect(origin: end, size: .zero))
        XCTAssertEqual(live.object?.points, [end])
    }

    func testInvalidPointOrSpanDoesNotChangeTheDraft() {
        var live = AnnotationCanvasDraft()
        live.append(CGPoint(x: CGFloat.nan, y: 0), tool: .draw, style: style)
        live.append(.zero, tool: .line, style: style)
        XCTAssertNil(live.object)
        let limit = CGFloat.greatestFiniteMagnitude
        live.append(CGPoint(x: limit, y: 1), tool: .draw, style: style)
        let prior = live.object
        for point in [CGPoint(x: 0, y: CGFloat.infinity), CGPoint(x: -limit, y: 2)] {
            live.append(point, tool: .draw, style: style)
            XCTAssertEqual(live.object, prior)
        }
        live.append(CGPoint(x: limit, y: 2), tool: .draw, style: style)
        XCTAssertEqual(live.object?.rect.height, 1)

        let preexisting = AnnotationObject(kind: .draw, rect: .zero, points: [CGPoint(x: 2, y: CGFloat.infinity)])
        live = AnnotationCanvasDraft(preexisting)
        live.append(.zero, tool: .draw, style: style)
        XCTAssertEqual(live.object, preexisting)
    }

    /// Synthetic drag, not a frame-rate measurement. Compare every prefix and
    /// the entire final editable stroke outside the measured intervals. Keep
    /// both implementations warm; alternate their order without a timing gate.
    func testLiveStrokeBoundsInterleavedBaseline() {
        let n = 768
        var points: [CGPoint] = []
        for i in 0..<n {
            let x = CGFloat((i * 23) % 307 - 179) / 7
            let y = CGFloat((i * 13) % 83 - 24) / 11
            points.append(CGPoint(x: x, y: y))
        }
        let seed = AnnotationObject(kind: .draw, rect: .zero, style: style)
        typealias Result = (stroke: AnnotationObject?, rects: [CGRect])
        func old() -> Result {
            var stroke = seed
            var rects: [CGRect] = []
            rects.reserveCapacity(n)
            for point in points {
                stroke.points.append(point)
                stroke.rect = previousBounds(stroke.points)
                rects.append(stroke.rect)
            }
            return (stroke, rects)
        }
        func current() -> Result {
            var live = AnnotationCanvasDraft(seed)
            var rects: [CGRect] = []
            rects.reserveCapacity(n)
            for point in points {
                live.append(point, tool: .draw, style: style)
                if let rect = live.object?.rect { rects.append(rect) }
            }
            return (live.object, rects)
        }
        let reference = old()
        func check(_ measured: Result) {
            XCTAssertEqual(measured.stroke, reference.stroke)
            XCTAssertEqual(measured.rects, reference.rects)
        }
        check(current())

        typealias Timing = (wall: UInt64, cpu: UInt64)
        func time(_ operation: () -> Result) -> Timing {
            let start = DispatchTime.now().uptimeNanoseconds
            let thread = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
            let measured = operation()
            let cpu = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - thread
            let wall = DispatchTime.now().uptimeNanoseconds - start
            check(measured)
            return (wall, cpu)
        }
        for order in ["AB", "BA", "AB", "BA"] {
            let a, b: Timing
            if order == "AB" {
                a = time(old)
                b = time(current)
            } else {
                b = time(current)
                a = time(old)
            }
            print("AOM-STROKE-AB n=\(n) old_mapped_coordinates=\(3 * n * (n + 1)) new_appends=\(n) " +
                  "old_wall_ns=\(a.wall) new_wall_ns=\(b.wall) old_thread_ns=\(a.cpu) new_thread_ns=\(b.cpu) order=\(order)")
        }
    }
}
