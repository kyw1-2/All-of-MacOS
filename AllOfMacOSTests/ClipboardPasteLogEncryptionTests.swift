import Security
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// F-05: the paste log must serialise a burst of records so the newest events
/// win, make `erase()` final against an in-flight write, and keep the log
/// encrypted at rest without ever falling back to plaintext.
@MainActor
final class ClipboardPasteLogEncryptionTests: XCTestCase {

    private func makeDirectory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("aom-pastelog-f05-\(UUID().uuidString)")
    }

    /// Reversible, non-JSON cipher so the encrypted path is deterministic and
    /// does not depend on the login Keychain.
    private var testCipher: PasteLogCipher {
        PasteLogCipher(isEncrypted: true,
                       seal: { Data($0.map { $0 ^ 0xA5 }) },
                       open: { Data($0.map { $0 ^ 0xA5 }) })
    }

    private func event(_ index: Int) -> ClipboardPasteEvent {
        ClipboardPasteEvent(entryID: UUID(), itemClass: .link,
                            sourceBundleID: "src.\(index)", destinationBundleID: "dst",
                            destinationKind: .search, date: Date(timeIntervalSince1970: Double(index)))
    }

    func testErasePasteLogPreservesUnexpectedFolderAndReportsFailure() async throws {
        let dir = makeDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let log = ClipboardPasteLog(directory: dir, cipher: testCipher, saveDelay: 0)
        let folder = dir.appendingPathComponent("paste-events-v2.encrypted")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let child = folder.appendingPathComponent("keep")
        try Data([2]).write(to: child)
        var failed = false
        log.reportEraseFailure = { failed = true }
        log.erase()
        await log.flush()
        for _ in 0..<100 where !failed { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(failed)
        XCTAssertNotNil(log.lastError)
        XCTAssertEqual(try Data(contentsOf: child), Data([2]))
    }

    func testRapidRecordsKeepNewestAndEraseIsFinal() async {
        let dir = makeDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let log = ClipboardPasteLog(directory: dir, cipher: testCipher, saveDelay: 0)
        let events = (0..<64).map { event($0) }
        for e in events { log.record(e) } // no await between records
        await log.flush()

        XCTAssertEqual(ClipboardPasteLog(directory: dir, cipher: testCipher, saveDelay: 0).events, events,
                       "a burst must persist in order, newest last")

        // An erase that races a still-pending debounce must win.
        for index in 64..<80 { log.record(event(index)) }
        log.erase()
        await log.flush()
        XCTAssertTrue(ClipboardPasteLog(directory: dir, cipher: testCipher, saveDelay: 0).events.isEmpty,
                      "erase must not be resurrected by an in-flight write")
    }

    /// Regression for the F-05 revision guard: every `scheduleSave()` must claim
    /// a fresh revision (`writeRevision.next()`) so a superseded debounce is
    /// discarded at write time. A long debounce keeps the scheduled snapshots
    /// pending, so `flush()` must still persist the newest snapshot rather than
    /// be discarded as stale by the revision check.
    func testFlushAfterPendingScheduleStillWritesNewestSnapshot() async {
        let dir = makeDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let log = ClipboardPasteLog(directory: dir, cipher: testCipher, saveDelay: 60_000_000_000)
        let expected = [event(0), event(1)]
        log.record(expected[0])
        log.record(expected[1])
        await log.flush()

        XCTAssertEqual(ClipboardPasteLog(directory: dir, cipher: testCipher, saveDelay: 0).events,
                       expected,
                       "flush must persist the newest snapshot even when a debounce was pending")
    }

    func testEncryptedAtRestAndReadBack() async throws {
        let dir = makeDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let log = ClipboardPasteLog(directory: dir, cipher: testCipher, saveDelay: 0)
        let events = (0..<3).map { event($0) }
        for e in events { log.record(e) }
        await log.flush()

        let encryptedURL = dir.appendingPathComponent("paste-events-v2.encrypted")
        XCTAssertTrue(FileManager.default.fileExists(atPath: encryptedURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent("paste-events.json").path),
                       "the encrypted log must not leave a plaintext sibling")

        let raw = try Data(contentsOf: encryptedURL)
        XCTAssertNil(try? JSONDecoder().decode([ClipboardPasteEvent].self, from: raw),
                     "the on-disk log must not be readable plaintext JSON")
        XCTAssertEqual(ClipboardPasteLog(directory: dir, cipher: testCipher, saveDelay: 0).events, events)
    }

    func testKeychainFailureNeverFallsBackToPlaintext() async {
        let dir = makeDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let failing = PasteLogCipher(isEncrypted: true,
                                     seal: { _ in throw ClipboardArchiveEncryption.Failure.keychain(-25308) },
                                     open: { $0 })
        let log = ClipboardPasteLog(directory: dir, cipher: failing, saveDelay: 0)
        log.record(event(1))
        await log.flush()
        XCTAssertNotNil(log.lastError)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent("paste-events.json").path),
                       "a Keychain failure must not write plaintext")
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent("paste-events-v2.encrypted").path))
    }

    /// The key is a file since 8.17, here in the tests' own folder; the login
    /// Keychain is never asked.
    func testRealKeychainCipherRoundTrips() async throws {
        let dir = makeDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        XCTAssertTrue(ClipboardArchiveEncryption.keyFile.path.hasPrefix(FileManager.default.temporaryDirectory.path))
        let (status, stored) = ClipboardArchiveEncryption.sources.readKeychain()
        XCTAssertEqual(status, errSecItemNotFound)
        XCTAssertNil(stored)
        _ = try ClipboardArchiveEncryption.encrypt(Data("probe".utf8))
        let log = ClipboardPasteLog(directory: dir, cipher: .keychain, saveDelay: 0)
        let expected = event(9)
        log.record(expected)
        await log.flush()
        let raw = try Data(contentsOf: dir.appendingPathComponent("paste-events-v2.encrypted"))
        XCTAssertNil(try? JSONDecoder().decode([ClipboardPasteEvent].self, from: raw))
        XCTAssertEqual(ClipboardPasteLog(directory: dir, cipher: .keychain, saveDelay: 0).events, [expected])
    }

    /// F-05 revision regression: a persist queued by an older snapshot must not
    /// overwrite a newer one that lands first. The first snapshot is parked at
    /// the `willPersist` seam, a newer snapshot is flushed, then the stale
    /// snapshot is released; its revision must make it discard itself.
    func testStaleQueuedSnapshotCannotOverwriteNewerOne() async {
        let dir = makeDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let gate = PasteLogWriteGate()
        let log = ClipboardPasteLog(directory: dir, cipher: testCipher, saveDelay: 0,
                                    willPersist: { await gate.holdFirst() },
                                    didPersist: { await gate.noteSettled() })
        let first = event(1)
        let second = event(2)

        log.record(first)
        await gate.waitUntilHeld()    // [first] is parked before it reaches the queue

        log.record(second)
        await log.flush()             // [first, second] lands while [first] is parked

        await gate.release()          // let the parked [first] reach the queue
        await gate.waitForSettled(2)  // and finish (discarded as stale)

        XCTAssertEqual(ClipboardPasteLog(directory: dir, cipher: testCipher, saveDelay: 0).events,
                       [first, second],
                       "a stale snapshot released after a newer write must be discarded")

        log.erase()
        await log.flush()
        XCTAssertTrue(ClipboardPasteLog(directory: dir, cipher: testCipher, saveDelay: 0).events.isEmpty,
                      "erase must stay terminal after the stale write settled")
    }
}

