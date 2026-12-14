import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 7.42.1: the 7.42.0 UI/UX and startup report — P0 (the launch trim held
/// the main thread while it classified old clipboard items) and its first UI
/// batch, U01 to U04.
@MainActor
final class AOM7421Tests: XCTestCase, AOMSourceReading {
    // MARK: P0 — the launch sweep

    func testTheLaunchTrimClassifiesOldItemsOffTheMainThread() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("AOM7421-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let launch = Date()
        let writer = ClipboardStore(directory: directory, now: { launch.addingTimeInterval(-48 * 3_600) })
        await writer.ready()
        let secret = try XCTUnwrap(writer.createTextItem("deploy token ghp_" + String(repeating: "a1", count: 12)))
        let plain = try XCTUnwrap(writer.createTextItem("meeting notes for Thursday"))
        await writer.flush()

        // As after a relaunch: no verdicts yet, and the classifier is held
        // until the test has looked at the store.
        let intelligence = ClipboardIntelligence.shared
        intelligence.forgetClasses()
        let original = intelligence.classifier
        let gate = DispatchSemaphore(value: 0)
        intelligence.classifier = { entry in gate.wait(); gate.signal(); return original(entry) }
        defer { intelligence.classifier = original }

        let store = ClipboardStore(directory: directory, now: { launch })
        await store.ready()
        XCTAssertTrue(store.isSweepingSecrets, "the old items are classified in the background")
        XCTAssertEqual(Set(store.entries.map(\.id)), [secret.id, plain.id], "the load returned before any verdict")
        gate.signal()
        await store.finishSecretSweep()
        XCTAssertFalse(store.isSweepingSecrets)
        XCTAssertEqual(store.entries.map(\.id), [plain.id], "the 48-hour-old secret leaves once its verdict is in")
    }

    // MARK: U01 — the empty shelf names only the ways that are on

    func testTheEmptyShelfNamesOnlyTheGesturesThatAreOn() throws {
        XCTAssertEqual(FilesShelfSection.emptyMessage(shake: false, shift: false, edge: false),
                       "Empty. Drop files here, or choose Add Files…")
        XCTAssertEqual(FilesShelfSection.emptyMessage(shake: true, shift: false, edge: false),
                       "Empty. Drop files here, or shake while dragging to open the shelf.")
        XCTAssertEqual(FilesShelfSection.emptyMessage(shake: true, shift: true, edge: false),
                       "Empty. Drop files here, or shake while dragging or press ⇧ while dragging to open the shelf.")
        XCTAssertEqual(FilesShelfSection.emptyMessage(shake: false, shift: false, edge: true),
                       "Empty. Drop files here, or drag to a screen edge to open the shelf.")
        for shake in [false, true] {
            XCTAssertEqual(FilesShelfSection.emptyMessage(shake: shake, shift: false, edge: false).contains("shake"), shake)
        }
        let sections = try source("AllOfMacOS/Views/Files/FilesPageSections.swift")
        XCTAssertFalse(sections.contains("\"Empty. Drop files here, or shake while dragging.\""))
        XCTAssertTrue(sections.contains("actionTitle: \"Add Files…\", action: chooseFiles"))
    }

    // MARK: U04 — Settings' sidebar names fit

    func testSettingsSidebarNamesFitAndKeepTheirFullTitles() {
        XCTAssertEqual(SettingsCategory.windows.sidebarTitle, "Windows")
        XCTAssertEqual(SettingsCategory.input.sidebarTitle, "Typing")
        XCTAssertEqual(SettingsCategory.windows.title, "Windows & Gestures", "the pane's title keeps the full name")
        XCTAssertEqual(SettingsCategory.input.title, "Typing & Input")
        XCTAssertTrue(SettingsCategory.allCases.allSatisfy { $0.sidebarTitle.count <= "Permissions".count },
                      "no sidebar name is longer than the longest that fit at 900 pt")
        let names = SettingsCategory.allCases.map(\.sidebarTitle)
        XCTAssertEqual(Set(names).count, names.count)
    }
}
