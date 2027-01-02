import AppKit
import XCTest
@testable import AllOfMacOS

/// Pure synthetic regressions. No AX request, actual process, or mouse input.
@MainActor
final class WindowMenuIntegrityPassTests: XCTestCase {
    func testPartialWindowObservationCannotAuthorizeLayoutPersistenceOrUniqueMatch() {
        func coverage(_ expected: Int, _ finished: Int, _ partial: Int, _ windows: Int) -> Bool {
            WindowManager.WindowReadCoverage(expectedApps: expected, finishedApps: finished,
                                             partialApps: partial, eligibleWindows: windows).complete
        }
        XCTAssertTrue(coverage(2, 2, 0, 100))
        XCTAssertFalse(coverage(2, 1, 0, 25), "App did not answer before the deadline")
        XCTAssertFalse(coverage(2, 2, 1, 25), "An app's individual AX window read was incomplete")
        XCTAssertFalse(coverage(2, 2, 0, 101), "An unseen twin beyond the cap might change restore matching")
        XCTAssertTrue(coverage(0, 0, 0, 0), "A complete empty observation is different from partial")
    }

    func testLayoutDisplaySnapshotRequiresSameGeometryAndRecognizableIdentifiers() {
        func display(_ id: String, x: CGFloat = 0, width: CGFloat = 800) -> WindowManager.LayoutDisplay {
            .init(id: id, frame: CGRect(x: x, y: 0, width: width, height: 600),
                  visible: CGRect(x: x, y: 24, width: width, height: 576))
        }
        let before = [display("one"), display("two", x: 800)]
        XCTAssertTrue(WindowManager.validLayoutDisplays(before: before, after: before))
        XCTAssertFalse(WindowManager.validLayoutDisplays(before: before, after: Array(before.reversed())))
        XCTAssertFalse(WindowManager.validLayoutDisplays(before: before, after: [display("one")]))
        XCTAssertFalse(WindowManager.validLayoutDisplays(before: before, after: [display("one"), display("two", x: 800, width: 750)]))
        let duplicate = [display("one"), display("one", x: 800)]
        XCTAssertFalse(WindowManager.validLayoutDisplays(before: duplicate, after: duplicate))
        let missing = [display("")]
        XCTAssertFalse(WindowManager.validLayoutDisplays(before: missing, after: missing))
        let invalid = [display("one", width: 0)]
        XCTAssertFalse(WindowManager.validLayoutDisplays(before: invalid, after: invalid))
    }

    func testApplicationEnhancedUILeaseReleasesOnlyAfterLastMatchingWindow() {
        var lease = WindowManager.PlacementLease(owner: "original-process")
        XCTAssertTrue(lease.join("original-process"))
        XCTAssertFalse(lease.join("replacement-process"))
        XCTAssertNil(lease.leave("replacement-process"))
        XCTAssertEqual(lease.users, 2)
        XCTAssertEqual(lease.leave("original-process"), false)
        XCTAssertEqual(lease.users, 1)
        XCTAssertEqual(lease.leave("original-process"), true)
        XCTAssertNil(lease.leave("original-process"), "Duplicate completion cannot restore twice")
    }

    func testMenuPartialSourceCannotActivateEvenAgainstCompleteFreshWalk() {
        let item = AOMMenuShelfItem(pid: 42, ownerBundleID: "com.example.synthetic",
                                   ownerName: "Synthetic", title: "Menu", axIdentifier: "MenuID",
                                   ordinal: 0, canShowMenu: true)
        let live = [AOMMenuShelfPolicy.Live(identifier: "MenuID", title: "Menu")]
        XCTAssertEqual(AOMMenuShelfPolicy.resolve(item, in: live, requireMenuID: true), 0)
        var partial = item
        partial.scanComplete = false
        XCTAssertFalse(partial.canOpenIdentifiedMenu)
        XCTAssertNil(AOMMenuShelfPolicy.resolve(partial, in: live))
        XCTAssertNil(AOMMenuShelfPolicy.resolve(partial, in: live, requireMenuID: true))
        XCTAssertNil(MenuBarLayoutPolicy.match(partial, in: [item]))
        XCTAssertNil(MenuBarLayoutPolicy.match(item, in: [partial]))
        XCTAssertEqual(MenuBarLayoutPolicy.match(item, in: [item]), item)
        XCTAssertNil(MenuBarClick.match(partial, in: .init(items: [item])))
        XCTAssertNil(MenuBarClick.match(item, in: .init(items: [partial])))
    }

    func testMenuInventoryMigrationWaitsButLaterPerAppObservationsCanPersist() {
        func policy(_ current: Bool = true, _ complete: Bool = true, _ unchanged: Bool = true,
                    _ migration: Bool = true, _ geometry: Bool = true) -> MenuBarLayoutPolicy.Persistence {
            MenuBarLayoutPolicy.persistence(current: current, complete: complete,
                                            arrangementUnchanged: unchanged, migrationPending: migration,
                                            seedGeometryAvailable: geometry)
        }
        for result in [policy(false), policy(true, false), policy(true, true, false),
                       policy(true, true, true, true, false)] {
            XCTAssertFalse(result.seed)
            XCTAssertFalse(result.rememberApps)
        }
        XCTAssertTrue(policy().seed)
        XCTAssertTrue(policy().rememberApps)
        let laterPartial = policy(true, false, true, false, false)
        XCTAssertFalse(laterPartial.seed)
        XCTAssertTrue(laterPartial.rememberApps, "An unrelated slow app must not prevent saving a complete app observation after migration")
        let staleLater = policy(false, true, true, false, true)
        XCTAssertFalse(staleLater.rememberApps)
    }

    func testTransientProcessCannotBecomePersistedNativeMenuApp() {
        let item = AOMMenuShelfItem(pid: 42, ownerBundleID: "pid:42", ownerName: "Synthetic",
                                   title: "Menu", axIdentifier: "MenuID", ordinal: 0)
        XCTAssertNotNil(MenuBarLayoutPolicy.lockedReason(item, ownPID: 1, native: true))
        XCTAssertNil(MenuBarLayoutPolicy.lockedReason(item, ownPID: 1, native: false))
    }
}
