import CoreGraphics
import Foundation
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// All images and window snapshots are synthetic; no screen/clipboard access.
final class CaptureIdentitySafetyTests: XCTestCase {
    func testSameSizedDistinctCropsAndOptionsDoNotShareOCR() throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 8, height: 4, bitsPerComponent: 8,
                                             bytesPerRow: 32, space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        context.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
        context.fill(CGRect(x: 4, y: 0, width: 4, height: 4))
        let image = try XCTUnwrap(context.makeImage())
        let left = try XCTUnwrap(image.cropping(to: CGRect(x: 0, y: 0, width: 4, height: 4)))
        let right = try XCTUnwrap(image.cropping(to: CGRect(x: 4, y: 0, width: 4, height: 4)))
        let options = TextRecognitionOptions()
        var other = options
        other.engine = .vision
        XCTAssertEqual(left.width, right.width)
        XCTAssertEqual(left.height, right.height)
        XCTAssertEqual(OCRRequestKey(image: left, options: options), OCRRequestKey(image: left, options: options))
        XCTAssertNotEqual(OCRRequestKey(image: left, options: options), OCRRequestKey(image: right, options: options))
        XCTAssertNotEqual(OCRRequestKey(image: left, options: options), OCRRequestKey(image: left, options: other))
    }

    func testInFlightOnlyGateDoesNotKeepCompletedText() async throws {
        let gate = CoalescingRequests<String, String>(maximumInFlight: 12)
        let first = try await gate.value(for: "capture") { "first request" }
        let next = try await gate.value(for: "capture") { "new request" }
        XCTAssertEqual(first, "first request")
        XCTAssertEqual(next, "new request")
    }

    func testGateDoesNotKeepFailure() async throws {
        struct Failure: Error {}
        let gate = CoalescingRequests<String, Int>(maximumInFlight: 12)
        do {
            _ = try await gate.value(for: "capture") { throw Failure() }
            XCTFail("Expected the failure to reach the caller")
        } catch is Failure {}
        let retry = try await gate.value(for: "capture") { 2 }
        XCTAssertEqual(retry, 2)
    }

    /// Says when the gate looks it up.
    private struct NoticedKey: Hashable {
        var name = "capture"
        var noticed: () -> Void = {}
        static func == (a: Self, b: Self) -> Bool { a.name == b.name }
        func hash(into hasher: inout Hasher) { hasher.combine(name); noticed() }
    }

    /// The first request runs until the second has asked. Both slept 50 ms, and
    /// a machine that took longer to start the second one ran them one by one.
    func testConcurrentRequestsShareOneInFlightResult() async throws {
        let gate = CoalescingRequests<NoticedKey, Int>(maximumInFlight: 12)
        let (starts, started) = AsyncStream.makeStream(of: Void.self)
        let (requests, asked) = AsyncStream.makeStream(of: Void.self)
        let one = Task {
            try await gate.value(for: NoticedKey()) {
                started.yield()
                for await _ in requests { break }
                return 1
            }
        }
        for await _ in starts { break }
        let duplicate = Task {
            try await gate.value(for: NoticedKey(noticed: { asked.yield() })) { 2 }
        }
        let results = try await [one.value, duplicate.value]
        XCTAssertEqual(results, [1, 1])
    }

    func testFreshTopmostSameWindowIsTheOnlyConfirmedChoice() {
        let frame = CGRect(x: 10, y: 10, width: 100, height: 80)
        let shown = candidate(id: 42, pid: 7, frame: frame)
        let differentFrontWindow = candidate(id: 43, pid: 7, frame: frame)
        let recycledID = candidate(id: 42, pid: 8, frame: frame)
        let moved = candidate(id: 42, pid: 7, frame: frame.offsetBy(dx: 1, dy: 0))
        let point = CGPoint(x: 50, y: 50)
        let nowFront = WindowHitSnapshot(candidates: [differentFrontWindow, shown], takenAt: 0.1).hit(point)

        XCTAssertEqual(WindowHitSnapshot.confirmed(shown, freshlyHit: shown), shown)
        XCTAssertNil(WindowHitSnapshot.confirmed(shown, freshlyHit: nowFront))
        XCTAssertNil(WindowHitSnapshot.confirmed(shown, freshlyHit: recycledID))
        XCTAssertNil(WindowHitSnapshot.confirmed(shown, freshlyHit: moved))
        XCTAssertNil(WindowHitSnapshot.confirmed(shown, freshlyHit: nil))
        XCTAssertNil(WindowHitSnapshot.confirmed(nil, freshlyHit: shown))
        XCTAssertTrue(shown.identity.matches(windowID: 42, ownerPID: 7))
        XCTAssertFalse(shown.identity.matches(windowID: 42, ownerPID: 8))
        XCTAssertFalse(shown.identity.matches(windowID: 42, ownerPID: nil))
    }

    private func candidate(id: UInt32, pid: Int32, frame: CGRect) -> WindowHitSnapshot.Candidate {
        .init(identity: .init(windowID: id, ownerPID: pid), frame: frame, appName: "Fixture", title: "Window")
    }

}
