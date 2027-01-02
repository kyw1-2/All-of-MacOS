import AOMCore
import Combine
@testable import AllOfMacOS
import XCTest

/// A delayed catch-up follows the original rule, not just a reusable ID.
@MainActor
final class LateAutomationIntentTests: XCTestCase {
    private final class Quiet: SystemSignalProvider {
        func start(_ needs: Set<SignalSource>, emit: @escaping (SystemSignal) -> Void) {}
        func stop() {}
    }

    private func check(expected: Int, edit: (SystemTriggerMonitor, Trigger) -> Void) throws {
        let suite = "LateAutomationIntentTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let now = Date(), calendar = Calendar.current
        // A different minute from now, with a known due time since the checkpoint.
        let parts = calendar.dateComponents([.hour, .minute], from: now)
        let hour = try XCTUnwrap(parts.hour), minute = ((try XCTUnwrap(parts.minute)) + 30) % 60
        var rule = Trigger(name: "Fixture", input: .systemEvent(.daily(hour: hour, minute: minute)))
        rule.runsWhenMissed = true
        rule.actions = [TriggerAction(actionType: .playPause)]
        let seen = [rule.id: ScheduleMemory.Seen(time: "\(hour):\(minute)", since: now.addingTimeInterval(-172800))]
        defaults.set(try JSONEncoder().encode(seen), forKey: SystemTriggerMonitor.seenKey)
        var callbacks: [() -> Void] = [], activated: [UUID] = []
        let monitor = SystemTriggerMonitor(provider: Quiet(), defaults: defaults, execute: { id, _ in
            activated.append(id)
        }, scheduler: { delay, work in
            XCTAssertEqual(delay, SystemTriggerMonitor.lateDelay)
            callbacks.append(work)
        })
        defer { monitor.unregisterAll() }
        monitor.registerTriggers([rule])
        let original = try XCTUnwrap(callbacks.first)
        edit(monitor, rule)
        original()
        original() // a delivered ticket is consumed even if a callback is repeated
        XCTAssertEqual(activated, Array(repeating: rule.id, count: expected))
    }

    func testUnchangedRegistrationKeepsExactlyOneDelivery() throws {
        try check(expected: 1) { monitor, rule in monitor.registerTriggers([rule]) }
    }

    func testOptingOutCancelsTheOutstandingCatchUp() throws {
        try check(expected: 0) { monitor, original in
            var changed = original
            changed.runsWhenMissed = false
            monitor.registerTriggers([changed])
        }
    }

    func testChangingActionsCancelsRatherThanRunningTheNewAction() throws {
        try check(expected: 0) { monitor, original in
            var changed = original
            changed.actions = []
            monitor.registerTriggers([changed])
        }
    }

    func testRemovingAndRestoringTheSameRuleDoesNotReviveTheTicket() throws {
        try check(expected: 0) { monitor, rule in
            monitor.unregisterAll()
            monitor.registerTriggers([rule])
        }
    }
}

@MainActor
final class LocalServerScanOrderingTests: XCTestCase {
    private func row(_ port: UInt16) -> LocalServer {
        LocalServer(pid: 501, started: UInt64(port), name: "test-\(port)", ports: [],
                    folder: nil, isSystem: false, isProtected: false)
    }

    func testStopRefreshesJoinOneFreshPassAndDiscardTheOldSnapshot() async throws {
        let old = row(1001), new = row(1002), model = LocalServersModel()
        let scanning = expectation(description: "first scan is reading")
        let requested = expectation(description: "two post-change requests are waiting")
        requested.expectedFulfillmentCount = 2
        var finish: CheckedContinuation<[LocalServer], Never>?
        var scans = 0, published: [[LocalServer]] = []
        let observation = model.$servers.dropFirst().sink { published.append($0) }
        defer { observation.cancel() }
        let read: @MainActor () async -> [LocalServer] = {
            scans += 1
            guard scans == 1 else { return [new] }
            return await withCheckedContinuation { continuation in
                finish = continuation
                scanning.fulfill()
            }
        }
        let poll = Task { @MainActor in await model.refresh(afterChange: false, scan: read) }
        await fulfillment(of: [scanning], timeout: 3)
        func askAfterChange() -> Task<Void, Never> {
            Task { @MainActor in
                requested.fulfill()
                await model.refresh(afterChange: true, scan: read)
            }
        }
        let stopped1 = askAfterChange(), stopped2 = askAfterChange()
        await fulfillment(of: [requested], timeout: 3)
        try XCTUnwrap(finish).resume(returning: [old])
        await poll.value
        await stopped1.value
        await stopped2.value
        XCTAssertEqual(scans, 2, "one old read, one shared post-change read")
        XCTAssertEqual(published, [[new]], "never publish a pre-stop result")
    }

    func testCancelledWindowDoesNotPublishAnUnfinishedScan() async throws {
        let model = LocalServersModel(), started = expectation(description: "scanning")
        var finish: CheckedContinuation<[LocalServer], Never>?
        let poll = Task { @MainActor in
            await model.refresh(afterChange: false) {
                await withCheckedContinuation { continuation in
                    finish = continuation
                    started.fulfill()
                }
            }
        }
        await fulfillment(of: [started], timeout: 3)
        poll.cancel()
        try XCTUnwrap(finish).resume(returning: [row(1001)])
        await poll.value
        XCTAssertFalse(model.hasRead)
        XCTAssertTrue(model.servers.isEmpty)
    }
}
