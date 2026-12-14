import AOMCore
import Darwin
import Foundation
import XCTest
@testable import AllOfMacOS

/// 7.53: defects found by the 7.46 audit and left open.
@MainActor
final class AOM753HandoffTests: XCTestCase, AOMSourceReading {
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

}
