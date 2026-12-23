import AppKit
import XCTest
@testable import AllOfMacOS

/// 9.2 (re-review 05-3, 05-4): the menu bar's automatic presets and pictures.
@MainActor
final class AOM92MenuBarTests: XCTestCase {
    /// The rule that applied a preset is remembered across launches, and the
    /// layout comes back when no rule is left.
    func testAPresetARuleAppliedIsTakenBackWhenNoRuleIsLeft() {
        let standard = UserDefaults.standard, applied = standard.object(forKey: MenuBarPresets.appliedKey)
        let sections = MenuBarSectionStore.all
        defer {
            standard.set(applied, forKey: MenuBarPresets.appliedKey)
            for (app, section) in sections { MenuBarSectionStore.set(section, for: app) }
        }
        let suite = "aom.scenes.\(UUID().uuidString)", defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        standard.set("Work", forKey: MenuBarPresets.appliedKey)
        defaults.set("Work", forKey: MenuBarSceneMonitor.appliedKey)
        MenuBarSceneMonitor(defaults: defaults).start()
        XCTAssertNil(MenuBarPresets.applied)
        XCTAssertNil(defaults.string(forKey: MenuBarSceneMonitor.appliedKey))

        // One the person picked since stays.
        standard.set("Travel", forKey: MenuBarPresets.appliedKey)
        defaults.set("Work", forKey: MenuBarSceneMonitor.appliedKey)
        MenuBarSceneMonitor(defaults: defaults).start()
        XCTAssertEqual(MenuBarPresets.applied, "Travel")
        XCTAssertNil(defaults.string(forKey: MenuBarSceneMonitor.appliedKey))
    }
}
