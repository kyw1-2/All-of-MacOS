import AOMCore
import Darwin
import Foundation
import XCTest
@testable import AllOfMacOS

/// 7.53: defects found by the 7.46 audit and left open.
@MainActor
final class AOM753HandoffTests: XCTestCase {
    private func source(_ path: String) throws -> String {
        try String(contentsOf: AOMSourceTree.repository.appendingPathComponent(path), encoding: .utf8)
    }

    // A running copy LaunchServices gives no bundle URL for is not "another copy".
    func testUninstallReadsAnUnknownBundleFromItsExecutable() {
        let app = URL(fileURLWithPath: "/Applications/Fixture.app")
        let executable = app.appendingPathComponent("Contents/MacOS/Fixture")
        XCTAssertEqual(PaletteUninstallFlow.location(bundleURL: nil, executableURL: executable),
                       PaletteAppControl.installedKey(app))
        XCTAssertEqual(PaletteUninstallFlow.location(bundleURL: app, executableURL: nil), PaletteAppControl.installedKey(app))
        XCTAssertNil(PaletteUninstallFlow.location(bundleURL: nil, executableURL: nil))
        XCTAssertNil(PaletteUninstallFlow.location(bundleURL: nil, executableURL: URL(fileURLWithPath: "/usr/local/bin/tool")))
    }

    func testOnlyACopyKnownToBeElsewhereBlocksTheUninstall() {
        let target = PaletteAppControl.installedKey(URL(fileURLWithPath: "/Applications/Fixture.app"))
        XCTAssertFalse(PaletteUninstallFlow.isOtherCopy(location: nil, target: target))
        XCTAssertFalse(PaletteUninstallFlow.isOtherCopy(location: target, target: target))
        XCTAssertTrue(PaletteUninstallFlow.isOtherCopy(location: "/Users/me/Downloads/Fixture.app", target: target))
    }

    // The conflict alert is modal and the main queue runs under it.
    func testShortcutConflictAlertNeverStacks() throws {
        XCTAssertFalse(ShortcutConflicts.isAsking)
        let text = try source("AllOfMacOS/Services/ShortcutConflicts.swift")
        XCTAssertTrue(text.contains("guard !isAsking"))
        XCTAssertTrue(text.contains("isAsking = true\n        defer { isAsking = false }\n        switch alert.runModal()"))
    }

    func testClipboardMCPSaysWhyItIsNotListening() throws {
        let message = ClipboardMCPServer.failureMessage(step: "bind", code: EADDRINUSE)
        XCTAssertTrue(message.contains("bind failed"))
        XCTAssertTrue(message.contains(String(cString: strerror(EADDRINUSE))))
        let text = try source("AllOfMacOS/Services/ClipboardMCP/ClipboardMCPServer.swift")
        for step in ["\"socket\"", "\"bind\"", "\"listen\""] { XCTAssertTrue(text.contains("failed(\(step)"), step) }
    }

    func testQuitGivesBackTheMenuBarRestriction() throws {
        let text = try source("AllOfMacOS/App/AppDelegate.swift")
        let quit = try XCTUnwrap(text.range(of: "func applicationWillTerminate"))
        let body = text[quit.upperBound...].prefix(3000)
        XCTAssertTrue(body.contains("MenuBarNativeHiding.shared.release()"))
    }

    // "Press any feature and the main window pops up": a feature window or
    // alert activates AOM through the guard, which keeps a hidden main window
    // hidden and a covered one under the window that covered it.
    func testFeatureWindowsActivateThroughTheMainWindowGuard() throws {
        let allowed: [String: Int] = [
            "AllOfMacOS/App/AppDelegate.swift": 2,          // showMainWindow, the isolated preview
            "AllOfMacOS/App/AOMPageSwitchBench.swift": -1,  // preview benchmark only
            "AOMCore/Services/AOMOverlayActivation.swift": -1,  // the guard itself
        ]
        var offenders: [String] = []
        let files = AOMSourceTree.swiftFiles()
        XCTAssertGreaterThan(files.count, 300)
        for url in files {
            let text = try String(contentsOf: url, encoding: .utf8)
            let count = text.components(separatedBy: "NSApp.activate(ignoringOtherApps: true)").count - 1
            guard count > 0 else { continue }
            let path = url.path.replacingOccurrences(of: AOMSourceTree.repository.path + "/", with: "")
            if let limit = allowed[path], limit < 0 || count <= limit { continue }
            offenders.append("\(path) ×\(count)")
        }
        XCTAssertEqual(offenders, [], "Use AOMOverlayActivation.activateForOverlay() for windows other than the main one")
        let delegate = try source("AllOfMacOS/App/AppDelegate.swift")
        let settings = try XCTUnwrap(delegate.range(of: "@objc func openSettingsWindow() {"))
        XCTAssertTrue(delegate[settings.upperBound...].prefix(200).contains("AOMOverlayActivation.activateForOverlay()"))
    }

