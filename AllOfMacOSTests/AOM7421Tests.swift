import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 7.42.1: the 7.42.0 UI/UX and startup report — P0 (the launch trim held
/// the main thread while it classified old clipboard items) and its first UI
/// batch, U01 to U04.
@MainActor
final class AOM7421Tests: XCTestCase {
    // MARK: P0 — the launch

    /// 9.4.1: a launch asks for no verdict of old items any more, and a copy
    /// that looks like a key is still there two days later.
    func testALaunchKeepsOldCopiesWhateverTheyLookLike() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("AOM7421-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let launch = Date()
        let writer = ClipboardStore(directory: directory, now: { launch.addingTimeInterval(-48 * 3_600) })
        await writer.ready()
        let key = try XCTUnwrap(writer.createTextItem("deploy token ghp_" + String(repeating: "a1", count: 12)))
        let plain = try XCTUnwrap(writer.createTextItem("meeting notes for Thursday"))
        await writer.flush()

        let store = ClipboardStore(directory: directory, now: { launch })
        await store.ready()
        store.poll()
        XCTAssertEqual(Set(store.entries.map(\.id)), [key.id, plain.id])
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
