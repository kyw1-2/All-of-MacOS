@testable import AOMCore
import CoreGraphics
import Darwin
import Foundation
import ImageIO
import XCTest
@testable import AllOfMacOS

/// 8.0.2: improvements drawn from the Ghidra reference set (see each test's MARK).
@MainActor
final class AOM802GhidraTests: XCTestCase {
    // MARK: E1 scroll hot path (Mos CVDisplayLink)

    func testSmoothingTicksAtTheDisplayRate() {
        XCTAssertEqual(WheelFrameInterval.seconds(maximumFramesPerSecond: 60), 1.0 / 60, accuracy: 1e-9)
        XCTAssertEqual(WheelFrameInterval.seconds(maximumFramesPerSecond: 144), 1.0 / 144, accuracy: 1e-9)
        // An unknown rate keeps the old 120 Hz; nonsense rates are clamped.
        XCTAssertEqual(WheelFrameInterval.seconds(maximumFramesPerSecond: 0), 1.0 / 120, accuracy: 1e-9)
        XCTAssertEqual(WheelFrameInterval.seconds(maximumFramesPerSecond: 10), 1.0 / 48, accuracy: 1e-9)
        XCTAssertEqual(WheelFrameInterval.seconds(maximumFramesPerSecond: 1000), 1.0 / 240, accuracy: 1e-9)
    }

    // MARK: N3 per-app smoothing exceptions (Mos per-app list)

    func testSmoothingAndReversingKeepSeparateAppExceptions() {
        let policy = ScrollAppPolicy(reverseExceptions: ["com.example.game"], smoothExceptions: ["com.example.daw"])
        XCTAssertTrue(policy.needsFrontmostApp)
        XCTAssertFalse(policy.allowsReverse(in: "com.example.game"))
        XCTAssertTrue(policy.allowsSmoothing(in: "com.example.game"))
        XCTAssertTrue(policy.allowsReverse(in: "com.example.daw"))
        XCTAssertFalse(policy.allowsSmoothing(in: "com.example.daw"))
        // An unknown frontmost app is never an exception.
        XCTAssertTrue(policy.allowsReverse(in: nil))
        XCTAssertTrue(policy.allowsSmoothing(in: nil))
        XCTAssertFalse(ScrollAppPolicy().needsFrontmostApp)
    }

    // MARK: E2 horizontal wheel mode (Scroll Reverser HorizontalMode)

    func testHorizontalWheelModeIsIndependentOfVertical() {
        XCTAssertEqual(ScrollAxisFlip.wheel(reverseVertical: true, horizontal: .matchVertical),
                       ScrollAxisFlip(vertical: true, horizontal: true))
        XCTAssertEqual(ScrollAxisFlip.wheel(reverseVertical: false, horizontal: .matchVertical),
                       ScrollAxisFlip(vertical: false, horizontal: false))
        XCTAssertEqual(ScrollAxisFlip.wheel(reverseVertical: true, horizontal: .natural),
                       ScrollAxisFlip(vertical: true, horizontal: false))
        XCTAssertEqual(ScrollAxisFlip.wheel(reverseVertical: false, horizontal: .reversed),
                       ScrollAxisFlip(vertical: false, horizontal: true))
        XCTAssertFalse(ScrollAxisFlip.wheel(reverseVertical: false, horizontal: .natural).any)
    }

