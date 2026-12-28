import XCTest
@testable import AllOfMacOS

final class BackupPlan910Tests: XCTestCase {
    private func reference(_ source: [String: BackupEntry], _ destination: [String: BackupEntry],
                           mode: BackupSet.Mode) -> BackupPlan {
        var plan = BackupPlan()
        for (path, entry) in source.sorted(by: { $0.key < $1.key }) {
            if let existing = destination[path], existing.size == entry.size,
               abs(existing.modified.timeIntervalSince(entry.modified)) <= BackupPlanner.timeTolerance {
                plan.unchanged.append(path)
            } else {
                plan.copies.append(path)
                plan.bytesToCopy += entry.size
            }
        }
        if mode == .mirror {
            plan.deletions = destination.keys.filter { source[$0] == nil && !$0.hasPrefix(BackupEngine.safetyNetFolder) }.sorted()
        }
        return plan
    }

    func testLargeMirrorKeepsCopyAndVerificationOrder() {
        var source: [String: BackupEntry] = [:], destination: [String: BackupEntry] = [:]
        let date = Date(timeIntervalSinceReferenceDate: 100)
        for i in 0..<12000 {
            let key = "Photos/여행/IMG-\(i).heic"
            let entry = BackupEntry(size: Int64(i), modified: date)
            source[key] = entry
            if i % 4 != 0 { destination[key] = entry }
            if i % 17 == 0 { destination[key]?.modified = date.addingTimeInterval(3) }
        }
        destination[".aom-safetynet/kept"] = BackupEntry(size: 300, modified: date)
        destination["obsolete"] = BackupEntry(size: 50, modified: date)
        Speed99.compare("backup-plan-12000", before: {
            self.reference(source, destination, mode: .mirror)
        }, after: {
            BackupPlanner.plan(source: source, destination: destination, mode: .mirror)
        })
        XCTAssertEqual(reference(source, destination, mode: .incremental),
                       BackupPlanner.plan(source: source, destination: destination, mode: .incremental))
        let partial = BackupPlanner.plan(source: BackupScan(entries: source, unreadable: ["other"]),
                                         destination: BackupScan(entries: destination), mode: .mirror)
        XCTAssertEqual(partial.deletions, [])
        XCTAssertEqual(partial.heldDeletions, 1)
    }
}
