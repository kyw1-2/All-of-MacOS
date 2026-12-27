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
        var handler: ((UUID, Int, Bool) -> Bool)?
        func install(_ handler: @escaping (UUID, Int, Bool) -> Bool) { self.handler = handler }
        func permitted(ask: Bool) async -> Bool { allowed }
        func pending() async -> [UUID: Int] { requests }
        func put(_ item: FileReturn) async throws {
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

    @MainActor func testNoAutomaticReplacement() async {
        let row = FileReturn(name: "Old", bookmark: Data([1]), due: now)
        let files = FileReturnFiles(key: { String(describing: $0.first) },
                                    resolve: { _ in .init(url: URL(fileURLWithPath: "/fictional/new"), bookmark: Data([2])) })
        let model = FileReturnStore(items: [row], alerts: Alerts(), files: files, now: Date.init, save: { _ in })
        if case .here = await model.find(row.id) { XCTFail("Replaced file") }
    }
}
