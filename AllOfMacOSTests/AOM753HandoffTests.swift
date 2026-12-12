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
}
