import SwiftUI
import XCTest
@testable import AllOfMacOS

final class WindowTilingOverviewTests: XCTestCase {
    @MainActor func testManagementWorkAreasExposeControlsAndBoundTheWindowList() {
        let workAreas = ModernWindowSnappingView.Placement.allCases
        XCTAssertEqual(workAreas, [.windows, .zones, .front, .controls])
        XCTAssertEqual(Set(workAreas.map(\.title)).count, 4)
        XCTAssertTrue(workAreas.allSatisfy { !$0.detail.isEmpty })
        XCTAssertFalse(AOMDeskWindowList.needsScrolling(rows: 6))
        XCTAssertTrue(AOMDeskWindowList.needsScrolling(rows: 7))
    }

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
        XCTAssertTrue(manual.hasSavedProfile)
        XCTAssertEqual(manual.name, "Default layout")
        XCTAssertTrue(manual.detail.contains(name))
        for ids in [[], ["main"], ["desk", "other"], ["desk", "main", "extra"]] {
            let missing = WindowTilingOverview.Profile(automatic: true, profiles: [profile], displayIDs: ids)
            XCTAssertFalse(missing.matched)
            XCTAssertFalse(missing.detail.contains(name))
        }
    }

    func testSaveNeedsExplicitApprovalOfTheCurrentProfileAndPreservesItsIdentity() throws {
        var preset = Preset(name: "AOM")
        let old = SnapLayoutProfile(name: "Desk", displayIDs: ["desk", "mac"],
                                    zones: [CustomSnapZone.Layout.rightHalf.zone()])
        preset.snapProfiles = [old]
        preset.customSnapZones = [CustomSnapZone.Layout.leftHalf.zone()]
        preset.snappingRequiresOption = true
        let ids = ["mac", "desk"]
        let draft = SnapProfileDraft(preset: preset, displays: ids)
        XCTAssertFalse(draft.automatic)
        XCTAssertEqual(draft.existing, old)
        XCTAssertNil(draft.saving("New", confirming: nil, current: draft, liveIDs: ids, screenCount: 2))
        let updated = try XCTUnwrap(draft.saving(" New ", confirming: old, current: draft, liveIDs: ids, screenCount: 2))
        XCTAssertEqual(updated.count, 1)
        XCTAssertEqual(updated.first?.id, old.id)
        XCTAssertEqual(updated.first?.name, "New")
        XCTAssertEqual(updated.first?.zones, preset.customSnapZones)
        XCTAssertEqual(updated.first?.requiresOption, true)
        preset.snapProfiles = updated
        let after = SnapProfileDraft(preset: preset, displays: ids)
        XCTAssertFalse(after.automatic, "Saving a layout is separate from using it")
        XCTAssertNil(after.saving("Other", confirming: old, current: after, liveIDs: ids, screenCount: 2))
    }

    func testProfileDraftRefusesStaleTopologyUnidentifiedScreensAndChangesDuringReview() throws {
        var preset = Preset(name: "AOM")
        let ids = ["mac", "desk"]
        let draft = SnapProfileDraft(preset: preset, displays: ids)
        func attempt(_ live: [String], screens: Int = 2) -> [SnapLayoutProfile]? {
            draft.saving("Desk", confirming: nil, current: .init(preset: preset, displays: ids),
                         liveIDs: live, screenCount: screens)
        }
        XCTAssertEqual(attempt(ids)?.count, 1)
        XCTAssertNil(attempt(ids, screens: 3))
        XCTAssertNil(attempt(["mac", "other"]))
        XCTAssertNil(attempt(["mac"], screens: 1))
        preset.customSnapZones = [CustomSnapZone.Layout.maximize.zone()]
        XCTAssertNil(attempt(ids))
        preset.customSnapZones = []
        preset.automaticSnapProfiles = true
        XCTAssertNil(attempt(ids))
        preset.automaticSnapProfiles = false
        preset.snapProfiles = [SnapLayoutProfile(name: "New", displayIDs: ids, zones: [])]
        XCTAssertNil(attempt(ids))
        preset = Preset(name: "AOM")
        XCTAssertNil(attempt(ids))
    }

    func testRenamingAnActiveProfilePreservesItsOwnZonesAndOptions() throws {
        var preset = Preset(name: "AOM")
        let ids = ["mac"]
        let active = SnapLayoutProfile(name: "Home", displayIDs: ids, zones: [CustomSnapZone.Layout.center.zone()],
                                       requiresOption: true, showsPreview: false)
        preset.automaticSnapProfiles = true
        preset.snapProfiles = [active]
        let draft = SnapProfileDraft(preset: preset, displays: ids)
        let changed = try XCTUnwrap(draft.saving("Home 2", confirming: active, current: draft, liveIDs: ids, screenCount: 1))
        var expected = active
        expected.name = "Home 2"
        XCTAssertEqual(changed, [expected])
        XCTAssertNil(draft.saving("", confirming: active, current: draft, liveIDs: ids, screenCount: 1))
    }

    func testRemoveReviewRejectsSameIDListWithAnUnidentifiedScreenAndStaleSelection() {
        var preset = Preset(name: "Mac")
        let ids = ["screen"]
        preset.snapProfiles = [SnapLayoutProfile(name: "Home", displayIDs: ids, zones: [])]
        preset.automaticSnapProfiles = true
        let review = SnapProfileDraft(preset: preset, displays: ids)
        XCTAssertTrue(review.isCurrent(review, liveIDs: ids, screenCount: 1))
        XCTAssertFalse(review.isCurrent(review, liveIDs: ids, screenCount: 2))
        XCTAssertFalse(review.isCurrent(review, liveIDs: ["other"], screenCount: 1))
        preset.snapProfiles.removeAll()
        XCTAssertFalse(review.isCurrent(.init(preset: preset, displays: ids), liveIDs: ids, screenCount: 1))
    }

    @MainActor func testManualGalleryOnlyOffersNextDisplayWhenConnected() {
        for layout in CustomSnapZone.Layout.allCases {
            XCTAssertEqual(ModernWindowSnappingView.canTile(layout, displayCount: 1), layout != .nextDisplay)
            XCTAssertTrue(ModernWindowSnappingView.canTile(layout, displayCount: 2))
        }
        XCTAssertFalse(ModernWindowSnappingView.canTile(.nextDisplay, displayCount: 0))
    }

    func testMapAndControlsFitWithoutSqueezingMultipleDisplays() {
        XCTAssertEqual(WindowTilingOverview.inspectorWidth(contentWidth: 703, displayCount: 1), 256)
        XCTAssertEqual(WindowTilingOverview.inspectorWidth(contentWidth: 920, displayCount: 2), 304)
        XCTAssertNil(WindowTilingOverview.inspectorWidth(contentWidth: 703, displayCount: 2))
        XCTAssertNil(WindowTilingOverview.inspectorWidth(contentWidth: 920, displayCount: 3))
        XCTAssertNil(WindowTilingOverview.inspectorWidth(contentWidth: 510, displayCount: 1))
        XCTAssertNil(WindowTilingOverview.inspectorWidth(contentWidth: .nan, displayCount: 1))
    }

    func testExampleZoneDestinationsUseDisplayOrderAndRefuseMissingSources() {
        let displays = [
            AOMMonitorInfo(id: 82, name: "Built-in", frame: .zero, visibleFrame: .zero, isMain: true),
            AOMMonitorInfo(id: 42, name: "Desk", frame: .zero, visibleFrame: .zero, isMain: false)
        ]
        func target(_ display: String, from source: Int?) -> Int? {
            AOMMonitorCanvasGeometry.exampleDestination(display, from: source, monitors: displays)
        }
        XCTAssertEqual(target("primary", from: 42), 82)
        XCTAssertEqual(target("pointer", from: 42), 42)
        XCTAssertEqual(target("current", from: 82), 82)
        XCTAssertEqual(target("next", from: 82), 42)
        XCTAssertEqual(target("next", from: 42), 82)
        XCTAssertNil(target("next", from: 11))
        XCTAssertNil(target("primary", from: nil))
        XCTAssertNil(target("unknown", from: 42))
        XCTAssertNil(AOMMonitorCanvasGeometry.exampleDestination("next", from: 42, monitors: []))
        XCTAssertEqual(AOMMonitorCanvasGeometry.exampleDestination("next", from: 82, monitors: [displays[0]]), 82)
    }

    #if DEBUG || AOM_INTERNAL_PREVIEWS
    func testSyntheticProfileNeedsAnIsolatedExplicitSamplePreview() {
        let fixture = "--aom-preview-tiling-profile"
        let sample = "--aom-preview-sample-data"
        XCTAssertFalse(WindowTilingPreview.shouldEnable(isolated: false, arguments: [fixture, sample]))
        XCTAssertFalse(WindowTilingPreview.shouldEnable(isolated: true, arguments: [fixture]))
        XCTAssertFalse(WindowTilingPreview.shouldEnable(isolated: true, arguments: [sample]))
        XCTAssertTrue(WindowTilingPreview.shouldEnable(isolated: true, arguments: [sample, fixture]))
        XCTAssertTrue(WindowTilingPreview.profile.isValid)
        XCTAssertEqual(WindowTilingPreview.profile.zones.count, 2)
        XCTAssertEqual(WindowTilingPreview.monitors.count, 2)
        XCTAssertTrue(WindowTilingPreview.monitors.allSatisfy { $0.id < 0 })
    }
    #endif

    @MainActor
    func testDetachedPreviewCanInspectOverlapsButCannotInventADisplayOrSaveDraftIDs() {
        for set in CustomSnapZone.Collection.allCases {
            let actualIDs = Set(set.replacing([]).map(\.id))
            let overlays = AOMMonitorCanvas.ghostZones(set)
            XCTAssertEqual(overlays.map(\.name), set.layouts.filter { $0 != .nextDisplay }.map(\.rawValue))
            XCTAssertEqual(overlays.map(\.id), AOMMonitorCanvas.ghostZones(set).map(\.id))
            for layout in CustomSnapZone.Layout.allCases {
                let draft = AOMMonitorCanvas.draftZone(layout, in: set, displayCount: 2)
                XCTAssertEqual(draft != nil, set.layouts.contains(layout))
                XCTAssertNil(AOMMonitorCanvas.draftZone(layout, in: set, displayCount: 0))
                let local = AOMMonitorCanvas.draftZone(layout, in: set, displayCount: 1)
                XCTAssertEqual(local != nil, layout != .nextDisplay && set.layouts.contains(layout))
                if let draft {
                    XCTAssertFalse(actualIDs.contains(draft.id))
                    XCTAssertEqual(draft.targetDisplay, layout.zone().targetDisplay)
                }
            }
        }
        XCTAssertNil(AOMMonitorCanvas.draftZone(nil, in: .essentials, displayCount: 1))
        XCTAssertEqual(AOMMonitorCanvas.draftZone(.maximize, in: .essentials, displayCount: 1)?.targetWidth, 1)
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
