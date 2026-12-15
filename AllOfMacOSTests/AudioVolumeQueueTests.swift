import XCTest
@testable import AllOfMacOS

final class AudioVolumeQueueTests: XCTestCase {
    private let target = AudioOutputTarget(id: 7, uid: "output-A")!

    func testSameDirectionWaitersMergeOnlyAfterAnImmutableActiveWrite() throws {
        var queue = AudioVolumeQueue()
        var results: [String] = []
        func add(_ name: String, _ change: AudioVolumeRequest.Change) {
            let request = AudioVolumeRequest(target: target, change: change, routeGeneration: 4, submittedAt: 0) {
                results.append("\(name):\($0)")
            }
            queue.enqueue(request)?(false)
        }
        add("active", .step(5))
        let active = try XCTUnwrap(queue.beginNext(at: 0)).request
        add("first", .step(3.5))
        add("second", .step(4.5))
        XCTAssertEqual(active.change, .step(5))
        XCTAssertEqual(queue.waiting.map(\.change), [.step(8)])
        XCTAssertNil(queue.beginNext())
        XCTAssertTrue(results.isEmpty)
        XCTAssertTrue(queue.complete(active.id))
        active.completion(true)
        let combined = try XCTUnwrap(queue.beginNext(at: 0)).request
        XCTAssertFalse(queue.complete(active.id), "Late completion cannot take the new batch's slot")
        XCTAssertEqual(results, ["active:true"], "A shared completion requires a confirmed hardware result")
        XCTAssertTrue(queue.complete(combined.id))
        combined.completion(false)
        XCTAssertEqual(results, ["active:true", "first:false", "second:false"])
        XCTAssertFalse(queue.complete(combined.id))
    }

    func testSignsAndBarriersPreserveSaturation() {
        var queue = AudioVolumeQueue()
        let commands: [AudioVolumeRequest.Change] = [
            .step(100), .step(50), .step(-5), .set(14), .step(-6), .toggleMute, .step(-1)
        ]
        for change in commands {
            let request = AudioVolumeRequest(target: target, change: change, routeGeneration: 1, submittedAt: 0) { _ in }
            XCTAssertNil(queue.enqueue(request))
        }
        XCTAssertEqual(queue.waiting.map(\.change),
                       [.step(100), .step(-5), .set(14), .step(-6), .toggleMute, .step(-1)])
        let up = AudioOutputService.steppedVolume(0.98, percentagePoints: 100)
        XCTAssertEqual(AudioOutputService.steppedVolume(up, percentagePoints: -5), 0.95, accuracy: 0.0001)
        let down = AudioOutputService.steppedVolume(0.04, percentagePoints: -100)
        XCTAssertEqual(AudioOutputService.steppedVolume(down, percentagePoints: 5), 0.05, accuracy: 0.0001)
    }

    func testExactIdentityAndGenerationPreventCrossRouteCoalescing() {
        var queue = AudioVolumeQueue()
        let replacement = AudioOutputTarget(id: target.id, uid: "output-B")!
        let reattached = AudioOutputTarget(id: 8, uid: target.uid)!
        for (output, epoch) in [(target, 2), (replacement, 2), (target, 2), (reattached, 2), (target, 3), (target, 4)] {
            let request = AudioVolumeRequest(target: output, change: .step(8), routeGeneration: UInt64(epoch)) { _ in }
            XCTAssertNil(queue.enqueue(request))
        }
        XCTAssertEqual(queue.waiting.map(\.routeGeneration), [2, 2, 2, 2, 3, 4])
        XCTAssertFalse(queue.waiting[0].matches(target: target, generation: 3), "An A→B→A transition cannot replay earlier A")
        XCTAssertFalse(queue.waiting[0].matches(target: reattached, generation: 2))
        XCTAssertTrue(queue.waiting[0].matches(target: target, generation: 2))
    }

