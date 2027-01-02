import AppKit
import Combine
import SwiftUI
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.2 (re-review 15): the main window's frame, its sidebar and Settings.
@MainActor
final class AOM92ShellTests: XCTestCase {
    /// 15-33: a small window doesn't overrule the row size of System Settings.
    func testAChosenLargeSidebarStaysLargeInASmallWindow() {
        XCTAssertTrue(AOMSidebar.isShort(height: 640))
        XCTAssertFalse(AOMSidebar.isShort(height: 800))
        XCTAssertTrue(AOMSidebar.usesSmallRows(isShort: true, chosen: .medium))
        XCTAssertTrue(AOMSidebar.usesSmallRows(isShort: true, chosen: .small))
        XCTAssertFalse(AOMSidebar.usesSmallRows(isShort: true, chosen: .large))
        XCTAssertFalse(AOMSidebar.usesSmallRows(isShort: false, chosen: .medium))
    }

    /// 15-31: the group of the selected page folds too, and opens again for the next page chosen in it.
    func testTheGroupOfTheSelectedPageFolds() {
        var folding = AOMSidebarFolding(raw: "make")
        XCTAssertFalse(folding.isOpen(.make))
        XCTAssertTrue(folding.isOpen(.run))
        // 9.16: opened by one of its pages, it stays as it was left.
        folding.set(.make, open: true)
        XCTAssertTrue(folding.isOpen(.make))
        XCTAssertEqual(folding.raw, "")
        folding.set(.make, open: false)
        XCTAssertFalse(folding.isOpen(.make))
        folding.set(.run, open: false)
        XCTAssertEqual(folding.raw, "make,run")
        folding.set(.make, open: true)
        XCTAssertEqual(folding.raw, "run")
        XCTAssertEqual(AOMSidebarFolding(raw: "").raw, "")
    }

