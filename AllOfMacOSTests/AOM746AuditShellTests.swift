import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 7.46 audit, app shell and services: defects found by reading the code.
@MainActor
final class AOM746AuditShellTests: XCTestCase {
    private func source(_ path: String) throws -> String {
        try String(contentsOf: AOMSourceTree.repository.appendingPathComponent(path), encoding: .utf8)
    }

    /// A save that leaves out `enabled` must not switch an existing automation off.
    func testSavingWithoutEnabledKeepsAnExistingTriggerAsItWas() {
        XCTAssertTrue(AutomationMCP.namedTriggerEnabled(argument: nil, existing: true))
        XCTAssertFalse(AutomationMCP.namedTriggerEnabled(argument: nil, existing: false))
    }

    func testAnExplicitEnabledFlagAlwaysWins() {
        XCTAssertFalse(AutomationMCP.namedTriggerEnabled(argument: false, existing: true))
        XCTAssertTrue(AutomationMCP.namedTriggerEnabled(argument: true, existing: false))
    }

    func testANewTriggerStartsDisabledUnlessAskedOtherwise() {
        XCTAssertFalse(AutomationMCP.namedTriggerEnabled(argument: nil, existing: nil))
        XCTAssertTrue(AutomationMCP.namedTriggerEnabled(argument: true, existing: nil))
    }

    func testTheSaveHandlerUsesTheExistingStateWhenTheFlagIsOmitted() throws {
        let mcp = try source("AllOfMacOS/Services/AutomationMCP.swift")
        XCTAssertTrue(mcp.contains("Self.namedTriggerEnabled(argument: args[\"enabled\"], existing: matches.first?.isEnabled)"))
    }

    /// A failed restart must say so, not do nothing.
    func testAFailedRestartIsReportedToTheUser() throws {
        let delegate = try source("AllOfMacOS/App/AppDelegate.swift")
        XCTAssertTrue(delegate.contains("GestureHUD.shared.show(title: \"Restart Didn't Start\""))
    }

    /// An unreadable master is copied aside once; a backup that replaces it is
    /// written back so the next launch does not copy the same file again.
    func testABackupThatReplacesAnUnreadableMasterIsWrittenBack() throws {
        let presets = try source("AllOfMacOS/Services/PresetManager.swift")
        XCTAssertTrue(presets.contains("let fromBackup = Self.loadLatestBackup()"))
        XCTAssertTrue(presets.contains("if let fromBackup, !masterWritesBlocked, let data = try? PresetCodec.encode(fromBackup)"))
    }
}
