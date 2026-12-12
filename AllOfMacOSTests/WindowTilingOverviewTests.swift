import SwiftUI
import XCTest
@testable import AllOfMacOS

final class WindowTilingOverviewTests: XCTestCase {
    func testConfiguredIsNotListeningUntilTheMonitorIsActuallyReady() {
        for global in [false, true] {
            for drag in [false, true] {
                for swipe in [false, true] {
                    for hasZones in [false, true] {
                        for monitoring in [false, true] {
                            let status = WindowTilingOverview.status(global: global, drag: drag, swipe: swipe,
                                                                    hasZones: hasZones, monitoring: monitoring)
                            XCTAssertEqual(status.tone == .success, global && drag && hasZones && monitoring)
                            if !global { XCTAssertEqual(status.text, "Paused") }
                            else if !drag { XCTAssertEqual(status.text, swipe ? "Swipe enabled" : "Off") }
                            else if !hasZones { XCTAssertEqual(status.text, "No zones on") }
                            else if !monitoring { XCTAssertEqual(status.text, "Not listening") }
                        }
                    }
                }
            }
        }
    }

    func testProfileIsForTheEntireSetupAndHonorsAutomaticSwitching() {
        let name = String(repeating: "작업실", count: 30)
        let profile = SnapLayoutProfile(name: name, displayIDs: ["main", "desk"], zones: [])
        let active = WindowTilingOverview.Profile(automatic: true, profiles: [profile], displayIDs: ["desk", "main"])
        XCTAssertTrue(active.matched)
        XCTAssertEqual(active.name, name)
        let manual = WindowTilingOverview.Profile(automatic: false, profiles: [profile], displayIDs: ["desk", "main"])
        XCTAssertFalse(manual.matched)
        XCTAssertEqual(manual.name, "Default layout")
        XCTAssertTrue(manual.detail.contains(name))
        for ids in [[], ["main"], ["desk", "other"], ["desk", "main", "extra"]] {
            let missing = WindowTilingOverview.Profile(automatic: true, profiles: [profile], displayIDs: ids)
            XCTAssertFalse(missing.matched)
            XCTAssertFalse(missing.detail.contains(name))
        }
    }

    func testMapAndControlsFitWithoutSqueezingMultipleDisplays() {
        XCTAssertEqual(WindowTilingOverview.inspectorWidth(contentWidth: 703, displayCount: 1), 256)
        XCTAssertEqual(WindowTilingOverview.inspectorWidth(contentWidth: 920, displayCount: 2), 304)
        XCTAssertNil(WindowTilingOverview.inspectorWidth(contentWidth: 703, displayCount: 2))
        XCTAssertNil(WindowTilingOverview.inspectorWidth(contentWidth: 920, displayCount: 3))
        XCTAssertNil(WindowTilingOverview.inspectorWidth(contentWidth: 510, displayCount: 1))
        XCTAssertNil(WindowTilingOverview.inspectorWidth(contentWidth: .nan, displayCount: 1))
    }

    func testZoneSetsStaySelectableWithoutADuplicatePicker() {
        XCTAssertNil(WindowTilingOverview.collection(for: []))
        for set in CustomSnapZone.Collection.allCases {
            var zones = set.replacing([])
            XCTAssertEqual(WindowTilingOverview.collection(for: Array(zones.reversed())), set)
            var hidden = CustomSnapZone(name: "Personal")
            hidden.isEnabled = false
            zones.append(hidden)
            XCTAssertEqual(WindowTilingOverview.collection(for: zones), set)
            zones[0].targetWidth = 0.41
            XCTAssertNil(WindowTilingOverview.collection(for: zones))
        }
    }
}