    /// 15-24: the search command's key follows the capture and clipboard shortcuts too.
    func testTheSearchKeyStepsAsideForAChangedClipboardShortcut() async throws {
        let model = AOMPaletteShortcutModel(), shortcuts = ClipboardShortcuts.shared
        let before = shortcuts.shortcut(for: .pause)
        defer { shortcuts.setShortcut(before, for: .pause) }
        let appState = AppState()
        model.follow(appState)
        let usual = model.shortcut
        shortcuts.setShortcut(usual, for: .pause)
        for _ in 0..<50 where model.shortcut == usual { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertNotEqual(model.shortcut, usual)
        shortcuts.setShortcut(before, for: .pause)
        for _ in 0..<50 where model.shortcut != usual { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(model.shortcut, usual)
    }

    func testAccessChecksPauseUntilAnActiveScreenHasFollowers() async throws {
        let session = NotificationCenter()
        let screen = AOMScreenUse(workspace: NotificationCenter(), session: session, locked: true)
        let asked = AOMLocked(0)
        let watch = AOMAccessWatch(screen: screen, interval: 0.05) {
            asked.withValue { $0 += 1 }
            return []
        }
        let follower = Task { await watch.follow() }
        defer { follower.cancel() }
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(asked.value, 0)
        session.post(name: Notification.Name("com.apple.screenIsUnlocked"), object: nil)
        for _ in 0..<100 where asked.value == 0 { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertGreaterThan(asked.value, 0)
        session.post(name: Notification.Name("com.apple.screenIsLocked"), object: nil)
        follower.cancel()
        await follower.value
        try await Task.sleep(for: .milliseconds(100))
        let count = asked.value
        session.post(name: Notification.Name("com.apple.screenIsUnlocked"), object: nil)
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(asked.value, count)
    }

    /// 15-18: the parts of a window that show AOM's accesses ask macOS once together.
    func testTheAccessesAreAskedForOnceForEveryPartOfTheWindow() async throws {
        let asked = AOMLocked(0), allowed = AOMLocked(false)
        let screen = AOMScreenUse(workspace: NotificationCenter(), session: NotificationCenter())
        let watch = AOMAccessWatch(screen: screen, interval: 0.05) {
            asked.withValue { $0 += 1 }
            return [.init(permission: .accessibility, status: allowed.value ? .granted : .denied),
                    .init(permission: .microphone, status: .notDetermined)]
        }
        XCTAssertNil(watch.blocking, "nothing is known yet")
        let today = Task { await watch.follow() }
        let badge = Task { await watch.follow() }
        for _ in 0..<100 where watch.entries.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(watch.missing, [.accessibility, .microphone])
        XCTAssertEqual(watch.blocking, .accessibility)
        allowed.withValue { $0 = true }
        today.cancel()
        await today.value
        for _ in 0..<100 where watch.blocking != nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(watch.missing, [.microphone], "the badge still follows")
        badge.cancel()
        await badge.value
        try await Task.sleep(for: .milliseconds(60))
        let count = asked.value
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(asked.value, count, "nobody follows")
    }

    /// 15-10: typing in an automation is no news for Today; pinning one is.
    func testTodayHearsOnlyOfWhatItShows() {
        let appState = AppState()
        var tidy = Trigger(name: "Tidy", input: .namedTrigger("tidy"))
        appState.currentPreset.triggers = [tidy]
        let state = AOMTodayState(of: appState)
        XCTAssertFalse(state.automations.isEmpty)
        XCTAssertEqual(state.engineOn, appState.globalEnabled)
        XCTAssertEqual(state.snapping.draft.zones, appState.effectiveSnapZones)
        var changes = 0
        let watch = state.objectWillChange.sink { changes += 1 }
        defer { watch.cancel() }
        tidy.name = "Tidy up"
        appState.currentPreset.triggers = [tidy]
        appState.selectedTriggerCategory = .trackpad
        appState.selectedTrigger = tidy
        XCTAssertEqual(changes, 0)
        tidy.isFavorite = true
        appState.currentPreset.triggers = [tidy]
        XCTAssertEqual(changes, 1)
        XCTAssertEqual(state.automations.pinned.map(\.name), ["Tidy up"])
        appState.currentPreset.snappingEnabled.toggle()
        XCTAssertEqual(changes, 2)
        XCTAssertEqual(state.snapping.isOn, appState.currentPreset.snappingEnabled)
    }

    /// 15-19: resizing the window a little is no news for Today.
    func testTodaysLayoutChangesOnlyAtItsSteps() {
        var seen: [AOMTodayLayout] = []
        for width in stride(from: 420, through: 1_400, by: 1) {
            let layout = AOMTodayLayout(width: CGFloat(width))
            if layout != seen.last { seen.append(layout) }
        }
        XCTAssertLessThan(seen.count, 10, "980 widths")
        XCTAssertEqual(seen.last?.actionColumns, 6, "The restored Today grid fits six quick actions in a wide window")
        XCTAssertEqual(seen.last?.listsSideBySide, true)
    }

    /// 15-11: Settings makes its rows once, and a row opens a sheet of the window.
    func testSettingsMakesItsRowsOnce() {
        let rows = SettingsRows()
        let first = rows.index.generation
        XCTAssertGreaterThan(rows.index.results(query: "", category: .general, scope: nil).sections.flatMap(\.items).count, 3)
        rows.sheet = .shortcuts
        XCTAssertEqual(rows.index.generation, first)
        rows.make()
        XCTAssertNotEqual(rows.index.generation, first, "for another language")
        XCTAssertEqual(rows.sheet, .shortcuts)
    }

    /// 15-8: "Saved" shows for a moment after the last of several changes.
    func testSavedShowsForAMomentAfterTheLastChange() async throws {
        let time = 0.4
        let flash = SettingsSavedFlash(shownFor: .seconds(time))
        XCTAssertFalse(flash.isOn)
        var shown = 0
        let watch = flash.$isOn.dropFirst().sink { if $0 { shown += 1 } }
        defer { watch.cancel() }
        for _ in 0..<5 { NotificationCenter.default.post(name: .aomSettingChanged, object: nil) }
        for _ in 0..<200 where !flash.isOn { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(flash.isOn)
        XCTAssertEqual(shown, 1, "once for five changes")
        // One more while it shows: it stays for its whole time from then on.
        try await Task.sleep(for: .milliseconds(100))
        let last = ContinuousClock.now
        NotificationCenter.default.post(name: .aomSettingChanged, object: nil)
        for _ in 0..<500 where flash.isOn { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertFalse(flash.isOn)
        XCTAssertGreaterThanOrEqual(ContinuousClock.now - last, .seconds(time - 0.02))
    }

    /// Found with 15-27: the highlight color lasted until AOM was quit.
    func testTheHighlightColorIsKeptForTheNextStart() {
        let defaults = UserDefaults.standard
        let before = defaults.string(forKey: AppState.accentKey)
        defer { defaults.set(before, forKey: AppState.accentKey) }
        AppState(navigation: AOMNavigation(history: nil, persistsLastPage: false)).chooseAccent(.green)
        XCTAssertEqual(AppState(navigation: AOMNavigation(history: nil, persistsLastPage: false)).accentColorChoice, .green)
    }

    /// 15-27: Recap's lists of the automations change with their numbers, not with every edit.
    func testRecapsListsFollowOnlyWhatTheyShow() {
        let appState = AppState(navigation: AOMNavigation(history: nil, persistsLastPage: false))
        var one = Trigger(name: "One", input: .namedTrigger("one"))
        let two = Trigger(name: "Two", input: .namedTrigger("one"))
        appState.currentPreset.triggers = [one]
        let shown = ActivityAutomationsSource(appState).shown
        XCTAssertEqual(shown.value.inputs[.otherTriggers], ActivityAutomations.Count(on: 1, all: 1))
        XCTAssertEqual(shown.value.owners[one.input.displayName], one.id)
        var changes = 0
        let watch = shown.objectWillChange.sink { changes += 1 }
        defer { watch.cancel() }
        one.name = "Renamed"
        appState.currentPreset.triggers = [one]
        XCTAssertEqual(changes, 0)
        appState.currentPreset.triggers = [one, two]
        XCTAssertEqual(changes, 1)
        XCTAssertEqual(shown.value.inputs[.otherTriggers], ActivityAutomations.Count(on: 2, all: 2))
        XCTAssertNil(shown.value.owners[one.input.displayName], "two automations have this input")
        XCTAssertEqual(StatisticsView.uniqueOwner(of: one.input.displayName, among: [one, two])?.id, nil)
    }

    /// 15-15: a tool's color is one color, so a row that shows it can be found unchanged.
    func testAToolsColorIsMadeOnce() {
        for module in AOMModule.allCases { XCTAssertEqual(module.hue, module.hue, module.title) }
        for tab in AOMMainTab.allCases {
            XCTAssertEqual(tab.identity, tab.identity, tab.title)
            XCTAssertFalse(tab.identity.symbol.isEmpty)
        }
        XCTAssertEqual(AOMModule.audio.identity.color, AOMModule.audio.hue)
        XCTAssertNotEqual(AOMModule.audio.hue, AOMModule.files.hue)
    }

    /// 15-36: clearing the statistics isn't a first start.
    func testClearingTheStatisticsKeepsThatAutomationsRan() throws {
        let suite = "com.kyw.allofmacos.tests.ran.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let stats = GestureStatistics(defaults: defaults)
        XCTAssertFalse(stats.hasFired)
        stats.reset()
        XCTAssertFalse(stats.hasFired, "nothing had run")
        stats.recordFire("swipe")
        XCTAssertTrue(stats.hasFired)
        var told: [Bool] = []
        let watch = stats.hasFiredPublisher.sink { told.append($0) }
        defer { watch.cancel() }
        stats.reset()
        XCTAssertEqual(stats.totalFired, 0)
        XCTAssertTrue(stats.hasFired)
        XCTAssertEqual(told, [true])
        XCTAssertTrue(GestureStatistics(defaults: defaults).hasFired, "at the next start too")
        XCTAssertFalse(WorkspaceEntryPolicy.needsFirstAutomation(hasTriggers: false, hasFired: stats.hasFired))
    }
}