    // Declining a reopen must not let AppKit/SwiftUI show the window anyway.
    func testReopenNeverHandsTheMainWindowBackToSwiftUI() throws {
        let delegate = try source("AllOfMacOS/App/AppDelegate.swift")
        let reopen = try XCTUnwrap(delegate.range(of: "func applicationShouldHandleReopen"))
        let body = delegate[reopen.upperBound...].prefix(900)
        XCTAssertTrue(body.contains("guard AOMOverlayActivation.shouldHandleReopen(hasVisibleWindows: flag) else { return false }"))
        XCTAssertTrue(body.contains("return !hadWindow"))
    }

    // MARK: Workspace redraws from what it shows (7.53)

    func testClipboardSummaryCountsOnceAndKeepsOnlyTheRecentDays() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let board: Set<UUID> = [UUID()]
        let entries = [
            ClipboardEntry(title: "new", createdAt: now.addingTimeInterval(-60), pinboardIDs: board, items: []),
            ClipboardEntry(title: "week", createdAt: now.addingTimeInterval(-3 * 86_400), items: []),
            ClipboardEntry(title: "old", createdAt: now.addingTimeInterval(-30 * 86_400),
                           lastCopiedAt: now.addingTimeInterval(-120), items: []),
        ]
        let summary = WorkspaceClipboardSummary(entries, now: now, headCount: 2)
        XCTAssertEqual(summary.count, 3)
        XCTAssertEqual(summary.pinned, 1)
        XCTAssertEqual(summary.created.count, 2, "a month-old item is not in the week's sparkline")
        XCTAssertEqual(summary.copied.count, 3, "copied again two minutes ago counts today")
        XCTAssertEqual(summary.head.map(\.title), ["new", "week"])
        XCTAssertEqual(AOMDailyCounts.counts(summary.created, now: now),
                       AOMDailyCounts.counts(entries.map(\.createdAt), now: now), "the same sparkline as reading every item")
    }

    func testPauseCountdownChangesTheStatusOncePerMinute() {
        XCTAssertEqual(WorkspaceStoreStatus.minutes(0), 0)
        XCTAssertEqual(WorkspaceStoreStatus.minutes(1), 1)
        XCTAssertEqual(WorkspaceStoreStatus.minutes(59), 1)
        XCTAssertEqual(WorkspaceStoreStatus.minutes(60), 1)
        XCTAssertEqual(WorkspaceStoreStatus.minutes(61), 2)
    }

    func testWorkspaceNoLongerObservesWholeStoresOrScansThemInItsBody() throws {
        let home = try source("AllOfMacOS/Views/HomeDashboardView.swift")
        for store in ["ClipboardStore.shared", "CaptureHistory.shared", "ScreenRecordingService.shared"] {
            XCTAssertFalse(home.contains("@ObservedObject private var clipboard = \(store)"))
            XCTAssertFalse(home.contains("@ObservedObject private var history = \(store)"))
            XCTAssertFalse(home.contains("@ObservedObject private var recording = \(store)"))
        }
        for scan in ["clipboard.entries.filter", "AOMDailyCounts.counts(clipboard.entries", "history.entries.filter",
                     "AOMDailyCounts.counts(history.entries", "GestureStatistics.shared.events.lazy",
                     "clipboard.entries.map", "history.entries.map", "recording.elapsedSeconds"] {
            XCTAssertFalse(home.contains(scan), "Workspace's body scans a store: \(scan)")
        }
        let cards = try source("AllOfMacOS/Views/Workspace/WorkspaceCards.swift")
        XCTAssertTrue(cards.contains("struct WorkspaceRecordingClock: View"), "the clock ticks on its own")
    }
}
