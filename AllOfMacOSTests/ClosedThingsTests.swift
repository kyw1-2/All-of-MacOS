import AOMCore
import XCTest
@testable import AllOfMacOS

/// 9.4: opening again what was closed last.
final class ClosedThingsTests: XCTestCase {
    private let pages = ClosedThings.App(bundleID: "pages", name: "Pages", url: URL(fileURLWithPath: "/Applications/Pages.app"))
    private let finder = ClosedThings.App(bundleID: "finder", name: "Finder", url: URL(fileURLWithPath: "/Finder.app"))
    private let start = Date(timeIntervalSinceReferenceDate: 1000)
    private func file(_ name: String) -> URL { URL(fileURLWithPath: "/tmp/\(name)") }

    @MainActor
    func testClearRejectsWindowAndQuitNoticesAlreadyInFlight() {
        let watcher = ClosedThingsWatcher()
        let earlier = watcher.generation
        watcher.forgetAll()
        watcher.update(ifCurrent: earlier) { $0.closed(file("old"), in: pages, at: start) }
        watcher.update(ifCurrent: earlier) { $0.quit(pages, at: start) }
        XCTAssertTrue(watcher.closed.things.isEmpty)
        watcher.update(ifCurrent: watcher.generation) { $0.closed(file("new"), in: pages, at: start) }
        XCTAssertEqual(watcher.closed.things.first?.documents, [file("new")])
    }

    func testWindowTitleBurstLeavesOnlyOneReadWaiting() {
        let read = ClosedThingsWatcher.PendingRead()
        XCTAssertTrue(read.schedule())
        for _ in 0..<1000 { XCTAssertFalse(read.schedule()) }
        read.begin()
        XCTAssertTrue(read.schedule())
    }

    func testTheLastOneComesFirstAndGoesOnce() {
        var closed = ClosedThings()
        closed.closed(file("a"), in: pages, at: start)
        closed.closed(file("b"), in: finder, at: start + 10)
        XCTAssertEqual(closed.take()?.documents, [file("b")])
        XCTAssertEqual(closed.take()?.documents, [file("a")])
        XCTAssertNil(closed.take())
    }

    func testAnAppTakesTheWindowsItClosedOnItsWayOut() {
        var closed = ClosedThings()
        closed.closed(file("earlier"), in: pages, at: start)
        closed.closed(file("folder"), in: finder, at: start + 99)
        closed.closed(file("front"), in: pages, at: start + 100)
        closed.closed(file("behind"), in: pages, at: start + 100.2)
        closed.quit(pages, at: start + 101)
        let app = closed.take()
        XCTAssertEqual(app?.isApp, true)
        XCTAssertEqual(Set(app?.documents ?? []), [file("front"), file("behind")])
        XCTAssertEqual(closed.things.map(\.documents), [[file("folder")], [file("earlier")]])
    }

    func testWhatIsOpenAgainIsNoLongerClosed() {
        var closed = ClosedThings()
        closed.closed(file("a"), in: pages, at: start)
        closed.quit(pages, at: start + 100)
        closed.launched("pages")
        XCTAssertEqual(closed.things.map(\.isApp), [false], "its window was closed before, by itself")
        closed.opened(file("a"))
        XCTAssertTrue(closed.things.isEmpty)
        closed.closed(file("a"), in: pages, at: start)
        closed.closed(file("a"), in: pages, at: start + 1)
        XCTAssertEqual(closed.things.count, 1)
    }

    func testOnlyTheLastTwentyAreKept() {
        var closed = ClosedThings()
        for number in 0..<30 { closed.closed(file("\(number)"), in: finder, at: start + Double(number)) }
        XCTAssertEqual(closed.things.count, ClosedThings.limit)
        XCTAssertEqual(closed.things.first?.documents, [file("29")])
    }

    @MainActor func testTheCommandHasItsPlaceAmongTheKeys() {
        for command in EverydayCommand.allCases {
            XCTAssertEqual(EverydayCommand(itemID: command.itemID), command)
            XCTAssertEqual(AOMKey.row(command.itemID).title, command.title)
            XCTAssertFalse(command.detail.isEmpty)
        }
        XCTAssertNil(EverydayCommand(itemID: "everyday.nothing"))
        XCTAssertNil(EverydayCommand(itemID: "reopenLast"))
    }
}
