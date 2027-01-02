import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.0-g: Settings in System Settings' layout — the eight pages in order,
/// the window and sidebar sizes, the theme sliders and the new pages' rows.
@MainActor
final class AOM90SettingsTests: XCTestCase {
    /// Settings of a test's own; the file they are kept in goes with it.
    private func defaults() -> UserDefaults {
        let suite = "AOM90SettingsTests.\(UUID().uuidString)", defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return defaults
    }

    func testSidebarRunsGeneralToAdvancedWithEachToolUnderModules() {
        let order = SettingsPaneGroup.allCases.flatMap(\.categories)
        XCTAssertEqual(order.map(\.title), ["General", "Appearance", "Shortcuts", "AI & Agents", "Contexts", "Changed",
                                            "Modules", "Menu Bar", "Windows & Gestures", "Typing & Input",
                                            "Capture", "Clipboard", "Automation",
                                            "Privacy", "Data & Backup", "About"])
        XCTAssertEqual(Set(order), Set(SettingsCategory.allCases))
        XCTAssertEqual(SettingsPaneGroup.allCases.compactMap(\.header), ["Modules"])
        XCTAssertEqual(AOMModuleSettingsLinks.panes, SettingsPaneGroup.modules.categories.filter { $0 != .modules })
    }

    func testWindowAndSidebarSizes() {
        XCTAssertEqual(SettingsHubMetrics.windowIdealWidth, 780)
        XCTAssertEqual(SettingsHubMetrics.windowIdealHeight, 560)
        XCTAssertEqual(SettingsHubMetrics.windowMinWidth, 680)
        XCTAssertEqual(SettingsHubMetrics.windowMinHeight, 480)
        XCTAssertEqual(AOMSize.settingsSidebar, 200)
    }

    func testNewPagesHaveRowsThatSearchFinds() {
        let items = SettingsCatalog.items(sheet: .constant(nil))
        for (query, id) in [("테마", "theme"), ("contrast", "theme"), ("수업", "contexts"), ("context", "contexts"),
                            ("모듈", "modules"), ("tool settings", "moduleSettings")] {
            XCTAssertTrue(items.contains { $0.id == id && $0.matchesSettingsQuery(query) }, query)
        }
        for category in [SettingsCategory.appearance, .contexts, .modules] {
            XCTAssertTrue(items.contains { $0.category == category }, category.title)
            XCTAssertFalse(category.purpose.isEmpty)
            XCTAssertLessThanOrEqual(category.purpose.count, 60)
        }
    }

    func testThemeSlidersCoverTheirRangesAndNameTheHue() {
        XCTAssertEqual(AOMTheme.contrastRange, 0...100)
        XCTAssertEqual(AOMTheme.hueRange.lowerBound, 0)
        XCTAssertEqual(AOMThemeSettingsRow.hueWord(85), "Paper")
        XCTAssertEqual(AOMThemeSettingsRow.hueWord(250), "Slate")
        XCTAssertEqual(AOMThemeSettingsRow.hueWord(AOMTheme.neutralHue), "Neutral")
        XCTAssertEqual(AOMThemeSettingsRow.hueWord(-10), "Rose", "negative hues wrap")
        let defaults = defaults()
        let store = AOMThemeStore(defaults: defaults)
        store.update { $0.contrast = 140 }
        XCTAssertEqual(store.theme.contrast, 100, "clamped to the slider's range")
        store.reset()
        XCTAssertEqual(store.theme, .standard)
    }

    /// 9.2: a drag moves the figures and the thumbnails; the windows and the
    /// saved theme follow once, when the hand lets go.
    func testADragChangesTheThemeOnce() {
        let defaults = defaults()
        let store = AOMThemeStore(defaults: defaults)
        let before = store.revision
        for hue in stride(from: 0.0, through: 200, by: 1) { store.choose { $0.baseHue = hue } }
        XCTAssertEqual(store.shown.baseHue, 200)
        XCTAssertEqual(store.theme, .standard)
        XCTAssertEqual(store.revision, before)
        XCTAssertEqual(AOMTheme.load(defaults), .standard)
        store.applyDraft()
        store.applyDraft()
        XCTAssertEqual(store.theme.baseHue, 200)
        XCTAssertEqual(store.revision, before + 1)
        XCTAssertEqual(AOMTheme.load(defaults).baseHue, 200)
        store.choose { $0.contrast = 80 }
        store.reset()
        XCTAssertNil(store.draft, "Reset forgets what the slider was on")
        XCTAssertEqual(store.shown, .standard)
    }

    func testContextsSayWhatTurnsThemOnInWords() {
        XCTAssertEqual(AOMContextKind.allCases.map(\.title), ["Class", "Build", "Everyday"])
        for kind in AOMContextKind.allCases {
            XCTAssertFalse(kind.trigger.isEmpty)
            XCTAssertLessThanOrEqual(kind.trigger.count, 60)
        }
    }
}
