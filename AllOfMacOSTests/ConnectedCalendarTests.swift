import AOMCore
import Combine
import XCTest
@testable import AllOfMacOS

@MainActor
final class ConnectedCalendarTests: XCTestCase {
    func testRevocationClearsLauncherTodayAndContextAndDropsLateMeetingRead() async throws {
        let now = Date()
        let event = PaletteSchedule.Event(id: "one", title: "Lecture", start: now, end: now.addingTimeInterval(3600),
                                          isAllDay: false, calendar: "Fixture", location: nil, meetingLink: nil)
        var access = PaletteSchedule.Access.granted
        let entered = expectation(description: "Meeting read in progress")
        var pending: CheckedContinuation<[PaletteSchedule.Event], Never>?
        var pause = false
        let schedule = PaletteSchedule(permission: { access }, reader: { _, _ in
            if !pause { return [event] }
            return await withCheckedContinuation { pending = $0; entered.fulfill() }
        })
        let today = AOMTodaySource(schedule: schedule)
        let loaded = expectation(description: "Launcher and Today read the same class")
        loaded.expectedFulfillmentCount = 2
        let week = schedule.$events.compactMap { $0 }.first().sink { _ in loaded.fulfill() }
        let day = today.$events.filter { !$0.isEmpty }.first().sink { _ in loaded.fulfill() }
        defer { week.cancel(); day.cancel() }
        schedule.load(now: now)
        today.refresh(now: now)
        await fulfillment(of: [loaded], timeout: 3)
        let item = try XCTUnwrap(AOMTodayBoard.rows(events: today.events, now: now).first)
        XCTAssertEqual(today.event(of: item), event)
        XCTAssertEqual(schedule.events?.first, event)
        XCTAssertTrue(AOMContextState.isClassSoon(today.events, now: now))

        pause = true
        let range = MeetingAlerts.feedRange(now: now)
        let read = Task { await schedule.events(from: range.start, to: range.end) }
        await fulfillment(of: [entered], timeout: 3)
        access = .denied
        schedule.checkAccess()
        XCTAssertNil(schedule.events)
        XCTAssertEqual(schedule.totalCount, 0)
        XCTAssertNil(schedule.loadedAt)
        XCTAssertNil(today.event(of: item))
        XCTAssertNil(today.loadedAt)
        XCTAssertFalse(AOMContextState.isClassSoon(today.events, now: now))

        pause = false
        access = .granted
        schedule.checkAccess()
        pending?.resume(returning: [event])
        let stale = await read.value
        XCTAssertNil(stale)
        let current = await schedule.events(from: range.start, to: range.end)
        XCTAssertEqual(MeetingAlerts.next(current ?? [], now: now, window: 3600), event)
    }
}
