import AOMCore
import XCTest

final class BackendOCRAdmissionTests: XCTestCase {
    private actor Worker {
        var active = 0
        var peak = 0
        var started = 0
        private var held: CheckedContinuation<Void, Never>?

        func hold(_ signal: AsyncStream<Void>.Continuation) async {
            active += 1
            started += 1
            peak = max(peak, active)
            await withCheckedContinuation { continuation in
                held = continuation
                signal.yield()
            }
            active -= 1
        }
        func run() -> Int {
            active += 1
            started += 1
            peak = max(peak, active)
            active -= 1
            return started
        }
        func release() { held?.resume(); held = nil }
        func counts() -> (Int, Int) { (peak, started) }
    }

    /// NoticedKey lets a test wait until the queue actor has observed a key,
    /// without sleeps or accessing real OCR.
    private struct Key: Hashable {
        let name: String
        var observed: () -> Void = {}
        static func == (a: Self, b: Self) -> Bool { a.name == b.name }
        func hash(into hasher: inout Hasher) { hasher.combine(name); observed() }
    }

    func testDistinctOCRRequestsDoNotBypassCapacityAndOverloadIsExplicit() async throws {
        let gate = CoalescingRequests<Key, Int>(maximumInFlight: 1, maximumQueued: 1)
        let worker = Worker()
        let (starts, started) = AsyncStream.makeStream(of: Void.self)
        let first = Task {
            try await gate.value(for: Key(name: "active")) {
                await worker.hold(started)
                return 10
            }
        }
        for await _ in starts { break }
        let (queued, observed) = AsyncStream.makeStream(of: Void.self)
        let second = Task {
            try await gate.value(for: Key(name: "queued", observed: { observed.yield() })) {
                await worker.run()
            }
        }
        for await _ in queued { break }
        do {
            _ = try await gate.value(for: Key(name: "excess")) { await worker.run() }
            XCTFail("excess distinct request must not run")
        } catch CoalescingRequestError.overloaded {}
        let before = await worker.counts()
        XCTAssertEqual(before.1, 1)
        await worker.release()
        let active = try await first.value, waited = try await second.value
        XCTAssertEqual(active, 10)
        XCTAssertEqual(waited, 2)
        let after = await worker.counts()
        XCTAssertEqual(after.0, 1)
        XCTAssertEqual(after.1, 2)
    }

    func testCancelledLastReaderDoesNotReleaseAnUncooperativeOCRWorkerSlot() async throws {
        let gate = CoalescingRequests<Key, Int>(maximumInFlight: 1, maximumQueued: 2)
        let worker = Worker()
        let (starts, started) = AsyncStream.makeStream(of: Void.self)
        let first = Task {
            try await gate.value(for: Key(name: "crop")) {
                // Continuation deliberately ignores cancellation, like a
                // blocking Vision request already inside its system call.
                await worker.hold(started)
                return 1
            }
        }
        for await _ in starts { break }
        first.cancel()
        do { _ = try await first.value; XCTFail("cancelled caller got a result") }
        catch is CancellationError {}
        let (queued, observed) = AsyncStream.makeStream(of: Void.self)
        let next = Task {
            try await gate.value(for: Key(name: "crop", observed: { observed.yield() })) {
                await worker.run()
            }
        }
        for await _ in queued { break }
        let before = await worker.counts()
        XCTAssertEqual(before.1, 1)
        await worker.release()
        let result = try await next.value
        XCTAssertEqual(result, 2)
        let after = await worker.counts()
        XCTAssertEqual(after.0, 1)
    }

    func testCancellingQueuedReaderDoesNotLaunchItsComputation() async throws {
        let gate = CoalescingRequests<Key, Int>(maximumInFlight: 1, maximumQueued: 1)
        let worker = Worker()
        let (starts, started) = AsyncStream.makeStream(of: Void.self)
        let first = Task {
            try await gate.value(for: Key(name: "active")) { await worker.hold(started); return 1 }
        }
        for await _ in starts { break }
        let (queued, observed) = AsyncStream.makeStream(of: Void.self)
        let next = Task {
            try await gate.value(for: Key(name: "cancelled", observed: { observed.yield() })) { await worker.run() }
        }
        for await _ in queued { break }
        next.cancel()
        do { _ = try await next.value; XCTFail("cancelled queued worker got a result") }
        catch is CancellationError {}
        await worker.release()
        _ = try await first.value
        let count = await worker.counts()
        XCTAssertEqual(count.1, 1)
    }
}
