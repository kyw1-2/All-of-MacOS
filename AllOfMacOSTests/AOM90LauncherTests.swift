import AppKit
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.0-f: the launcher's acceptance criteria — scope chips by keyboard,
/// Quick Keys (shared keys show both rows), compact mode, the sizes.
@MainActor
final class AOM90LauncherTests: XCTestCase {
    typealias Scope = QuickCommandPalette.SearchScope

    /// Settings of a test's own; the file they are kept in goes with it.
    private func defaults() -> UserDefaults {
        let suite = "AOM90LauncherTests.\(UUID().uuidString)", defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return defaults
    }

    func testChipsAreAllAndFiveSourcesOnCommandZeroToFive() {
        let chips = Scope.allCases.filter { $0.digit != nil }
        XCTAssertEqual(chips.map(\.rawValue), AOMLauncherScopeKey.chips)
        XCTAssertEqual(chips.compactMap(\.digit), [0, 1, 2, 3, 4, 5])
        XCTAssertEqual(chips.compactMap(\.keyLabel), ["⌘0", "⌘1", "⌘2", "⌘3", "⌘4", "⌘5"])
        XCTAssertNil(Scope.apps.digit, "Apps keeps ⌃⇥, not a digit")
        for digit in 0...5 { XCTAssertEqual(Scope.forDigit(digit)?.digit, digit) }
        XCTAssertNil(Scope.forDigit(6))
    }

    func testCommandDigitKeysMapToScopesAndRowsToOption() {
        // The number row's key codes for 0…5.
        XCTAssertEqual([29, 18, 19, 20, 21, 23].compactMap { AOMLauncherScopeKey.digit(keyCode: $0) }, [0, 1, 2, 3, 4, 5])
        XCTAssertNil(AOMLauncherScopeKey.digit(keyCode: 22), "6 is not a scope")
        // ⌥1…⌥9 use the same key codes for rows. ⌃1…⌃9 are macOS's "Switch
        // to Desktop", which wins when it is on.
        XCTAssertEqual(QuickCommandPalette.quickRunModifier, .option)
        XCTAssertEqual(QuickCommandPalette.quickRunDigit(18), 1)
        XCTAssertNil(QuickCommandPalette.quickRunDigit(29), "0 never runs a row")
    }

    func testEveryScopeSaysWhatItSearches() {
        for scope in Scope.allCases {
            XCTAssertFalse(scope.prompt.isEmpty)
            XCTAssertFalse(scope.emptyTitle.isEmpty)
            XCTAssertFalse(scope.prompt.contains("..."))
            XCTAssertLessThanOrEqual(scope.prompt.count, 60)
        }
        XCTAssertEqual(Set(Scope.allCases.map(\.symbol)).count, Scope.allCases.count, "each chip has its own glyph")
    }

    func testQuickKeysAreOneToTwelveLowercaseLettersOrDigits() {
        for good in ["f", "foc", "cls", "a1", "twelvechars1"] { XCTAssertTrue(AOMQuickKeys.isValid(good), good) }
        for bad in ["", "Foc", "fo c", "thirteenchars", "집중", "f-c", "é"] { XCTAssertFalse(AOMQuickKeys.isValid(bad), bad) }
        var keys = AOMQuickKeys()
        XCTAssertThrowsError(try keys.set("no spaces", for: "a"))
        XCTAssertNoThrow(try keys.set("  FOC ", for: "a"), "typed keys are trimmed and lowered")
        XCTAssertEqual(keys.keys["a"], "foc")
    }

    func testASharedQuickKeyLiftsBothRowsAndMarksThem() throws {
        var keys = AOMQuickKeys()
        try keys.set("foc", for: "focus.start")
        try keys.set("foc", for: "scene.class")
        try keys.set("cls", for: "scene.other")
        XCTAssertEqual(keys.ids(matching: "FOC"), ["focus.start", "scene.class"])
        XCTAssertEqual(keys.ids(matching: "fo"), [], "only an exact key matches")

        struct Row: Equatable { let id: String; var key: String? }
        let ranked = [Row(id: "x"), Row(id: "scene.class"), Row(id: "y")]
        let pool = ranked + [Row(id: "focus.start")]
        let lifted = AOMQuickKeys.lift(ranked, from: pool, matching: keys.ids(matching: "foc"), id: \.id,
                                       mark: { $0.key = keys.keys[$0.id] })
        XCTAssertEqual(lifted.map(\.id), ["focus.start", "scene.class", "x", "y"])
        XCTAssertEqual(lifted.prefix(2).map(\.key), ["foc", "foc"])
        XCTAssertEqual(AOMQuickKeys.lift(ranked, from: pool, matching: [], id: \.id, mark: { _ in }), ranked)
    }

    func testQuickKeyStoreKeepsKeysAndAllowsTwoRowsOnOne() throws {
        let defaults = defaults()
        let store = LauncherQuickKeyStore(defaults: defaults)
        try store.set("foc", for: "a")
        try store.set("foc", for: "b")
        XCTAssertEqual(LauncherQuickKeyStore(defaults: defaults).quickKeys.ids(matching: "foc"), ["a", "b"])
        store.remove("a")
        XCTAssertNil(LauncherQuickKeyStore(defaults: defaults).key(for: "a"))
    }

    func testCompactModeIsOnByDefaultAndShowsOnlySearchAndActionBar() {
        let defaults = defaults()
        XCTAssertTrue(AOMLauncherCompact.isOn(defaults))
        defaults.set(false, forKey: AOMLauncherCompact.key)
        XCTAssertFalse(AOMLauncherCompact.isOn(defaults))
        let collapsed = QuickCommandPalette.shownHeight(full: 500, compact: true, rowHeight: 44, collapsed: true)
        XCTAssertEqual(collapsed, 56 + 1 + 34)
        XCTAssertEqual(QuickCommandPalette.shownHeight(full: 60, compact: true, rowHeight: 44, collapsed: true), 60)
    }

    func testSpecSizes() {
        XCTAssertEqual(PaletteMetrics.launcherSearchHeight, 56)
        XCTAssertEqual(PaletteMetrics.actionBarHeight, 34)
        XCTAssertEqual(AOMLauncherDensity.regular.rowHeight, 44)
        XCTAssertGreaterThanOrEqual(AOMLauncherDensity.regular.badge, AOMIcon.launcherTile)
        XCTAssertGreaterThanOrEqual(AOMSize.launcherChip, 28, "chips are a comfortable target")
    }

    func testQuickKeyEditorIsTypedLikeAnAlias() {
        typealias Editor = LauncherActionPanel.Editor
        XCTAssertTrue(Editor.quickKey.isText)
        XCTAssertTrue(Editor.alias.isText)
        XCTAssertFalse(Editor.hotkey.isText)
    }
}
