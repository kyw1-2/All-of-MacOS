import XCTest
import UserNotifications
@testable import AOMCore
@testable import AllOfMacOS

final class FileReturnPlanTests: XCTestCase {
    func testUnrelatedAlertKeepsItsPresentation() {
        XCTAssertEqual(FileReturnNotifications.originalOptions(hasText: true, sound: false, badge: false), [.list, .banner])
        XCTAssertEqual(FileReturnNotifications.originalOptions(hasText: false, sound: true, badge: true), [.sound, .badge])
    }

    func testLocalTomorrowAcrossDSTAndOverdueRows() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 7, hour: 9)))
        let tomorrow = FileReturnPlan.tomorrow(now, calendar: calendar)
        XCTAssertEqual(tomorrow.timeIntervalSince(now), 23 * 3600)
        XCTAssertEqual(calendar.component(.hour, from: tomorrow), 9)
        XCTAssertTrue(FileReturnPlan.words(tomorrow, now: now, calendar: calendar).hasPrefix("Tomorrow,"))
        let items = [FileReturn(name: "later", due: tomorrow), FileReturn(name: "soon", due: FileReturnPlan.soon(now)),
                     FileReturn(name: "past", due: now.addingTimeInterval(-86400))]
        XCTAssertEqual(FileReturnPlan.today(items, now: now, calendar: calendar).map(\.name), ["past","soon"])
        XCTAssertEqual(FileReturnPlan.soon(now).timeIntervalSince(now), 1800)
    }

    @MainActor private final class Alerts: FileReturnAlerts {
        var allowed = true
        var fail = false
        var requests = [UUID: Int]()
        var promptCount = 0
        var beforePermission: (() async -> Bool)?
        var putCancelled = false
        var handler: ((UUID, Int, Bool) -> Bool)?
        func install(_ handler: @escaping (UUID, Int, Bool) -> Bool) { self.handler = handler }
        func permitted(ask: Bool) async -> Bool {
            if ask { promptCount += 1 }
            if let beforePermission { return await beforePermission() }
            return allowed
        }
        func pending() async -> [UUID: Int] { requests }
        func put(_ item: FileReturn) async throws {
            if putCancelled { throw CancellationError() }
            if fail { throw CocoaError(.featureUnsupported) }
            requests[item.id] = item.version
        }
        func remove(_ id: UUID) { requests[id] = nil }
    }

    private let now = Date(timeIntervalSinceReferenceDate: 10000)
    private let url = URL(fileURLWithPath: "/fictional/original.pdf")
    @MainActor private func store(_ alerts: Alerts, rows: [FileReturn] = []) -> FileReturnStore {
        let files = FileReturnFiles(identity: { _ in "original" }, key: { String(decoding: $0, as: UTF8.self) },
                                    make: { _ in Data("original".utf8) },
                                    resolve: { data in
            FileReturnFiles.Target(url: URL(fileURLWithPath: "/fictional/moved.pdf"), bookmark: data)
        })
        return FileReturnStore(items: rows, alerts: alerts, files: files, now: { [now] in now }, save: { _ in })
    }

    @MainActor func testDeniedIsKeptAndCanFollowMove() async throws {
        let alerts = Alerts()
        alerts.allowed = false
        let model = store(alerts)
        let due = FileReturnPlan.soon(now)
        let result = await model.remind(url, at: due)
        XCTAssertEqual(result, .todayOnly(due))
        let row = try XCTUnwrap(model.existing(for: url))
        XCTAssertFalse(row.notifies)
        let place = await model.find(row.id)
        XCTAssertEqual(place, .here(URL(fileURLWithPath: "/fictional/moved.pdf")))
        XCTAssertEqual(model.items.first?.name, "moved.pdf")
        XCTAssertTrue(alerts.requests.isEmpty)
    }

    @MainActor func testRestoreRescheduleStaleResponseAndFinish() async throws {
        let alerts = Alerts()
        let model = store(alerts)
        model.start()
        let due = FileReturnPlan.soon(now)
        _ = await model.remind(url, at: due)
        let row = try XCTUnwrap(model.items.first)
        _ = await model.move(row.id, to: due.addingTimeInterval(1800))
        _ = await model.remind(url, at: due.addingTimeInterval(3600))
        XCTAssertEqual(alerts.requests, [row.id: 3])
        XCTAssertFalse(alerts.handler?(row.id, 1, true) ?? true)
        alerts.fail = true
        _ = await model.move(row.id, to: due)
        XCTAssertEqual(model.items.first?.version, 3)
        alerts.fail = false
        alerts.requests = [UUID(): 2]
        let restored = store(alerts, rows: model.items)
        await restored.reconcile()
        XCTAssertEqual(alerts.requests, [row.id: 3])
        restored.finish(row.id)
        XCTAssertTrue(restored.items.isEmpty)
        XCTAssertTrue(alerts.requests.isEmpty)
    }

    @MainActor func testCancelledQueuedReminderDoesNotWaitForPromptOrEditIt() async throws {
        let alerts = Alerts()
        let model = store(alerts)
        let entered = expectation(description: "first writer awaiting permission")
        var permission: CheckedContinuation<Bool, Never>?
        alerts.beforePermission = {
            await withCheckedContinuation { continuation in
                permission = continuation
                entered.fulfill()
            }
        }
        let first = Task { await model.remind(url, at: FileReturnPlan.soon(now)) }
        await fulfillment(of: [entered], timeout: 3)
        let queued = expectation(description: "second writer queued")
        let finished = expectation(description: "cancelled writer returned")
        let second = Task { @MainActor in
            queued.fulfill()
            let result = await model.remind(url, at: FileReturnPlan.soon(now).addingTimeInterval(3600))
            finished.fulfill()
            return result
        }
        await fulfillment(of: [queued], timeout: 3)
        second.cancel()
        await fulfillment(of: [finished], timeout: 3)
        alerts.beforePermission = nil
        try XCTUnwrap(permission).resume(returning: true)
        _ = await first.value
        let result = await second.value
        XCTAssertEqual(result, .failed("Cancelled."))
        XCTAssertEqual(alerts.promptCount, 1)
        let id = try XCTUnwrap(model.items.first?.id)
        XCTAssertEqual(model.items.first?.due, FileReturnPlan.soon(now))
        let moved = await model.move(id, to: FileReturnPlan.soon(now).addingTimeInterval(120))
        XCTAssertEqual(moved, .notifies(FileReturnPlan.soon(now).addingTimeInterval(120)), "cancelled waiter returned its turn")
    }

    @MainActor func testCancelledFindAndRelinkKeepExistingBookmark() async throws {
        let row = FileReturn(name: "Original", bookmark: Data("original".utf8), due: FileReturnPlan.soon(now))
        let model = store(Alerts(), rows: [row])
        let find = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await model.find(row.id)
        }
        let result = await find.value
        XCTAssertEqual(result, .missing("Cancelled."))
        let relink = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await model.relink(row.id, to: URL(fileURLWithPath: "/fictional/moved.pdf"))
        }
        let linked = await relink.value
        XCTAssertFalse(linked)
        XCTAssertEqual(model.items, [row])
    }

    @MainActor func testCancelledNotificationRepairDoesNotTurnOffReminder() async throws {
        let alerts = Alerts()
        alerts.putCancelled = true
        var row = FileReturn(name: "Original", bookmark: Data("original".utf8), due: FileReturnPlan.soon(now))
        row.notifies = true
        let model = store(alerts, rows: [row])
        await model.reconcile()
        XCTAssertEqual(model.items, [row])
        alerts.putCancelled = false
        await model.reconcile()
        XCTAssertEqual(alerts.requests[row.id], row.version)
    }

    @MainActor func testNoAutomaticReplacement() async {
        let row = FileReturn(name: "Old", bookmark: Data([1]), due: now)
        let files = FileReturnFiles(key: { String(describing: $0.first) },
                                    resolve: { _ in .init(url: URL(fileURLWithPath: "/fictional/new"), bookmark: Data([2])) })
        let model = FileReturnStore(items: [row], alerts: Alerts(), files: files, now: Date.init, save: { _ in })
        if case .here = await model.find(row.id) { XCTFail("Replaced file") }
    }
}