/// Deterministic F-05 race seam. Parks the first paste-log write before it is
/// handed to the serial queue and reports how many writes have settled.
private actor PasteLogWriteGate {
    private var held = false
    private var heldWaiter: CheckedContinuation<Void, Never>?
    private var releaseWaiter: CheckedContinuation<Void, Never>?
    private var released = false
    private var settled = 0
    private var settledWaiters: [(target: Int, continuation: CheckedContinuation<Void, Never>)] = []

    /// The first call parks until `release()`; later calls return immediately.
    func holdFirst() async {
        guard !held else { return }
        held = true
        heldWaiter?.resume()
        heldWaiter = nil
        if released { return }
        await withCheckedContinuation { releaseWaiter = $0 }
    }

    func waitUntilHeld() async {
        if held { return }
        await withCheckedContinuation { heldWaiter = $0 }
    }

    func release() {
        released = true
        releaseWaiter?.resume()
        releaseWaiter = nil
    }

    func noteSettled() {
        settled += 1
        let ready = settledWaiters.filter { settled >= $0.target }
        settledWaiters.removeAll { settled >= $0.target }
        for waiter in ready { waiter.continuation.resume() }
    }

    func waitForSettled(_ target: Int) async {
        if settled >= target { return }
        await withCheckedContinuation { settledWaiters.append((target, $0)) }
    }
}
