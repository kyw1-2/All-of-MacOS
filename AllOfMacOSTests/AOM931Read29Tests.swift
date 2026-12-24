import AppKit
import Combine
import ServiceManagement
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.3.1, reader 29: Settings shows the state things are in, a reset keeps what
/// a person made, and a backup of a folder survives a name that changed only
/// its capitals.
@MainActor
final class AOM931Read29Tests: XCTestCase {
    // MARK: Launch at login

    func testLaunchAtLoginSaysWhatHoldsItBack() {
        typealias Hold = LaunchAtLoginRow.Hold
        XCTAssertNil(Hold.after(asking: true, status: .enabled, error: nil))
        XCTAssertNil(Hold.after(asking: false, status: .notRegistered, error: nil))
        // Off is off, whichever way macOS puts it.
        XCTAssertNil(Hold.after(asking: false, status: .requiresApproval, error: nil))
        XCTAssertEqual(Hold.after(asking: true, status: .requiresApproval, error: nil), .needsApproval)
        // It may refuse outright and wait for the same switch.
        XCTAssertEqual(Hold.after(asking: true, status: .requiresApproval, error: "Operation not permitted"), .needsApproval)
        XCTAssertEqual(Hold.after(asking: true, status: .notRegistered, error: "No signature"), .refused("No signature"))
        XCTAssertEqual(Hold.after(asking: false, status: .enabled, error: "Busy"), .refused("Busy"))
    }

    // MARK: Clipboard modifiers

    /// What Settings offers is what the clipboard takes: nothing is put back.
    func testEachPasteModifierIsOfferedOnlyWhatItCanBe() throws {
        let name = "AOM931Read29Tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let prefs = ClipboardPreferences(defaults: defaults)
        XCTAssertEqual(ClipboardModifierRow.choices(.quick, quick: .command), [.command, .option, .control])
        for quick in ClipboardModifierRow.choices(.quick, quick: .command) {
            for plain in ClipboardModifierRow.choices(.plain, quick: quick) {
                defaults.set(quick.rawValue, forKey: "AOMClipboardQuickModifier")
                defaults.set(plain.rawValue, forKey: "AOMClipboardPlainModifier")
                prefs.reloadFromDefaults()
                XCTAssertEqual(prefs.quickModifier, quick)
                XCTAssertEqual(prefs.plainModifier, plain, "with \(quick.rawValue) for quick paste")
            }
        }
    }

    // MARK: AI

    func testAResultOfTheAIPageOpensAtItsSection() {
        let items = SettingsCatalog.items(sheet: .constant(nil)).filter { $0.category == .ai }
        XCTAssertEqual(Set(items.map(\.id)), Set(AOMAISettingsSection.allCases.map(\.rawValue) + SettingsSearchReveal.aiHelperRows))
        XCTAssertEqual(Set(SettingsCatalog.helperItems(on: .ai).map(\.id)), SettingsSearchReveal.aiHelperRows)
        XCTAssertTrue(items.contains { $0.id == AOMExtra.agentLimits.rawValue }, "9.4: the helpers' rows are on the page too")
        for item in items {
            XCTAssertEqual(SettingsSearchReveal.target(category: .ai, rowID: item.id, sheetOpen: false)?.rowID, item.id)
        }
        XCTAssertNil(SettingsSearchReveal.target(category: .ai, rowID: "unknown", sheetOpen: false)?.rowID)
    }

    func testAnAddressBeingTypedOutlivesAnotherChange() {
        typealias Field = AOMAIAddressField
        XCTAssertEqual(Field.shown(typed: "", saved: "", now: "http://a"), "http://a", "the first look")
        XCTAssertEqual(Field.shown(typed: "http://a", saved: "http://a", now: "http://b"), "http://b", "saved elsewhere")
        XCTAssertEqual(Field.shown(typed: "http://new", saved: "http://a", now: "http://a"), "http://new")
        XCTAssertEqual(Field.shown(typed: " http://new ", saved: "http://a", now: "http://new"), "http://new", "saved without its spaces")
        XCTAssertEqual(Field.shown(typed: " ", saved: "http://a", now: "http://default"), "http://default", "an empty one is the default")
    }

    // MARK: Reset Preferences

