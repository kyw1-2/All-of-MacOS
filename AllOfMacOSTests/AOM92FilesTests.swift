import AppKit
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.2 (re-review 10): backups, comparisons and the file tools.
final class AOM92FilesTests: XCTestCase {
    private func backup(_ schedule: BackupSet.Schedule) -> BackupSet {
        BackupSet(name: "Work", source: "/a", destination: "/b", schedule: schedule)
    }

    func testABackupThatFailsWaitsLongerEachTime() {
        var set = backup(.daily), now = Date()
        for wait in [3_600, 14_400, 86_400, 86_400] as [TimeInterval] {
            XCTAssertTrue(set.isDue(now: now, destinationAvailable: true))
            set.ended(.failed, at: now)
            XCTAssertFalse(set.isDue(now: now.addingTimeInterval(wait - 1), destinationAvailable: true))
            now += wait
        }
        set.ended(.finished, at: now)
        XCTAssertNil(set.failuresInARow)
        XCTAssertFalse(set.isDue(now: now.addingTimeInterval(86_399), destinationAvailable: true))
        XCTAssertTrue(set.isDue(now: now.addingTimeInterval(86_400), destinationAvailable: true))
    }

    func testAStoppedBackupWaitsForItsNextTurn() {
        var set = backup(.weekly)
        let now = Date()
        set.ended(.stopped, at: now)
        XCTAssertNil(set.lastRun)
        XCTAssertFalse(set.isDue(now: now.addingTimeInterval(6 * 86_400), destinationAvailable: true))
        XCTAssertTrue(set.isDue(now: now.addingTimeInterval(7 * 86_400), destinationAvailable: true))
    }

    func testSetsSavedBeforeAreStillRead() throws {
        let old = """
        [{"id":"6F9619FF-8B86-D011-B42D-00CF4FC964FF","name":"Work","source":"/a","destination":"/b","mode":"mirror",
          "schedule":"daily","safetyNetDays":7,"lastFailed":true}]
        """
        let sets = try JSONDecoder().decode([BackupSet].self, from: Data(old.utf8))
        XCTAssertEqual(sets.first?.schedule, .daily)
        XCTAssertNil(sets.first?.waitsUntil)
    }

    func testAnUnpluggedDiskIsNotThere() {
        let volumes: Set<String> = ["/", "/Volumes/Backup"]
        let connected = { (path: String) in BackupPlanner.isConnected(path, volumes: volumes, exists: { $0 == "/Volumes/Backup" || $0 == "/tmp" }) }
        XCTAssertTrue(connected("/Volumes/Backup"))
        XCTAssertTrue(connected("/Volumes/Backup/Mac"))
        XCTAssertFalse(connected("/Volumes/Backup/Old/Mac"), "its folder isn't there")
        XCTAssertFalse(connected("/Volumes/Away"))
        XCTAssertFalse(connected("/Volumes/Away/Mac"))
    }

    func testABackupOnConnectionRunsWhenItsDiskConnects() {
        var set = backup(.onConnect)
        set.destination = "/Volumes/Disk/Mac"
        let now = Date()
        XCTAssertFalse(set.isDue(now: now, because: .timer, destinationAvailable: true))
        XCTAssertTrue(set.isDue(now: now, because: .launch, destinationAvailable: true))
        XCTAssertTrue(set.isDue(now: now, because: .mounted("/Volumes/Disk"), destinationAvailable: true))
        XCTAssertFalse(set.isDue(now: now, because: .mounted("/Volumes/Disk 2"), destinationAvailable: true))
        XCTAssertFalse(set.isDue(now: now, because: .mounted("/Volumes/Disk"), destinationAvailable: false))
        set.ended(.finished, at: now)
        XCTAssertFalse(set.isDue(now: now.addingTimeInterval(60), because: .mounted("/Volumes/Disk"), destinationAvailable: true))
        XCTAssertTrue(set.isDue(now: now.addingTimeInterval(3_601), because: .mounted("/Volumes/Disk"), destinationAvailable: true))
    }
}
