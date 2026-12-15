import AppKit
import XCTest
@testable import AllOfMacOS

final class AOM769TilingAndPanelTests: XCTestCase {
    private func target(_ zones: [CustomSnapZone], presetID: UUID = UUID(), selectedID: Int? = 8) -> SnapZoneStarters.Target {
        .init(presetID: presetID, profileID: nil, displayIDs: ["main"], selectedID: selectedID, zones: zones, drag: false)
    }

    func testAddedSetsDoNotOverwriteOrEnableExistingZones() throws {
        var personal = CustomSnapZone.Layout.center.zone()
        personal.name = "My desk"
        personal.hotX = 0.1
        personal.isEnabled = false
        let original = target([personal])
        XCTAssertFalse(original.isStarter)
        let review = SnapZoneStarters.Review(.essentials, target: original)
        let kept = try XCTUnwrap(review.result(replacing: false, current: original))
        XCTAssertEqual(kept.count, 4)
        XCTAssertEqual(kept.first, personal)
        XCTAssertEqual(review.removed, 1)
        var disabled = CustomSnapZone.Layout.leftHalf.zone()
        disabled.isEnabled = false
        let overlap = target([disabled])
        let overlapping = SnapZoneStarters.Review(.essentials, target: overlap)
        XCTAssertEqual(overlapping.additions.count, 2)
        XCTAssertEqual(overlapping.reenabled, 1)
        XCTAssertEqual(overlapping.result(replacing: false, current: overlap)?.first, disabled)
        XCTAssertEqual(overlapping.result(replacing: true, current: overlap)?.first?.isEnabled, true)
    }

    func testRejectsOverflowStaleTargetsAndDuplicateIDs() {
        let original = target((0..<31).map { _ in CustomSnapZone.Layout.center.zone() })
        let review = SnapZoneStarters.Review(.essentials, target: original)
        XCTAssertFalse(review.fits)
        XCTAssertNil(review.result(replacing: false, current: original))
        XCTAssertNil(review.result(replacing: true, current: target(original.zones)))
        XCTAssertNil(review.result(replacing: true, current: target([], presetID: original.presetID)))
        XCTAssertNil(review.result(replacing: true, current: target(original.zones, presetID: original.presetID, selectedID: nil)))
        let duplicated = target([original.zones[0], original.zones[0]])
        XCTAssertNil(SnapZoneStarters.Review(.essentials, target: duplicated).result(replacing: true, current: duplicated))
        let blank = target([])
        XCTAssertTrue(blank.isStarter)
        XCTAssertEqual(SnapZoneStarters.Review(.essentials, target: blank).result(replacing: false, current: blank)?.count, 3)
    }

    @MainActor
    func testPanelStaysInsideItsOwnDisplayDuringEveryRefit() {
        let screen = CGRect(x: -300, y: 100, width: 300, height: 525)
        let anchor = CGRect(x: -20, y: 625, width: 19, height: 24)
        for height in [220, 695, 405, 800] {
            let frame = AOMStatusPanelController.frame(size: CGSize(width: 360, height: CGFloat(height)), under: anchor, visible: screen)
            XCTAssertEqual(frame.width, 284)
            XCTAssertEqual(frame.minX, screen.minX + 8)
            XCTAssertEqual(frame.maxX, screen.maxX - 8)
            XCTAssertEqual(frame.maxY, anchor.minY - 6)
            XCTAssertGreaterThanOrEqual(frame.minY, screen.minY + 8)
        }
    }

    func testMoveRecoveryStopsAfterFourRequestsAndCountsOnlyAffectedIcons() {
        XCTAssertEqual((1...8).compactMap { MenuBarMoveRecovery.retryDelay(after: $0) }, [0.45, 0.9, 1.8])
        func icon(_ ordinal: Int, _ identifier: String) -> AOMMenuShelfItem {
            AOMMenuShelfItem(pid: 11, ownerBundleID: "app", ownerName: "App", title: "",
                             axIdentifier: identifier, ordinal: ordinal, siblings: 2)
        }
        let first = icon(0, "a"), second = icon(1, "b")
        let rows = [MenuBarLayoutItem(item: first, section: .hidden), MenuBarLayoutItem(item: second, section: .shown),
                    MenuBarLayoutItem(item: icon(2, "c"), section: .hidden, lockedReason: "fixed")]
        XCTAssertEqual(MenuBarMoveRecovery.affected(rows, sections: [.hidden]), 1)
        XCTAssertEqual(MenuBarMoveRecovery.affected(rows, sections: []), 0)
        XCTAssertEqual(MenuBarLayoutPolicy.match(first, in: [icon(0, "b"), icon(1, "a")])?.ordinal, 1)
        XCTAssertNil(MenuBarLayoutPolicy.match(first, in: [first, icon(1, "a")]))
        XCTAssertNil(MenuBarLayoutPolicy.match(first, in: [second]))
        XCTAssertNil(MenuBarLayoutPolicy.match(icon(0, ""), in: [icon(0, ""), icon(1, "")]))
    }
}
