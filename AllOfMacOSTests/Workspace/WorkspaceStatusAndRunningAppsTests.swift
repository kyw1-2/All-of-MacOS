import AOMCore
import CoreGraphics
import XCTest
@testable import AllOfMacOS

/// These observations are pure fixtures: there is no running-app, window
/// server, accessibility, defaults, or installed-app access on the runner.
final class WorkspaceStatusAndRunningAppsTests: XCTestCase {
    private let then = Date(timeIntervalSince1970: 20)

    private func instance(pid: pid_t, id: String? = "com.example.mail", name: String = "Mail",
                          path: String = "/Applications/Mail.app", date: Date? = nil) -> PaletteRunningApps.Instance {
        .init(id: .init(bundleID: id, pid: pid), name: name,
              url: URL(fileURLWithPath: path), launchDate: date ?? then)
    }

    func testWorkspaceShowsNeitherFirstRunPromptNorSuggestionBesideDeletedOrLegacyRun() {
        let legacy = GestureEvent(gesture: "F8", timestamp: then, fired: true)
        let deleted = GestureEvent(gesture: "F9", timestamp: then, fired: true, triggerID: UUID())
        let detected = GestureEvent(gesture: "F10", timestamp: then, fired: false)
        for events in [[legacy], [deleted], [legacy, deleted, detected]] {
            // Status attribution can be absent while Continue still has runs.
            XCTAssertNil(WorkspaceRunIndex(triggers: [], events: events).latest)
            let history = WorkspaceAutomationOnboarding.hasAutomation(
                triggerCount: 0, hasRecordedRun: events.contains(where: \.fired), hasHistoricalRun: false
            )
            XCTAssertTrue(history)
            XCTAssertFalse(WorkspaceAutomationOnboarding.showsSuggestion(hasAutomation: history, setupShown: false))
        }
        XCTAssertTrue(WorkspaceAutomationOnboarding.hasAutomation(
            triggerCount: 0, hasRecordedRun: false, hasHistoricalRun: true), "The recent ring may have rolled over")
        XCTAssertTrue(WorkspaceAutomationOnboarding.hasAutomation(
            triggerCount: 1, hasRecordedRun: false, hasHistoricalRun: false), "Disabled or never-run triggers still exist")
        let firstRun = WorkspaceAutomationOnboarding.hasAutomation(
            triggerCount: 0, hasRecordedRun: detected.fired, hasHistoricalRun: false)
        XCTAssertFalse(firstRun)
        XCTAssertFalse(WorkspaceAutomationOnboarding.showsSuggestion(hasAutomation: firstRun, setupShown: true))
        XCTAssertTrue(WorkspaceAutomationOnboarding.showsSuggestion(hasAutomation: firstRun, setupShown: false))
    }

    func testRunningRowsDeduplicateOnlyExactBundleAndPIDAndKeepStableLaunchHistory() {
        let main = instance(pid: 42)
        let duplicate = instance(pid: 42, name: "Alternate label", path: "/Sample/Other.app")
        let copy = instance(pid: 43)
        let namesake = instance(pid: 44, id: "com.example.alt", path: "/Sample/Mail.app")
        let reusedPID = instance(pid: 42, id: "com.example.new", path: "/Sample/New.app")
        let unknown = instance(pid: 45, id: nil)
        let empty = instance(pid: 45, id: "")
        let invalid = instance(pid: 0)

        let apps = PaletteRunningApps([main, duplicate, copy, namesake, reusedPID, unknown, empty, invalid]).instances
        XCTAssertEqual(apps, [main, copy, namesake, reusedPID, unknown])
        XCTAssertEqual(Set(apps.map(\.rowID)).count, apps.count)
        XCTAssertEqual(main.learningID, copy.learningID)
        XCTAssertNotEqual(main.rowID, copy.rowID)
        XCTAssertNotEqual(main.rowID, instance(pid: 42, date: then.addingTimeInterval(1)).rowID)
        XCTAssertTrue(main.matches(id: main.id, launchDate: then, path: main.path))
        XCTAssertFalse(main.matches(id: reusedPID.id, launchDate: then, path: main.path))
        XCTAssertFalse(main.matches(id: main.id, launchDate: then.addingTimeInterval(1), path: main.path))
        XCTAssertFalse(main.matches(id: main.id, launchDate: then, path: namesake.path))
    }

