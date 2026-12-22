import Combine
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.0, the second half of the 8.18 performance survey: what can't be seen
/// draws nothing, and what moves by itself is read when it moves.
@MainActor
final class AOM90IdleCostTests: XCTestCase {
    private final class Source: ObservableObject {}

    /// A page of a closed, minimised or covered window rests like one behind
    /// another page, and catches up once when it can be seen (08-3).
    func testAPageInAClosedWindowFollowsNothing() {
        let navigation = AOMNavigation(history: nil, persistsLastPage: false)
        let home = navigation.activity(for: .home), capture = navigation.activity(for: .capture)
        let source = Source()
        let observation = AOMPageObservation([source.aomChanges])
        observation.follow(home)
        var redraws = 0
        let watch = observation.objectWillChange.sink { redraws += 1 }
        defer { watch.cancel() }

        source.objectWillChange.send()
        XCTAssertEqual(redraws, 1)
        navigation.windowVisible = false
        XCTAssertFalse(home.live.value)
        XCTAssertTrue(home.isActive, "the toolbar and its shortcuts keep their page")
        for _ in 0..<5 { source.objectWillChange.send() }
        XCTAssertEqual(redraws, 1, "nothing is drawn in a window nobody sees")
        navigation.selected = .capture
        XCTAssertFalse(capture.live.value, "selecting a page doesn't open the window")
        navigation.selected = .home
        navigation.windowVisible = true
        XCTAssertEqual(redraws, 2, "one redraw for all it missed")
        XCTAssertTrue(home.live.value)
        XCTAssertFalse(capture.live.value)
    }

    /// Settings, sheets and panels are never put to rest by the main window.
    func testPagesOutsideTheMainWindowAreAlwaysLive() {
        AOMPageActivity.alwaysActive.setWindowVisible(false)
        XCTAssertTrue(AOMPageActivity.alwaysActive.live.value)
    }

    /// The launcher's 25 sources: one redraw for what changed together, none
    /// while it is hidden, and the missed ones when it is back (11-1).
    func testLauncherDrawsOncePerTurnAndRestsWhileHidden() {
        let sources = PassthroughSubject<PaletteRowSource, Never>(), visibility = PassthroughSubject<Bool, Never>()
        let signal = PaletteRowSignal([sources.eraseToAnyPublisher()], visibility: visibility.eraseToAnyPublisher())
        var changes: [Set<PaletteRowSource>] = []
        let watch = signal.changes.sink { changes.append($0) }
        defer { watch.cancel() }
        func turn() {
            let turned = expectation(description: "a turn of the main loop")
            DispatchQueue.main.async { turned.fulfill() }
            wait(for: [turned], timeout: 2)
        }

        sources.send(.rows); sources.send(.brew); sources.send(.rows)
        XCTAssertTrue(changes.isEmpty, "after the changes have landed")
        turn()
        XCTAssertEqual(changes, [[.rows, .brew]])
        visibility.send(false)
        for _ in 0..<4 { sources.send(.rows) }
        turn()
        XCTAssertEqual(changes.count, 1)
        visibility.send(true)
        turn()
        XCTAssertEqual(changes, [[.rows, .brew], [.rows]])
        visibility.send(true)
        turn()
        XCTAssertEqual(changes.count, 2, "nothing was missed")
    }

    /// Minutes beside AOM's icon move a whole number of minutes before what
    /// they count down to (11-2).
    func testMinutesAreReadWhenTheyMove() {
        let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
        func wait(_ dates: Date...) -> Double? { MenuBarStatusClock.nextMinute(after: now, towards: dates).map { $0.timeIntervalSince(now) } }
        XCTAssertNil(wait())
        XCTAssertEqual(wait(now.addingTimeInterval(18 * 60 + 20)) ?? 0, 20, accuracy: 0.11)
        XCTAssertEqual(wait(now.addingTimeInterval(18 * 60 + 20), now.addingTimeInterval(125)) ?? 0, 5, accuracy: 0.11, "the soonest")
        XCTAssertEqual(wait(now.addingTimeInterval(120)) ?? 0, 60, accuracy: 0.11, "not twice for one move")
        XCTAssertEqual(wait(now.addingTimeInterval(-30)) ?? 0, 60, accuracy: 0.11, "a meeting that has begun")
        let end = now.addingTimeInterval(1_000)
        let first = MenuBarStatusClock.nextMinute(after: now, towards: [end])
        XCTAssertEqual(first, MenuBarStatusClock.nextMinute(after: now.addingTimeInterval(7.3), towards: [end]), "asked twice, one timer")
        for elapsed in stride(from: 0.0, to: 120, by: 7) {
            let at = MenuBarStatusClock.nextMinute(after: now.addingTimeInterval(elapsed), towards: [end])!
            XCTAssertNotEqual(KeepAwakeService.remainingMinutes(until: end, now: at),
                              KeepAwakeService.remainingMinutes(until: end, now: now.addingTimeInterval(elapsed)), "the figure has moved")
        }
    }

    func testAReportAsksForEachDayOnce() {
        let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let keys = TimeTracker.dayKeys(90, now: now)
        XCTAssertEqual(keys.count, 90)
        XCTAssertEqual(Set(keys).count, 90)
        XCTAssertEqual(keys.first, TimeTracker.dayKey(now))
        XCTAssertEqual(keys, keys.sorted(by: >))
        XCTAssertEqual(TimeTracker.dayKeys(0, now: now).count, 1)
    }
}
