import AOMCore
import Combine
import XCTest
@testable import AllOfMacOS

final class SystemToolsSurfaceTests: XCTestCase {
    func testGroupingAndPinOrderMatchTheCatalogAcrossCategoriesAndGlobalSearch() {
        // Exclude a simulated unavailable item without probing this Mac.
        let available = SystemToolCatalog.all.filter { !$0.retired && $0.id != .brightness }
        let favorites: [SystemToolID] = [.brightness, .dockAutoHide, .resolution, .darkMode]
        let scopes: [SystemToolGroup?] = [nil] + SystemToolGroup.allCases.map { Optional($0) }
        for scope in scopes {
            for term in ["", "display", "power", "network", "screenshot", "No matching tool 255"] {
                let result = SystemToolsProjection(available: available, favorites: favorites, selected: scope, term: term)
                let matches = available.filter {
                    (!term.isEmpty || scope == nil || $0.group == scope) && $0.matches(term)
                }
                let pins = favorites.filter { id in matches.contains { $0.id == id } }
                XCTAssertEqual(result.pinned.map(\.id), pins)
                let unpinned = matches.filter { !pins.contains($0.id) && (!term.isEmpty || $0.groupedInto == nil) }
                XCTAssertEqual(result.count, pins.count + unpinned.count)
                let groups = SystemToolGroup.allCases.filter { group in
                    unpinned.contains { $0.group == group } ||
                    (group == .power && term.isEmpty && (scope == nil || scope == .power))
                }
                XCTAssertEqual(result.groups.map { $0.group }, groups)
                for entry in result.groups {
                    XCTAssertEqual(entry.tools.map(\.id), unpinned.filter { $0.group == entry.group }.map(\.id))
                }
            }
        }
    }

    func testCategoriesSurviveSearchAndPinsButDoNotAdvertiseUnavailableTools() {
        let available = SystemToolCatalog.all.filter { $0.id == .darkMode || $0.id == .resolution }
        let empty = SystemToolsProjection(available: available, favorites: [.darkMode], selected: nil, term: "no such tool")
        XCTAssertEqual(empty.count, 0)
        XCTAssertEqual(empty.categories, [.toggles, .display, .power])
        let pinned = SystemToolsProjection(available: available, favorites: [.darkMode, .darkMode, .homebrew], selected: nil, term: "")
        XCTAssertEqual(pinned.count, 2)
        XCTAssertEqual(pinned.categories, empty.categories)
        let removed = SystemToolsProjection(available: available, favorites: [], selected: .homebrew, term: "")
        XCTAssertTrue(removed.categories.contains(.homebrew), "Keep the selected category until the person leaves it")
        XCTAssertEqual(removed.count, 0)
    }

    @MainActor
    func testResultRetryCannotReplayReplacedDismissedOrBusyTool() {
        let at = Date(timeIntervalSince1970: 1_800_000_000)
        let result = SystemToolsModel.ToolResult(tool: .darkMode, message: "Changed", succeeded: true, date: at)
        let replacement = SystemToolsModel.ToolResult(tool: .darkMode, message: "Changed", succeeded: true,
                                                       date: at.addingTimeInterval(1))
        XCTAssertTrue(result.canRepeat(current: result, running: [.brightness]))
        XCTAssertFalse(result.canRepeat(current: replacement, running: []))
        XCTAssertFalse(result.canRepeat(current: nil, running: []))
        XCTAssertFalse(result.canRepeat(current: result, running: [.darkMode]))
    }

    @MainActor
    func testUnknownValuesAndPickerDoNotAnnounceFalseToggleStates() {
        XCTAssertTrue(SystemToggleTile.exposesToggle(.lowPower, state: .off()))
        XCTAssertTrue(SystemToggleTile.exposesToggle(.lowPower, state: .on()))
        XCTAssertFalse(SystemToggleTile.exposesToggle(.lowPower, state: .value("Unavailable")))
        XCTAssertFalse(SystemToggleTile.exposesToggle(.lowPower, state: nil))
        XCTAssertFalse(SystemToggleTile.exposesToggle(.bluetooth, state: .on("Connected")))
        // The switch says On and Off; what else there is to say stays (9.5.4).
        XCTAssertNil(SystemToggleTile.words("On", besideSwitch: true))
        XCTAssertNil(SystemToggleTile.words("Off", besideSwitch: true))
        XCTAssertEqual(SystemToggleTile.words("Until 5:00 PM", besideSwitch: true), "Until 5:00 PM")
        XCTAssertEqual(SystemToggleTile.words("Off", besideSwitch: false), "Off")
    }

    /// 9.2: a second more of uptime and a few pages of memory are no news.
    @MainActor
    func testTheSameFiguresAreToldOnce() {
        let monitor = SystemStatusMonitor(), chart = SystemStatusMonitor(showsChart: true)
        var told = 0, drawn = 0
        let a = monitor.objectWillChange.sink { told += 1 }, b = chart.objectWillChange.sink { drawn += 1 }
        defer { a.cancel(); b.cancel() }
        var next = SystemStatusMonitor.Snapshot()
        next.cpuPercent = 12.1
        next.memory = .init(used: 8_000_000_000, total: 16_000_000_000, pressureLevel: 1)
        next.uptime = 3_600
        monitor.publish(next); chart.publish(next)
        XCTAssertEqual(told, 1)
        next.cpuPercent = 12.4
        next.memory = .init(used: 8_010_000_000, total: 16_000_000_000, pressureLevel: 1)
        next.uptime = 3_602
        next.cpuSampledAt = Date()
        next.cpuSamples = [.init(start: Date(), end: Date(), percent: 12.4)]
        monitor.publish(next); chart.publish(next)
        XCTAssertEqual(told, 1)
        XCTAssertEqual(monitor.cpuPercent, 12.4, "kept all the same")
        XCTAssertEqual(drawn, 2, "the chart shows each reading")
        next.memory = .init(used: 8_010_000_000, total: 16_000_000_000, pressureLevel: 2)
        monitor.publish(next)
        XCTAssertEqual(told, 2)
    }

    @MainActor
    func testOnlyVisibleFiguresObserveSensorReadings() {
        let monitor = SystemStatusMonitor { previous, _ in
            var snapshot = previous
            snapshot.uptime += 60
            return .init(snapshot: snapshot, ticks: nil)
        }
        let subject = SystemToolsReadings(monitor: monitor)
        var catalogUpdates = 0, stripUpdates = 0
        let catalog = subject.objectWillChange.sink { catalogUpdates += 1 }
        let strip = monitor.objectWillChange.sink { stripUpdates += 1 }
        defer {
            subject.update(visible: false, showingStrip: false)
            catalog.cancel()
            strip.cancel()
        }
        subject.update(showingStrip: true)
        XCTAssertFalse(subject.running)
        subject.update(visible: true, showingStrip: false)
        XCTAssertFalse(subject.running)
        subject.update(showingStrip: true)
        XCTAssertTrue(subject.running)
        var snapshot = monitor.snapshot
        for _ in 0..<100 {
            snapshot.uptime += 60
            monitor.publish(snapshot)
        }
        XCTAssertEqual(stripUpdates, 100)
        XCTAssertEqual(catalogUpdates, 0)
        subject.update(showingStrip: false)
        XCTAssertFalse(subject.running)
        subject.update(visible: false, showingStrip: false)
        subject.update(showingStrip: true)
        XCTAssertFalse(subject.running)
        subject.update(visible: true, showingStrip: true)
        XCTAssertTrue(subject.running)
    }
}