    func testExpiryKeepsAnOldBurstFromReplayingOrTakingNewInputWithIt() throws {
        var queue = AudioVolumeQueue()
        let cutoff = AudioVolumeQueue.maximumStepAge
        var results: [Bool] = []
        for at in [0, cutoff / 2, cutoff + 0.01] {
            let request = AudioVolumeRequest(target: target, change: .step(8), routeGeneration: 1, submittedAt: at) {
                results.append($0)
            }
            XCTAssertNil(queue.enqueue(request))
        }
        XCTAssertEqual(queue.waiting.map(\.change), [.step(24)])
        let next = try XCTUnwrap(queue.beginNext(at: cutoff + 0.02))
        next.expired.forEach { $0(false) }
        XCTAssertEqual(results, [false])
        XCTAssertEqual(next.request.change, .step(16), "Expiring the first press must not discard fresh input")
        XCTAssertTrue(queue.complete(next.request.id))
        next.request.completion(true)
        XCTAssertEqual(results, [false, true, true])
    }

    func testNativeOnlyAbsoluteIntentIsABarrier() {
        var queue = AudioVolumeQueue()
        for (nativeOnly, percent) in [(false, 20.0), (true, 30.0), (true, 40.0), (false, 50.0)] {
            let request = AudioVolumeRequest(target: target, change: .set(percent), routeGeneration: 1,
                                             nativeOnly: nativeOnly) { _ in }
            queue.enqueue(request)?(false)
        }
        XCTAssertEqual(queue.waiting.map(\.change), [.set(20), .set(40), .set(50)])
    }

    func testRejectedIntentSeparatesLaterInputFromTheWaitingTail() throws {
        var queue = AudioVolumeQueue()
        var rejected: [String] = []
        func add(_ name: String, _ points: Double) {
            let request = AudioVolumeRequest(target: target, change: .step(points), routeGeneration: 1, submittedAt: 0) { _ in }
            if queue.enqueue(request) != nil { rejected.append(name) }
        }
        // Fill the queue so that its tail is an upward step.
        for index in 0..<AudioVolumeQueue.maximumWaiting { add("fill\(index)", index.isMultiple(of: 2) ? -8 : 8) }
        XCTAssertEqual(queue.waiting.last?.change, .step(8))
        add("down", -8)
        add("up", 8)
        XCTAssertEqual(rejected, ["down", "up"], "Later input must not fold back across a rejected direction change")
        XCTAssertEqual(queue.waiting.last?.change, .step(8))

        let active = try XCTUnwrap(queue.beginNext(at: 0)).request
        add("after", 8)
        XCTAssertEqual(queue.waiting.suffix(2).map(\.change), [.step(8), .step(8)], "A freed slot starts a new run")
        add("joined", 8)
        XCTAssertEqual(queue.waiting.last?.change, .step(16), "Contiguous input after the new run merges again")
        XCTAssertEqual(rejected, ["down", "up"])
        XCTAssertTrue(queue.complete(active.id))
    }

    func testQueueAndIngressStayBoundedAndRejectOverflow() {
        let admission = AudioVolumeAdmission()
        for _ in 0..<AudioVolumeAdmission.capacity { XCTAssertTrue(admission.reserve()) }
        XCTAssertFalse(admission.reserve())
        admission.release()
        XCTAssertTrue(admission.reserve())
        XCTAssertFalse(admission.reserve())

        var queue = AudioVolumeQueue()
        var failures: [Int] = []
        for index in 0..<(AudioVolumeQueue.maximumWaiting + 10) {
            let request = AudioVolumeRequest(target: target, change: .step(index.isMultiple(of: 2) ? 8 : -8),
                                             routeGeneration: 1, submittedAt: 0) { success in
                if !success { failures.append(index) }
            }
            queue.enqueue(request)?(false)
        }
        let limit = AudioVolumeQueue.maximumWaiting
        XCTAssertEqual(queue.waiting.count, limit)
        XCTAssertEqual(failures, Array(limit..<(limit + 10)), "Discarded input completes exactly once, with failure")
        XCTAssertEqual(queue.waiting.map(\.change), (0..<limit).map { .step($0.isMultiple(of: 2) ? 8 : -8) })
    }
}
