import XCTest
import SwiftUI
@testable import AOMCore
@testable import AllOfMacOS

/// 7.42: the 7.41.0 UI/UX specification's fixes (U-01 to U-13; U-14 and U-15,
/// tokens and localisation, are their own release): the launcher's real shortcuts, guide
/// ink on captions, the Menu Bar Items pane, the panel's keys, Settings
/// split, selection that greys with its window, dialogs that say what runs,
/// shortcuts from the Help menu and the welcome, and one spelling.
@MainActor
final class AOM742Tests: XCTestCase {
    private func source(_ path: String) throws -> String {
        try String(contentsOf: AOMSourceTree.repository.appendingPathComponent(path), encoding: .utf8)
    }

    /// The code of a file without its comments (a `//` after a space ends a
    /// line, so `https://` in a string stays).
    private func code(_ url: URL) throws -> [String] {
        try String(contentsOf: url, encoding: .utf8).components(separatedBy: .newlines).compactMap { line in
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("//") { return nil }
            return line.range(of: " //").map { String(line[..<$0.lowerBound]) } ?? line
        }
    }

    // MARK: U-01 Launcher

    func testTheLauncherShowsTheShortcutTheViewMenuUses() throws {
        let search = try source("AllOfMacOS/Views/Launcher/QuickCommandPalette+Search.swift")
        XCTAssertTrue(search.contains("var items = AOMMainTab.displayOrder.map { tab in"), "sidebar order")
        XCTAssertTrue(search.contains("shortcut: tab.pageShortcutLabel,"))
        XCTAssertFalse(search.contains("tab.shortcutKey"), "declaration order put eight pages on another page's ⌘ number")
        XCTAssertEqual(AOMMainTab.home.pageShortcutLabel, "⌘1")
        let labels = AOMMainTab.displayOrder.compactMap(\.pageShortcutLabel)
        XCTAssertEqual(Set(labels).count, labels.count, "one page per shortcut")
    }

    // MARK: U-02, U-03 Guide ink

    func testCaptionsUseGuideInk() throws {
        var offenders: [String] = []
        for file in AOMSourceTree.swiftFiles() {
            for (index, line) in try code(file).enumerated()
            where line.contains("AOMFont.caption") && line.contains("AOMColor.textSecondary") && !line.contains("Image(") {
                offenders.append("\(file.lastPathComponent):\(index + 1)")
            }
        }
        XCTAssertEqual(offenders, [], "caption text is read: AOMColor.textGuide (4.5:1), as 7.41 did for subtitles")
    }

    // MARK: U-04, U-13 Menu Bar Items

    func testTheItemsPaneSaysWhatItsButtonDoesAndWhyItIsEmpty() throws {
        let editor = try source("AllOfMacOS/Views/MenuBar/MenuBarLayoutEditor.swift")
        XCTAssertFalse(editor.contains("\"Refresh Items\""))
        XCTAssertTrue(editor.contains("Read Icons Again"), "the same words as the other Menu Bar panes")
        XCTAssertTrue(editor.contains("ContentUnavailableView.search(text: filter)"), "a filter that matches nothing says so")
        XCTAssertTrue(editor.contains("No Icons Read Yet"))
        XCTAssertTrue(editor.contains("AOMPageFind { filterFocused = true }"), "⌘F reaches the filter")
        XCTAssertTrue(editor.contains(".onExitCommand { filter = \"\" }"))
        XCTAssertTrue(editor.contains("ContentUnavailableView.search(text: findText)"))
    }

    // MARK: U-05 Menu bar panel

    func testThePanelsModulesAnswerTheArrowKeysWithoutAQuery() throws {
        let panel = try source("AllOfMacOS/Views/MenuBar/AOMMenuBarCraftPanel.swift")
        XCTAssertTrue(panel.contains("@State private var selectedModule: Int?"))
        XCTAssertTrue(panel.contains("selectedModule == index ? AOMMenuBarPanelStyle.selectionFill"), "the selected row is drawn")
        // 7.54 (Control Center): a tool's badge is its switch, filled with the accent while on,
        // and VoiceOver reads it as a switch.
        XCTAssertTrue(panel.contains(".background(on ? AOMColor.accent : AOMMenuBarPanelStyle.controlFill, in: Circle())"))
        XCTAssertTrue(panel.contains(".accessibilityAddTraits(tile.onToggle == nil ? [] : .isToggle)"))
        XCTAssertTrue(panel.contains(".accessibilityValue(tile.onToggle == nil ? Text(tile.subtitle) : Text(tile.isOn ? \"On\" : \"Off\"))"))
        XCTAssertTrue(panel.contains(".help(\"Close \\(tile.title) choices\")"))
    }