    func testVisibleWindowsCountOnlyDistinctNormalWindowsAndKeepPIDSeparate() {
        typealias Window = PaletteRunningApps.Window
        func window(_ id: CGWindowID, owner: pid_t = 42, layer: Int = 0, alpha: Double = 1,
                    size: CGSize = CGSize(width: 800, height: 600)) -> Window {
            Window(id: id, pid: owner, bounds: CGRect(origin: .zero, size: size), layer: layer, alpha: alpha)
        }
        let rows = [window(1), window(1), window(2), window(3, owner: 43), window(0),
                    window(4, owner: 44), window(5, layer: 1), window(6, alpha: 0),
                    window(7, size: CGSize(width: 10, height: 10))]
        XCTAssertEqual(PaletteRunningApps.countVisible(rows, owners: [42, 43]), [42: 2, 43: 1])
        XCTAssertEqual(PaletteRunningApps.windowLabel(2), "2 visible windows")
        XCTAssertEqual(PaletteRunningApps.windowLabel(1), "1 visible window")
        XCTAssertEqual(PaletteRunningApps.windowLabel(0), "No visible windows")
        XCTAssertEqual(PaletteRunningApps.windowLabel(nil), "Running")
    }

    func testWindowSnapshotDoesNotTurnIncompleteMetadataIntoZeroWindows() {
        let bounds = CGRect(x: 0, y: 0, width: 400, height: 300).dictionaryRepresentation
        let complete: [String: Any] = [kCGWindowOwnerPID as String: pid_t(42), kCGWindowLayer as String: 0,
                                       kCGWindowNumber as String: CGWindowID(1), kCGWindowAlpha as String: 1.0,
                                       kCGWindowBounds as String: bounds]
        let unknown = [kCGWindowOwnerPID as String: pid_t(43), kCGWindowLayer as String: 0]
        XCTAssertEqual(PaletteRunningApps.decodeVisibleWindowCounts([complete, unknown], owners: [42, 43, 44]),
                       [42: 1, 44: 0])
        XCTAssertNil(PaletteRunningApps.decodeVisibleWindowCounts([[kCGWindowLayer as String: 0]], owners: [42]))
    }

    func testIdleSuggestionsFilterRunningCopiesOnceBeforeRankingButNotTypedLaunches() {
        typealias App = PaletteApplications.App
        func app(_ label: String, _ path: String) -> App { App(name: label, url: URL(fileURLWithPath: path)) }
        let mail = instance(pid: 42)
        let replaced = instance(pid: 43, id: "old.bundle", path: "/Applications/Replaced.app")
        let installed = app("Mail", mail.path)
        let alias = app("Mail alias", "/Sample/Mail Alias.app")
        let independent = app("Mail", "/Applications/Other/Mail.app")
        let replacement = app("Replaced", replaced.path)
        let fillers = (1...4).map { app("Habit \($0)", "/Applications/Habit\($0).app") }
        let apps = [installed, alias, independent, replacement] + fillers
        var knowledge = PaletteKnowledge()
        for (index, candidate) in apps.enumerated() {
            for _ in 0..<(apps.count + 2 - index) {
                knowledge.record(itemID: "app.\(candidate.url.path)", query: candidate.name, now: then)
            }
        }
        let suggested = PaletteRunningApps.suggestions(
            in: apps, runningCopies: [mail.path: [mail.id], replaced.path: [replaced.id]], knowledge: knowledge, now: then,
            key: { $0 == alias.url ? mail.path : $0.path },
            bundleID: { $0 == replacement.url ? "new.bundle" : mail.id.bundleID }
        )
        XCTAssertEqual(suggested, [independent, replacement] + Array(fillers.prefix(3)))
        XCTAssertEqual(PaletteApplications.matching("Mail", in: apps).first, installed)
        XCTAssertTrue(PaletteApplications.matching("Mail", in: apps).contains(independent))
    }
}
