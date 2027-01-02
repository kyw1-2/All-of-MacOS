import XCTest
@testable import AOMCore
@testable import AllOfMacOS

@MainActor
final class ConnectedMenuBarTests: XCTestCase {
    func testRulesRestoreOnlyTheirOwnLayoutAndRespectManualReapplication() {
        let defaults = UserDefaults.standard
        let keys = [MenuBarPresets.appliedKey, MenuBarPresets.baseKey, MenuBarPresets.listKey,
                    MenuBarSectionStore.key, MenuBarSceneMonitor.appliedKey, MenuBarSceneMonitor.previousKey]
        let saved = keys.map { ($0, defaults.object(forKey: $0)) }
        defer {
            for (key, value) in saved { defaults.set(value, forKey: key) }
            MenuBarLayoutModel.shared.reloadSections()
        }
        for key in keys { defaults.removeObject(forKey: key) }
        let presets = [MenuBarPresets.Preset(name: "Work", sections: ["a": .hidden]),
                       MenuBarPresets.Preset(name: "Travel", sections: ["b": .hidden]),
                       MenuBarPresets.Preset(name: "Quiet", sections: ["c": .hidden])]
        XCTAssertTrue(MenuBarPresets.update { _ in presets })
        let monitor = MenuBarSceneMonitor.shared
        defer { monitor.stop() }
        func rule(_ name: String) -> MenuBarScene { MenuBarScene(presetName: name, trigger: .onBattery) }
        let travel = rule("Travel")
        XCTAssertTrue(MenuBarPresets.apply("Work"))
        monitor.follow(rule("Work"), presets: presets)
        XCTAssertNil(monitor.activeSceneID)
        monitor.follow(nil, presets: presets)
        XCTAssertEqual(MenuBarPresets.applied, "Work")
        MenuBarSectionStore.set(.alwaysHidden, for: "a")
        monitor.follow(travel, presets: presets)
        XCTAssertEqual(monitor.activeSceneID, travel.id)
        XCTAssertEqual(MenuBarSectionStore.all, ["b": .hidden])
        monitor.follow(rule("Quiet"), presets: presets)
        monitor.follow(nil, presets: presets)
        XCTAssertEqual(MenuBarPresets.applied, "Work")
        XCTAssertEqual(MenuBarSectionStore.all, ["a": .alwaysHidden])
        monitor.follow(travel, presets: presets)
        XCTAssertTrue(MenuBarPresets.apply("Travel"))
        XCTAssertNil(monitor.activeSceneID)
        monitor.follow(travel, presets: presets)
        monitor.follow(nil, presets: presets)
        XCTAssertEqual(MenuBarPresets.applied, "Travel")
        XCTAssertEqual(MenuBarSectionStore.all, ["b": .hidden])
    }
}
