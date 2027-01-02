import AppKit
import XCTest
@testable import AllOfMacOS

/// Pure synthetic regressions. No AX request, actual process, or mouse input.
@MainActor
final class WindowMenuIntegrityPassTests: XCTestCase {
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
