import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 7.42.1: the 7.42.0 UI/UX and startup report — P0 (the launch trim held
/// the main thread while it classified old clipboard items) and its first UI
/// batch, U01 to U04.
@MainActor
final class AOM7421Tests: XCTestCase {
    private func source(_ path: String) throws -> String {
        try String(contentsOf: AOMSourceTree.repository.appendingPathComponent(path), encoding: .utf8)
    }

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

    func testTheTrimNoLongerClassifiesOnTheMainThreadAtLaunch() throws {
        let store = try source("AllOfMacOS/Services/ClipboardStore.swift")
        let load = store.components(separatedBy: "private func loadFromDisk() async {")[1]
            .components(separatedBy: "nonisolated static func isTransientStorageFailure")[0]
        let sweep = try XCTUnwrap(load.range(of: "startSecretSweep()"))
        let trim = try XCTUnwrap(load.range(of: "        trim()\n"))
        XCTAssertLessThan(sweep.lowerBound, trim.lowerBound, "the sweep starts before the launch trim, so the trim defers")
        XCTAssertTrue(store.contains("isSecret = { intelligence.cachedClass($0) == .secret }"))
        let intelligence = try source("AllOfMacOS/Services/ClipboardIntelligence.swift")
        XCTAssertTrue(intelligence.contains("await Task.detached(priority: .utility)"))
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

    // MARK: U02 — sidebar group titles in guide ink

    func testSidebarGroupTitlesUseGuideInk() throws {
        let shell = try source("AllOfMacOS/Views/MainShell.swift")
        XCTAssertTrue(shell.contains("} header: { sectionHeader(group.rawValue) }"))
        XCTAssertTrue(shell.contains("} header: { sectionHeader(\"Favorites\") }"))
        XCTAssertTrue(shell.contains("Text(title).foregroundStyle(AOMColor.textGuide)"))
        XCTAssertFalse(shell.contains("Section(group.rawValue)"))
        // Guide ink over the sidebar's measured greys (246 light, 56 dark).
        XCTAssertGreaterThanOrEqual(Self.contrast(ink: 0, alpha: 0.62, over: 246), 4.5)
        XCTAssertGreaterThanOrEqual(Self.contrast(ink: 255, alpha: 0.64, over: 56), 4.5)
    }

    private static func contrast(ink: Double, alpha: Double, over background: Double) -> Double {
        func luminance(_ value: Double) -> Double {
            let c = value / 255
            return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        let text = luminance(ink * alpha + background * (1 - alpha)), back = luminance(background)
        return (max(text, back) + 0.05) / (min(text, back) + 0.05)
    }

    // MARK: U03 — the panel's keys follow its open choices

    func testThePanelsKeysFollowTheOpenChoices() throws {
        let panel = try source("AllOfMacOS/Views/MenuBar/AOMMenuBarCraftPanel.swift")
        XCTAssertTrue(panel.contains("@State private var selectedOption: Int?"))
        XCTAssertTrue(panel.contains("selectedOption = commands.isEmpty ? nil : 0"), "→ moves into the first choice")
        XCTAssertTrue(panel.contains("if query.isEmpty, let commands = openCommands, !commands.isEmpty {"), "↑↓ move through the choices")
        XCTAssertTrue(panel.contains("guard let option = selectedOption, commands.indices.contains(option) else { return }"),
                      "↩ with choices open runs the highlighted choice and never the tool behind it")
        XCTAssertTrue(panel.contains("closeMenuToModule()"), "← and Esc go back to the tool row")
        XCTAssertTrue(panel.contains(".accessibilityAddTraits(selectedOption == index ? .isSelected : [])"))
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
