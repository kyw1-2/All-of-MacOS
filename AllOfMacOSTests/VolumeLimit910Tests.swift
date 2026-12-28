import XCTest
@testable import AllOfMacOS

final class VolumeLimit910Tests: XCTestCase {
    private let target = AudioOutputTarget(id: 7, uid: "desk")!
    private func limit() throws -> AudioVolumeRequest {
        let percent = try XCTUnwrap(VolumeLimit.lowered(.init(level: 0.8), limit: 30))
        return AudioVolumeRequest(target: target, change: AudioOutputService.limitChange(percent), routeGeneration: 1) { _ in }
    }

    func testDelayedLimitCannotRaiseOrUnmuteAQuieterOutput() throws {
        let pending = try limit()
        for now: Float in [0, 0.1, 0.3] {
            XCTAssertNil(AudioOutputService.level(for: pending, from: now))
        }
        XCTAssertEqual(AudioOutputService.level(for: pending, from: 0.8), 0.3)
    }

    func testLimitCannotReplaceQueuedUserVolume() throws {
        var queue = AudioVolumeQueue()
        let manual = AudioVolumeRequest(target: target, change: .set(5), routeGeneration: 1) { _ in }
        _ = queue.enqueue(manual)
        XCTAssertNil(queue.enqueue(try limit()))
        XCTAssertEqual(queue.beginNext()?.request.id, manual.id)
        XCTAssertTrue(queue.complete(manual.id))
        let cap = try XCTUnwrap(queue.beginNext()?.request)
        XCTAssertNil(AudioOutputService.level(for: cap, from: 0.05))
    }
}