    func testReversingOnlyTheHorizontalAxisLeavesVerticalAlone() throws {
        let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 2,
                                          wheel1: 3, wheel2: 2, wheel3: 0))
        ScrollWheelReverser.reverse(event, flip: ScrollAxisFlip(vertical: false, horizontal: true))
        XCTAssertEqual(event.getIntegerValueField(.scrollWheelEventDeltaAxis1), 3)
        XCTAssertEqual(event.getIntegerValueField(.scrollWheelEventDeltaAxis2), -2)
    }

    // MARK: N1 OCR request coalescing and result cache (TextSniper gate + cache)

    func testConcurrentRequestsForOneKeyShareOneComputation() async throws {
        let cache = CoalescingResultCache<String, Int>(countLimit: 4)
        async let first = cache.value(for: "capture") {
            try await Task.sleep(nanoseconds: 50_000_000)
            return 7
        }
        async let second = cache.value(for: "capture") {
            try await Task.sleep(nanoseconds: 50_000_000)
            return 8
        }
        let results = try await [first, second]
        // Whichever request reached the cache first did the work for both.
        XCTAssertEqual(results[0], results[1])
        let again = try await cache.value(for: "capture") { 9 }
        XCTAssertEqual(again, results[0])
        let computations = await cache.computations
        XCTAssertEqual(computations, 1)
    }

    func testAFailedComputationIsNotCached() async throws {
        struct Failure: Error {}
        let cache = CoalescingResultCache<String, Int>(countLimit: 4)
        do {
            _ = try await cache.value(for: "capture") { throw Failure() }
            XCTFail("expected the failure to reach the caller")
        } catch {}
        let value = try await cache.value(for: "capture") { 3 }
        XCTAssertEqual(value, 3)
        await cache.removeAll()
        let fresh = try await cache.value(for: "capture") { 4 }
        XCTAssertEqual(fresh, 4)
    }

    func testOCRKeyChangesWithPixelsAndOptions() {
        let pixels = Data([1, 2, 3, 4])
        let same = OCRCacheKey(width: 1, height: 1, bytesPerRow: 4, pixels: pixels, options: "a")
        XCTAssertEqual(same, OCRCacheKey(width: 1, height: 1, bytesPerRow: 4, pixels: Data([1, 2, 3, 4]), options: "a"))
        XCTAssertNotEqual(same, OCRCacheKey(width: 1, height: 1, bytesPerRow: 4, pixels: Data([1, 2, 3, 5]), options: "a"))
        XCTAssertNotEqual(same, OCRCacheKey(width: 1, height: 1, bytesPerRow: 4, pixels: pixels, options: "b"))
    }

    // MARK: N2 per-app plain-text paste (Pure Paste)

    func testListedAppsAlwaysGetPlainText() throws {
        var settings = ClipboardStore.Settings()
        settings.plainTextAppList = [" com.apple.Terminal "]
        XCTAssertTrue(settings.pastesPlainText(into: "com.apple.terminal"))
        XCTAssertFalse(settings.pastesPlainText(into: "com.apple.TextEdit"))
        XCTAssertFalse(settings.pastesPlainText(into: nil))
        settings.plainText = true
        XCTAssertTrue(settings.pastesPlainText(into: "com.apple.TextEdit"))
        settings.plainTextAppList = []
        XCTAssertNil(settings.plainTextApps)
    }

    func testSettingsSavedBeforeThePlainTextListStillDecode() throws {
        let old = try JSONEncoder().encode(ClipboardStore.Settings())
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: old) as? [String: Any])
        object.removeValue(forKey: "plainTextApps")
        let decoded = try JSONDecoder().decode(ClipboardStore.Settings.self,
                                               from: JSONSerialization.data(withJSONObject: object))
        XCTAssertEqual(decoded.plainTextAppList, [])
    }

    // MARK: N5 uninstall and cleanup Undo (AppCleaner trashURL restore)

    private func withUndoFolders(_ body: (URL, URL, URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("AOM802-\(UUID().uuidString)")
        let trash = root.appendingPathComponent("Trash", isDirectory: true)
        let original = root.appendingPathComponent("Library/Caches", isDirectory: true)
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: original, withIntermediateDirectories: true)
        try body(root, trash, original)
    }

    /// Exercise receipt issuance as well as restore, without using system Trash.
    private func trashedReceipts(_ originals: [URL], into trash: URL) -> CleanupTools.TrashOutcome {
        let selected = originals.map { CleanupCandidate(url: $0, size: 1, note: "Fixture") }
        return CleanupTools.moveToTrash(selected) { reference in
            let original = try XCTUnwrap((reference as NSURL).filePathURL)
            let landed = trash.appendingPathComponent(original.lastPathComponent)
            try FileManager.default.moveItem(at: original, to: landed)
            return landed
        }
    }

    func testUndoPutsTrashedItemsBackAndNeverOverwrites() throws {
        try withUndoFolders { root, trash, original in
            let movable = original.appendingPathComponent("com.example.app")
            let occupied = original.appendingPathComponent("taken.plist")
            let emptied = original.appendingPathComponent("gone")
            for file in [movable, occupied, emptied] { try Data("old".utf8).write(to: file) }
            let moved = trashedReceipts([movable, occupied, emptied], into: trash)
            XCTAssertTrue(moved.failures.isEmpty, moved.summary)
            XCTAssertEqual(moved.trashed.count, 3)
            try Data("new".utf8).write(to: occupied)
            try FileManager.default.moveItem(at: trash.appendingPathComponent("gone"),
                                             to: root.appendingPathComponent("already-moved"))
            let outcome = CleanupTools.restoreFromTrash(moved.trashed)
            XCTAssertEqual(outcome.restored, [movable])
            XCTAssertEqual(outcome.failures.count, 2)
            XCTAssertEqual(outcome.retryable.map(\.original), [occupied])
            XCTAssertEqual(try String(contentsOf: movable, encoding: .utf8), "old")
            XCTAssertEqual(try String(contentsOf: occupied, encoding: .utf8), "new")
            XCTAssertTrue(FileManager.default.fileExists(atPath: trash.appendingPathComponent("taken.plist").path))
            XCTAssertTrue(outcome.summary.contains("2 could not be put back"))
        }
    }

    func testUndoRequiresAnExactTrashReceipt() throws {
        try withUndoFolders { _, trash, original in
            let file = original.appendingPathComponent("cache")
            let unrelated = trash.appendingPathComponent("another-cache")
            let actual = trash.appendingPathComponent("cache")
            try Data([1]).write(to: file)
            try Data([2]).write(to: unrelated)
            let candidate = CleanupCandidate(url: file, size: 1, note: "Fixture")
            let outcome = CleanupTools.moveToTrash([candidate]) { reference in
                let source = try XCTUnwrap((reference as NSURL).filePathURL)
                try FileManager.default.moveItem(at: source, to: actual)
                return unrelated
            }
            XCTAssertEqual(outcome.moved, [file])
            XCTAssertTrue(outcome.trashed.isEmpty)
            XCTAssertTrue(outcome.summary.contains("manually in Finder"))
            XCTAssertEqual(try Data(contentsOf: unrelated), Data([2]))
            XCTAssertEqual(try Data(contentsOf: actual), Data([1]))
        }
    }

    func testUndoRefusesAReusedTrashSlot() throws {
        try withUndoFolders { root, trash, original in
            let file = original.appendingPathComponent("cache")
            try Data([1]).write(to: file)
            let receipt = try XCTUnwrap(trashedReceipts([file], into: trash).trashed.first)
            let held = root.appendingPathComponent("first-item")
            try FileManager.default.moveItem(at: receipt.inTrash, to: held)
            try Data([2]).write(to: receipt.inTrash)
            let outcome = CleanupTools.restoreFromTrash([receipt])
            XCTAssertTrue(outcome.restored.isEmpty)
            XCTAssertTrue(outcome.retryable.isEmpty)
            XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
            XCTAssertEqual(try Data(contentsOf: held), Data([1]))
            XCTAssertEqual(try Data(contentsOf: receipt.inTrash), Data([2]))
        }
    }

    func testUndoRefusesAReplacedOriginalDirectory() throws {
        try withUndoFolders { root, trash, original in
            let file = original.appendingPathComponent("cache")
            try Data([1]).write(to: file)
            let receipt = try XCTUnwrap(trashedReceipts([file], into: trash).trashed.first)
            let oldFolder = root.appendingPathComponent("previous-parent")
            try FileManager.default.moveItem(at: original, to: oldFolder)
            try FileManager.default.createDirectory(at: original, withIntermediateDirectories: false)
            let outcome = CleanupTools.restoreFromTrash([receipt])
            XCTAssertTrue(outcome.restored.isEmpty)
            XCTAssertEqual(outcome.retryable, [receipt])
            XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
            XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: oldFolder.path).isEmpty)
            XCTAssertEqual(try Data(contentsOf: receipt.inTrash), Data([1]))
        }
    }

    func testUndoRestoresAReviewableDirectoryAsOneItem() throws {
        try withUndoFolders { _, trash, original in
            let package = original.appendingPathComponent("Fixture.bundle", isDirectory: true)
            try FileManager.default.createDirectory(at: package, withIntermediateDirectories: false)
            let contents = package.appendingPathComponent("Contents")
            try Data([3]).write(to: contents)
            let receipt = try XCTUnwrap(trashedReceipts([package], into: trash).trashed.first)
            let outcome = CleanupTools.restoreFromTrash([receipt])
            XCTAssertEqual(outcome.restored, [package])
            XCTAssertEqual(try Data(contentsOf: contents), Data([3]))
        }
    }

    private struct HostedTrashFixtureIdentity: Equatable {
        let device: dev_t
        let inode: ino_t
        let bornSeconds: Int
        let bornNanoseconds: Int

        static func read(_ url: URL) -> Self? {
            url.withUnsafeFileSystemRepresentation { name in
                var status = stat()
                guard let name, lstat(name, &status) == 0,
                      status.st_mode & S_IFMT == S_IFREG, status.st_nlink == 1, status.st_uid == geteuid() else { return nil }
                return Self(device: status.st_dev, inode: status.st_ino,
                            bornSeconds: status.st_birthtimespec.tv_sec, bornNanoseconds: status.st_birthtimespec.tv_nsec)
            }
        }
    }

    func testHostedGitHubUndoUsesTheRealTrashAndKeepsACollision() throws {
        let env = ProcessInfo.processInfo.environment
        guard env["GITHUB_ACTIONS"] == "true", env["RUNNER_ENVIRONMENT"] == "github-hosted",
              env["RUNNER_OS"] == "macOS", env["GITHUB_REPOSITORY"] == "kyw1-2/All-of-MacOS",
              NSUserName() == "runner" else {
            throw XCTSkip("The real Trash is only exercised on the repository's disposable GitHub-hosted macOS runner.")
        }
        try withUndoFolders { _, _, original in
            let files = FileManager.default
            let prefix = "AOM802-N5-CI-\(UUID().uuidString)-"
            let originals = [original.appendingPathComponent(prefix + "restore.txt"),
                             original.appendingPathComponent(prefix + "collision.txt")]
            let payloads = [Data("first disposable fixture".utf8), Data("second disposable fixture".utf8)]
            for (url, payload) in zip(originals, payloads) { try payload.write(to: url) }
            let exactFiles = try originals.map { url in
                (try XCTUnwrap((url as NSURL).fileReferenceURL()), try XCTUnwrap(HostedTrashFixtureIdentity.read(url)))
            }
            defer {
                // Never list or empty Trash. Even if an assertion fails,
                // clean only a UUID-named regular file with our exact identity.
                for (reference, identity) in exactFiles {
                    if let current = (reference as NSURL).filePathURL, current.lastPathComponent.hasPrefix(prefix),
                       HostedTrashFixtureIdentity.read(current) == identity {
                        try? files.removeItem(at: current)
                    }
                }
            }
            let candidates = zip(originals, payloads).map { url, payload in
                CleanupCandidate(url: url, size: Int64(payload.count), note: "GitHub CI fixture")
            }
            let moved = CleanupTools.moveToTrash(candidates)
            XCTAssertTrue(moved.failures.isEmpty, moved.summary)
            XCTAssertEqual(moved.moved, originals)
            XCTAssertEqual(moved.trashed.count, 2)
            let collisionReceipt = try XCTUnwrap(moved.trashed.first(where: { $0.original == originals[1] }))
            XCTAssertFalse(files.fileExists(atPath: originals[0].path))
            XCTAssertFalse(files.fileExists(atPath: originals[1].path))

            let blocker = Data("disposable collision blocker".utf8)
            try blocker.write(to: originals[1])
            let undone = CleanupTools.restoreFromTrash(moved.trashed)
            XCTAssertEqual(undone.restored, [originals[0]], undone.summary)
            XCTAssertEqual(undone.retryable, [collisionReceipt])
            XCTAssertEqual(try Data(contentsOf: originals[0]), payloads[0])
            guard try Data(contentsOf: originals[1]) == blocker else { return XCTFail("Undo changed the collision blocker") }
            XCTAssertEqual(HostedTrashFixtureIdentity.read(collisionReceipt.inTrash), exactFiles[1].1)

            try files.removeItem(at: originals[1])
            let retried = CleanupTools.restoreFromTrash(undone.retryable)
            XCTAssertEqual(retried.restored, [originals[1]], retried.summary)
            XCTAssertEqual(try Data(contentsOf: originals[1]), payloads[1])
        }
    }

    // MARK: E5 unchanged script output isn't redrawn (SwiftBar content setter)

    func testScriptOutputSignatureChangesOnlyWithWhatIsShown() {
        let base = MenuBarScriptOutput.signature(stdout: "12:00\n---\nOpen", failure: nil, dark: true)
        XCTAssertEqual(base, MenuBarScriptOutput.signature(stdout: "12:00\n---\nOpen", failure: nil, dark: true))
        XCTAssertNotEqual(base, MenuBarScriptOutput.signature(stdout: "12:01\n---\nOpen", failure: nil, dark: true))
        XCTAssertNotEqual(base, MenuBarScriptOutput.signature(stdout: "12:00\n---\nOpen", failure: nil, dark: false))
        XCTAssertNotEqual(base, MenuBarScriptOutput.signature(stdout: "12:00\n---\nOpen", failure: "Exit code 1", dark: true))
    }

    // MARK: N4 streamable menu bar scripts (SwiftBar StreamablePlugin)

    func testStreamSeparatorStartsANewMenu() {
        var buffer = MenuBarStreamBuffer()
        for line in ["CPU 10%", "---", "Details"] { buffer.append(line) }
        XCTAssertEqual(buffer.content, "CPU 10%\n---\nDetails")
        buffer.append(" ~~~ ")
        XCTAssertEqual(buffer.content, "")
        XCTAssertEqual(buffer.resets, 1)
        buffer.append("CPU 12%")
        XCTAssertEqual(MenuBarScriptOutput.parse(buffer.content).title?.text, "CPU 12%")
        for index in 0..<(MenuBarStreamBuffer.lineLimit + 10) { buffer.append("line \(index)") }
        XCTAssertEqual(buffer.lines.count, MenuBarStreamBuffer.lineLimit)
    }

    func testStreamableScriptsAreFoundByTheirSwiftBarTag() throws {
        XCTAssertTrue(MenuBarStreamBuffer.isStreamable(header: "#!/bin/zsh\n# <swiftbar.type>streamable</swiftbar.type>\n"))
        XCTAssertFalse(MenuBarStreamBuffer.isStreamable(header: "#!/bin/zsh\necho hi\n"))
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("AOM802-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data("#!/bin/zsh\n# <swiftbar.type>streamable</swiftbar.type>\necho hi\n".utf8)
            .write(to: folder.appendingPathComponent("live.sh"))
        try Data("#!/bin/zsh\necho hi\n".utf8).write(to: folder.appendingPathComponent("clock.1m.sh"))
        let scripts = MenuBarScripts.scan(folder)
        XCTAssertEqual(scripts.map(\.name), ["clock", "live"])
        XCTAssertEqual(scripts.map(\.isStreamable), [false, true])
    }

    // MARK: E3 window capture hover uses one window-list snapshot (AltTab)

    func testWindowSnapshotKeepsNormalWindowsFrontToBack() {
        func info(_ id: Int, layer: Int, _ rect: CGRect, owner: String) -> [String: Any] {
            [kCGWindowNumber as String: id, kCGWindowLayer as String: layer, kCGWindowOwnerPID as String: pid_t(42),
             kCGWindowOwnerName as String: owner, kCGWindowName as String: "W\(id)",
             kCGWindowBounds as String: rect.dictionaryRepresentation as NSDictionary as! [String: Any]]
        }
        let snapshot = WindowHitSnapshot(windowInfo: [
            info(1, layer: 25, CGRect(x: 0, y: 0, width: 500, height: 30), owner: "Menu"),
            info(2, layer: 0, CGRect(x: 100, y: 100, width: 300, height: 200), owner: "Front"),
            info(3, layer: 0, CGRect(x: 0, y: 0, width: 800, height: 600), owner: "Back"),
            info(4, layer: 0, CGRect(x: 10, y: 10, width: 20, height: 20), owner: "Tiny"),
        ], takenAt: 10)
        XCTAssertEqual(snapshot.candidates.map(\.windowID), [2, 3])
        XCTAssertEqual(snapshot.hit(CGPoint(x: 150, y: 150))?.appName, "Front")
        XCTAssertEqual(snapshot.hit(CGPoint(x: 15, y: 15))?.appName, "Back")
        XCTAssertNil(snapshot.hit(CGPoint(x: 900, y: 900)))
        XCTAssertTrue(snapshot.isFresh(at: 10.2))
        XCTAssertFalse(snapshot.isFresh(at: 10.6))
        XCTAssertFalse(snapshot.isFresh(at: 9))
    }

    // MARK: E4 stack rows use bounded thumbnails (Yoink CGImageSource thumbnails)

    func testStackThumbnailsAreBoundedNotFullImages() async throws {
        let side = 2_000
        let context = try XCTUnwrap(CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        let image = try XCTUnwrap(context.makeImage())
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        let preview = await ClipboardThumbnailCache(queue: DispatchQueue(label: "aom802.thumbs"))
            .cancellablePreview(id: UUID(), data: data as Data)
        let thumbnail = try XCTUnwrap(preview?.image)
        XCTAssertLessThanOrEqual(max(thumbnail.width, thumbnail.height), 600)
        XCTAssertEqual(preview?.dimensions, "2000 × 2000")
    }
}