    /// Nothing a person made is a preference, and nothing AOM has to put back.
    func testAResetKeepsWhatOneMadeAndWhatHasToBePutBack() throws {
        let name = "AOM931Read29Tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let made = [BackupModel.key, RemoteFilesModel.connectionsKey, FilesWorkspaces.key, FilesSettings.Key.favorites,
                    SystemToolsModel.favoritesKey, AOMSidebarFavorites.key, LauncherFavorites.key, PaletteFolderFavorites.key,
                    PaletteSavedSearches.key, AOMQuickKeys.storageKey, PaletteLinkRouterSettings.storageKey,
                    AOMColorShelf.storageKey, AOMDesktopNames.key, PanelCalendar.clocksKey, DDayPin.storageKey,
                    AOMMenuBarAliasStore.key, MenuBarPresets.listKey, DictationSettings.vocabularyKey,
                    CleanupIgnoreList.defaultsKey, AOMAIRecordsMode.key, AOMTimers.storageKey, HardwareCareModel.topUpKey,
                    PaletteKnowledgeStore.defaultsKey, "AOMLauncherAliases.v1", "AOMMenuShelfPinnedItems",
                    "AOMAICustomInstructions", "AOMCaptureDesktopIconsRestore", "AOMPointerAccelerationRecovery",
                    "AOMKeyRemapDisplacedPairs", "AOMAirplaneMode.v1", "AOMAutomationsRanBeforeReset"]
        let preferences = [AOMTheme.defaultsKey, AOMTranslucency.defaultsKey, AOMLauncherAppearance.opacityKey,
                           TitleBarWindowSnap.enabledKey, "AOMAIModel", "AOMFilesExcludedApps"]
        for key in made + preferences { defaults.set("x", forKey: key) }
        let removed = PreferenceResetRegistry.reset(defaults)
        for key in made { XCTAssertEqual(defaults.string(forKey: key), "x", key) }
        for key in preferences { XCTAssertTrue(removed.contains(key), key) }
    }

    // MARK: A closed Settings window

    func testAClosedWindowsPageGoesAndComesBackWithIt() async {
        let rest = SettingsPageRest(after: .zero)
        let gone = expectation(description: "let go")
        let watching = rest.$isResting.filter { $0 }.first().sink { _ in gone.fulfill() }
        rest.windowShown()
        XCTAssertFalse(rest.isResting)
        rest.windowClosed()
        XCTAssertFalse(rest.isResting, "not while it closes")
        await fulfillment(of: [gone], timeout: 10)
        rest.windowShown()
        XCTAssertFalse(rest.isResting)
        watching.cancel()
    }

    // MARK: A shortcut in the welcome

    /// The welcome records by the rule of Settings: an arrow's own fn is no modifier.
    func testAnArrowAloneIsNoShortcut() {
        func answer(_ code: UInt16, _ modifiers: NSEvent.ModifierFlags) -> AOMKeyRecorder.Answer {
            AOMKeyRecorder.answer(to: KeyboardShortcut(keyCode: code, modifiers: modifiers), owners: { _ in [] })
        }
        XCTAssertEqual(answer(123, .function), .wait)
        XCTAssertEqual(answer(96, .function), .wait, "F5 alone")
        XCTAssertEqual(answer(123, [.control, .option, .function]), .take)
        XCTAssertEqual(answer(53, []), .cancel)
    }

    // MARK: Backups

    /// Most disks take "Docs" and "docs" for one name: only the spelling changed.
    func testAMirrorTakesANewSpellingWithoutLosingTheCopy() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent("aom931-29-\(UUID().uuidString)")
        defer { try? files.removeItem(at: root) }
        let source = root.appendingPathComponent("src"), destination = root.appendingPathComponent("dst")
        let old = source.appendingPathComponent("docs"), new = source.appendingPathComponent("Docs")
        try files.createDirectory(at: old, withIntermediateDirectories: true)
        try Data("one".utf8).write(to: old.appendingPathComponent("a.txt"))
        try Data("two".utf8).write(to: old.appendingPathComponent("b.txt"))
        let set = BackupSet(name: "t", source: source.path, destination: destination.path, mode: .mirror)
        XCTAssertEqual(try BackupEngine.run(set).copied, 2)

        try files.moveItem(at: old, to: root.appendingPathComponent("aside"))
        try files.moveItem(at: root.appendingPathComponent("aside"), to: new)
        try Data("one, longer".utf8).write(to: new.appendingPathComponent("a.txt"))
        let tellsThemApart = try destination.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey]).volumeSupportsCaseSensitiveNames ?? false
        let result = try BackupEngine.run(set)

        XCTAssertFalse(result.failed)
        XCTAssertEqual(try String(contentsOf: destination.appendingPathComponent("Docs/a.txt"), encoding: .utf8), "one, longer")
        XCTAssertEqual(try String(contentsOf: destination.appendingPathComponent("Docs/b.txt"), encoding: .utf8), "two")
        XCTAssertTrue(try files.contentsOfDirectory(atPath: destination.path).contains("Docs"), "the backup reads as the source does")
        XCTAssertEqual(result.copied, tellsThemApart ? 2 : 1, "only what changed")
        XCTAssertEqual(result.movedToSafetyNet, tellsThemApart ? 2 : 0)
        XCTAssertEqual(try BackupEngine.run(set).copied, 0)
    }
}
