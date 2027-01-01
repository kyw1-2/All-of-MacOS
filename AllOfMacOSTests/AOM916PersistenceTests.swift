import AppKit
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

@MainActor
final class AOM916PersistenceTests: XCTestCase {
    private func folder() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }

    func testUnavailableLinkIsNotAnEmptyFirstRun() throws {
        let file = try folder().appendingPathComponent("history.json")
        XCTAssertNil(try AOMCheckedFile.readIfPresent(file))
        try FileManager.default.createSymbolicLink(atPath: file.path, withDestinationPath: "unavailable")
        XCTAssertThrowsError(try AOMCheckedFile.readIfPresent(file))
        let loaded = AOMCheckedFile.load(file, owner: "History") { $0 }
        XCTAssertEqual(loaded.problem("History")?.blocksSaving, true)
        XCTAssertTrue(AOMPathPolicy.isSymlink(file))
        XCTAssertThrowsError(try DisplayPresetGallery.load(from: file))
        let display = DisplayPresetStore(url: file)
        display.load()
        XCTAssertNotNil(display.loadError)
    }

    func testQuitKeepsDamagedRestHistoryAndClosesLegacyRest() throws {
        let root = try folder(), file = root.appendingPathComponent("rest.json")
        let broken = Data("{\"rests\":[".utf8)
        try broken.write(to: file)
        let logger = AOMRestLogger(url: file)
        logger.start()
        logger.stop()
        let kept = try XCTUnwrap(FileManager.default.contentsOfDirectory(atPath: root.path).first { $0.hasPrefix("rest.unreadable-") })
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent(kept)), broken)
        try Data(#"{"rests":[],"since":100}"#.utf8).write(to: file)
        let now = Date(timeIntervalSinceReferenceDate: 160)
        logger.start(now: now)
        logger.stop(now: now + 1)
        XCTAssertEqual(logger.log.rests, [DateInterval(start: now - 60, duration: 60)])
        XCTAssertEqual(try JSONDecoder().decode(AOMRestLog.self, from: Data(contentsOf: file)), logger.log)
    }

    func testRecentJumpPreservesDamageAndReadsISOHistory() throws {
        let root = try folder(), file = root.appendingPathComponent("recent-folders.json")
        let broken = Data("[{".utf8)
        try broken.write(to: file)
        FilesRecentFolderStore(fileURL: file).note(root)
        FilesAtomicWriter.flush()
        let kept = try XCTUnwrap(FileManager.default.contentsOfDirectory(atPath: root.path).first { $0.hasPrefix("recent-folders.unreadable-") })
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent(kept)), broken)
        try Data(#"[{"path":"/previous","date":"2026-12-24T00:00:00Z"}]"#.utf8).write(to: file)
        FilesRecentFolderStore(fileURL: file).note(root)
        FilesAtomicWriter.flush()
        let jumps = FilesRecentFolderStore.load(from: file)
        XCTAssertEqual(jumps.count, 2)
        XCTAssertEqual(jumps.last?.path, "/previous")
    }

    func testFolderRulesDistinguishLegacyMissingListsFromUnreadableLists() throws {
        let store = FolderRulesStore(directory: try folder())
        func load(_ json: String) throws -> FolderRulesStore.LoadedConfig {
            try Data(json.utf8).write(to: store.configURL)
            return store.loadConfig { FolderRulesConfig() }
        }
        XCTAssertEqual(try load("{}").config.decodeLosses, 0)
        let json = #"{"folders":null,"rules":{"unexpected":true}}"#
        let damaged = try load(json)
        XCTAssertEqual(damaged.config.decodeLosses, 2)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(damaged.setAside)), Data(json.utf8))
        XCTAssertNotNil(try load(#"{"version":999,"rules":[]}"#).savesBlocked)
        try FileManager.default.createSymbolicLink(atPath: store.stateURL.path, withDestinationPath: "unavailable")
        XCTAssertNotNil(store.loadMemoryReport().problem)
    }

    func testActivityNeedsAReadableOriginalOrACopyOfDamagedUndoSteps() throws {
        let root = try folder(), store = FolderRulesStore(directory: root)
        XCTAssertEqual(store.loadActivity(), [])
        let damaged = Data(#"[{"fileName":"older","steps":[{"action":42}]},{"fileName":"legacy"}]"#.utf8)
        try damaged.write(to: store.activityURL)
        let lines = try XCTUnwrap(store.loadActivity())
        XCTAssertEqual(lines.map(\.fileName), ["older", "legacy"])
        XCTAssertEqual(lines.map(\.lostSteps), [true, false])
        try store.save(activity: lines)
        let copy = try XCTUnwrap(FileManager.default.contentsOfDirectory(atPath: root.path).first { $0.hasPrefix("activity.damaged-") })
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent(copy)), damaged)
        try FileManager.default.removeItem(at: store.activityURL)
        try FileManager.default.createSymbolicLink(atPath: store.activityURL.path, withDestinationPath: "unavailable")
        XCTAssertNil(store.loadActivity())
    }

    func testBrokenDesktopJournalStillBringsTheIconsBack() throws {
        let file = try folder().appendingPathComponent("desktop.json")
        var setting: Bool? = false
        var restarts = 0
        let icons = RecordingDesktopIcons(journal: file, finder: .init(
            read: { setting }, write: { setting = $0 }, restart: { restarts += 1 }))
        for json in ["{", #"{"previous":"maybe"}"#, #"{"unknown":"true"}"#] {
            (setting, restarts) = (false, 0)
            try Data(json.utf8).write(to: file)
            icons.restore()
            XCTAssertNil(setting, "hide() had found them showing")
            XCTAssertEqual(restarts, 1)
            XCTAssertFalse(icons.isHidingIcons)
            // Shown again by the person meanwhile: their setting stays.
            (setting, restarts) = (true, 0)
            try Data(json.utf8).write(to: file)
            icons.restore()
            XCTAssertEqual(setting, true)
            XCTAssertEqual(restarts, 0)
            XCTAssertFalse(icons.isHidingIcons)
        }
        (setting, restarts) = (false, 0)
        try Data("{}".utf8).write(to: file)
        icons.restore()
        XCTAssertNil(setting)
        XCTAssertEqual(restarts, 1)
        XCTAssertFalse(icons.isHidingIcons)
    }

    func testFocusRecoveryClearsOnlyTheTakeThatSucceeded() throws {
        let file = try folder().appendingPathComponent("focus.json")
        let original = RecordingFocus.journalURL, runner = RecordingFocus.runner
        defer { RecordingFocus.runner = runner; RecordingFocus.journalURL = original }
        RecordingFocus.journalURL = file
        var finish: ((Bool) -> Void)?
        RecordingFocus.runner = { name, done in XCTAssertEqual(name, "Off"); finish = done }
        let legacy = ["offShortcut": "Off"]
        XCTAssertTrue(RecordingSystemState.write(legacy, to: file))
        RecordingFocus.recoverAfterUnexpectedExit()
        XCTAssertEqual(RecordingSystemState.read(file)?["offShortcut"], "Off")
        try XCTUnwrap(finish)(false)
        XCTAssertEqual(RecordingSystemState.read(file)?["offShortcut"], "Off")
        RecordingFocus.recoverAfterUnexpectedExit()
        let newer = ["offShortcut": "Off", "take": "next"]
        XCTAssertTrue(RecordingSystemState.write(newer, to: file))
        try XCTUnwrap(finish)(true)
        XCTAssertEqual(RecordingSystemState.read(file), newer)
        RecordingFocus.recoverAfterUnexpectedExit()
        try XCTUnwrap(finish)(true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testFocusRecoveryGivesUpOnAShortcutThatNeverWorks() throws {
        let file = try folder().appendingPathComponent("focus.json")
        let original = RecordingFocus.journalURL, runner = RecordingFocus.runner
        defer { RecordingFocus.runner = runner; RecordingFocus.journalURL = original }
        RecordingFocus.journalURL = file
        var asked = 0
        RecordingFocus.runner = { _, done in asked += 1; done(false) }
        XCTAssertTrue(RecordingSystemState.write(["offShortcut": "Renamed"], to: file))
        for _ in 0..<6 { RecordingFocus.recoverAfterUnexpectedExit() }
        XCTAssertEqual(asked, RecordingFocus.recoveryTries)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testScratchpadNeverReplacesTemporarilyUnavailableNotes() throws {
        let root = try folder(), file = root.appendingPathComponent("notes.json")
        try FileManager.default.createSymbolicLink(atPath: file.path, withDestinationPath: "later.json")
        let store = ScratchpadStore(fileURL: file)
        XCTAssertTrue(store.notes.first?.text.contains("not saved") == true)
        let bytes = Data("[]".utf8)
        try bytes.write(to: root.appendingPathComponent("later.json"))
        store.add("new")
        store.saveNow()
        XCTAssertTrue(AOMPathPolicy.isSymlink(file))
        XCTAssertEqual(try Data(contentsOf: file), bytes)
    }

    func testQuitRetriesNotesAfterStorageRecoversWithoutAnotherEdit() throws {
        let directory = try folder().appendingPathComponent("scratch")
        let file = directory.appendingPathComponent("notes.json")
        let store = ScratchpadStore(fileURL: file)
        try Data().write(to: directory)
        store.add("kept")
        store.saveNow()
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        try FileManager.default.removeItem(at: directory)
        store.saveNow()
        XCTAssertEqual(ScratchpadStore(fileURL: file).notes.map(\.text), ["kept"])
    }

    func testQuitDrainsTheLastQueuedChatSnapshot() throws {
        let center = NotificationCenter(), file = try folder().appendingPathComponent("chats.json")
        let writer = AOMLatestWriter(url: file, center: center)
        writer.write { Data("old".utf8) }
        writer.write { Data("[]".utf8) }
        center.post(name: NSApplication.willTerminateNotification, object: nil)
        XCTAssertEqual(try Data(contentsOf: file), Data("[]".utf8))
    }

    func testUnreadableSyncStateNeverFallsBackToAnOlderDeletionBaseline() throws {
        let root = try folder(), connection = UUID(), key = "sync-v2:ab"
        let store = RemoteSyncBaselines(folder: root)
        let entry = FileSyncPlanner.Entry(size: 4, modified: Date(timeIntervalSinceReferenceDate: 100))
        let old = ["one": FileSyncPlanner.Baseline(local: entry, remote: entry)]
        let earlier = root.appendingPathComponent("Earlier/ab.json")
        let current = root.appendingPathComponent(connection.uuidString + "/ab.json")
        try AOMAtomicFileStore.write(JSONEncoder().encode(old), to: earlier)
        XCTAssertEqual(store.load(key, connection: connection), old)
        try FileManager.default.createDirectory(at: current.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: current.path, withDestinationPath: "unavailable")
        XCTAssertTrue(store.load(key, connection: connection).isEmpty)
        store.save([:], key, connection: connection)
        XCTAssertTrue(AOMPathPolicy.isSymlink(current))
        XCTAssertTrue(FileManager.default.fileExists(atPath: earlier.path))
        try FileManager.default.removeItem(at: current)
        let damaged = Data("{".utf8)
        try damaged.write(to: current)
        store.save([:], key, connection: connection)
        let copy = try XCTUnwrap(FileManager.default.subpathsOfDirectory(atPath: root.path).first { $0.contains("ab.json.unreadable-") })
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent(copy)), damaged)
        XCTAssertTrue(store.load(key, connection: connection).isEmpty)
    }

    func testForgettingAPinDoesNotEraseAnUnreadableRecoveryJournal() throws {
        let name = "pin-recovery-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let key = WindowPinRestoration.key
        XCTAssertEqual(WindowPinRestoration.entries(in: defaults)?.count, 0)
        let damaged = Data("[{".utf8)
        defaults.set(damaged, forKey: key)
        XCTAssertNil(WindowPinRestoration.entries(in: defaults))
        WindowPinRestoration.forget(7, defaults: defaults)
        XCTAssertEqual(defaults.data(forKey: key), damaged)
        let legacy = WindowPinRestoration.Entry(windowID: 7, pid: 1, bundleID: "fixture", launchDate: Date(), frame: .zero)
        defaults.set(try JSONEncoder().encode([legacy]), forKey: key)
        XCTAssertEqual(WindowPinRestoration.entries(in: defaults)?.first?.windowID, 7)
        WindowPinRestoration.forget(7, defaults: defaults)
        XCTAssertNil(defaults.object(forKey: key))
    }
}