    // MARK: U-06 Settings

    func testGeneralIsNoLongerHalfOfSettings() {
        let items = SettingsCatalog.items(sheet: .constant(nil))
        let general = items.filter { $0.category == .general }
        XCTAssertLessThanOrEqual(general.count, 24, "General held 48 of 103 rows")
        XCTAssertEqual(general.prefix(4).map(\.id), ["appearance", "translucentWindow", "translucentLevel", "accentColor"])
        let windows = items.filter { $0.category == .windows }.map(\.id)
        let input = items.filter { $0.category == .input }.map(\.id)
        XCTAssertFalse(windows.isEmpty)
        XCTAssertFalse(input.isEmpty)
        XCTAssertTrue(input.contains("dictation"))
        XCTAssertTrue(input.allSatisfy { !windows.contains($0) })
        XCTAssertEqual(SettingsCategory(rawValue: "general"), .general, "the stored pane keeps its raw value")
        XCTAssertEqual(SettingsCategory.windows.title, "Windows & Gestures")
        XCTAssertEqual(SettingsCategory.input.title, "Typing & Input")
    }

    // MARK: U-07 Selection

    func testFilesSelectionGreysWithItsWindow() throws {
        let sections = try source("AllOfMacOS/Views/Files/FilesPageSections.swift")
        XCTAssertEqual(sections.components(separatedBy: "@Environment(\\.controlActiveState) private var activeState").count - 1, 2)
        XCTAssertTrue(sections.contains("AOMColor.selectionFill(active: windowActive)"))
        let tokens = try source("AllOfMacOS/Views/AOMTokens.swift")
        XCTAssertTrue(tokens.contains("Color(nsColor: .unemphasizedSelectedContentBackgroundColor)"))
    }

    // MARK: U-08 Dialogs

    func testPromptsNameWhatTheyRun() throws {
        let tools = try source("AllOfMacOS/Views/Files/FilesTools.swift")
        XCTAssertFalse(tools.contains("addButton(withTitle: \"OK\")"))
        for action in ["action: \"Split\"", "action: verb", "action: \"Rotate\"", "action: \"Make QR Code\""] {
            XCTAssertTrue(tools.contains(action), action)
        }
        let flow = try source("AllOfMacOS/Services/ActionControlFlow.swift")
        XCTAssertTrue(flow.contains("alert.addButton(withTitle: \"Continue\")"))
    }

    // MARK: U-09, U-10 Shortcuts

    func testHelpMenuOpensTheShortcutsAndTheCheatSheet() throws {
        let app = try source("AllOfMacOS/App/AllOfMacOSApp.swift")
        XCTAssertTrue(app.contains("Button(\"Keyboard Shortcuts\") { AOMModuleSwitches.openSettings(.shortcuts) }"))
        XCTAssertTrue(app.contains("Button(\"Show Cheat Sheet\") { GestureHUD.shared.toggleCheatSheet() }"))
    }

    func testTheWelcomeRecordsShortcutsAndEscGoesBack() throws {
        let tutorial = try source("AllOfMacOS/Views/TutorialView.swift")
        XCTAssertTrue(tutorial.contains("Record Shortcut"))
        XCTAssertTrue(tutorial.contains("KeyboardMonitor.beginShortcutRecording"))
        XCTAssertTrue(tutorial.contains(".onDisappear(perform: stopRecording)"), "no monitor outlives the window")
        XCTAssertTrue(tutorial.contains(".onExitCommand"))
    }

    // MARK: U-11, U-12 Words

    func testOneSpellingOfColorOnScreen() throws {
        var offenders: [String] = []
        for file in AOMSourceTree.swiftFiles() where file.lastPathComponent != "ClipboardSearchQuery.swift" {
            for (index, line) in try code(file).enumerated()
            where line.range(of: "\"[^\"]*[Cc]olour", options: .regularExpression) != nil {
                offenders.append("\(file.lastPathComponent):\(index + 1)")
            }
        }
        XCTAssertEqual(offenders, [], "the app and macOS say color; search still takes colour")
    }

    func testPageSubtitlesSpellOutAnd() {
        for tab in AOMMainTab.allCases {
            XCTAssertFalse(tab.subtitle.contains(" & "), "\(tab): \(tab.subtitle)")
        }
    }
}
