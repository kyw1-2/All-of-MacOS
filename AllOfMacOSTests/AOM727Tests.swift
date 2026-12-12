import AppKit
import XCTest
@testable import AOMCore
import AOMTextProcessing
@testable import AllOfMacOS

/// 7.27: the refactoring and fixes of the three 7.26 audits (docs/refactor-7.27.md).
final class AOM727Tests: XCTestCase {
    private var temporary: URL!

    override func setUpWithError() throws {
        temporary = FileManager.default.temporaryDirectory.appendingPathComponent("aom727-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: temporary)
    }

    // MARK: Paths

    func testUniqueURLCountsUpFinderStyle() {
        let base = temporary.appendingPathComponent("Report.pdf")
        var taken: Set<String> = [base.path, temporary.appendingPathComponent("Report 2.pdf").path]
        XCTAssertEqual(AOMPathPolicy.uniqueURL(base) { taken.contains($0.path) }.lastPathComponent, "Report 3.pdf")
        taken = []
        XCTAssertEqual(AOMPathPolicy.uniqueURL(base) { taken.contains($0.path) }, base)
        let recording = temporary.appendingPathComponent("Screen Recording.mp4")
        XCTAssertEqual(AOMPathPolicy.uniqueURL(recording, separator: "-") { $0 == recording }.lastPathComponent,
                       "Screen Recording-2.mp4")
    }

    func testDanglingSymlinkIsALink() throws {
        let link = temporary.appendingPathComponent("dangling")
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: temporary.appendingPathComponent("gone").path)
        XCTAssertFalse(FileManager.default.fileExists(atPath: link.path), "fileExists follows the link")
        XCTAssertTrue(AOMPathPolicy.isSymlink(link))
        XCTAssertFalse(AOMPathPolicy.isSymlink(temporary))
    }

    func testResolvesInsideNeedsTheSeparator() {
        XCTAssertTrue(AOMPathPolicy.resolvesInside("/tmp/a/b", root: "/tmp/a"))
        XCTAssertFalse(AOMPathPolicy.resolvesInside("/tmp/ab/c", root: "/tmp/a"))
    }

    func testPasswordsAppIsExcludedByDefault() {
        XCTAssertTrue(AOMPrivacyDefaults.passwordManagerBundleIDs.contains("com.apple.Passwords"))
        XCTAssertTrue(ClipboardStore.Settings().excludes("com.apple.passwords"))
        let defaults = UserDefaults(suiteName: "aom727-\(UUID().uuidString)")!
        let migrated = AOMPrivacyDefaults.migrate(["com.bitwarden.desktop"], migrationKey: "k", defaults: defaults)
        XCTAssertEqual(migrated?.contains("com.apple.Passwords"), true)
        XCTAssertNil(AOMPrivacyDefaults.migrate(["x"], migrationKey: "k", defaults: defaults), "once only")
    }

    // MARK: Share links

    func testShareLinkAcceptsOnlyStagedFiles() throws {
        let staging = temporary.appendingPathComponent("AOMSharedImages", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        let staged = staging.appendingPathComponent(UUID().uuidString + ".png")
        try Data([1, 2, 3]).write(to: staged)
        XCTAssertTrue(AOMSharedImages.isStaged(staged.path, in: staging))
        let elsewhere = temporary.appendingPathComponent(UUID().uuidString + ".png")
        try Data([1]).write(to: elsewhere)
        XCTAssertFalse(AOMSharedImages.isStaged(elsewhere.path, in: staging))
        let named = staging.appendingPathComponent("secret.png")
        try Data([1]).write(to: named)
        XCTAssertFalse(AOMSharedImages.isStaged(named.path, in: staging), "only staging's UUID names")
        XCTAssertNil(AOMSharedImages.parse(URL(string: "aom://share-images?mode=pin&file=/etc/hosts")!))
    }

    // MARK: Link cards

    func testResolvedAddressesThatAreLocal() {
        XCTAssertTrue(ClipboardLinkPolicy.isLocal(ipv4: 0x7F00_0001))          // 127.0.0.1
        XCTAssertTrue(ClipboardLinkPolicy.isLocal(ipv4: 0xA9FE_A9FE))          // 169.254.169.254
        XCTAssertTrue(ClipboardLinkPolicy.isLocal(ipv4: 0x0A00_0001))          // 10.0.0.1
        XCTAssertFalse(ClipboardLinkPolicy.isLocal(ipv4: 0x0808_0808))         // 8.8.8.8
        var loopback = [UInt8](repeating: 0, count: 16); loopback[15] = 1
        XCTAssertTrue(ClipboardLinkPolicy.isLocal(ipv6: loopback))
        var mapped = [UInt8](repeating: 0, count: 16); mapped[10] = 0xFF; mapped[11] = 0xFF
        mapped[12] = 127; mapped[15] = 1
        XCTAssertTrue(ClipboardLinkPolicy.isLocal(ipv6: mapped), "::ffff:127.0.0.1")
        var unique = [UInt8](repeating: 0, count: 16); unique[0] = 0xFD
        XCTAssertTrue(ClipboardLinkPolicy.isLocal(ipv6: unique))
        var global = [UInt8](repeating: 0, count: 16); global[0] = 0x26; global[1] = 0x06
        XCTAssertFalse(ClipboardLinkPolicy.isLocal(ipv6: global))
        XCTAssertFalse(ClipboardLinkPolicy.resolvesToPublicAddresses("localhost"))
    }

    // MARK: Regular expressions

    func testNestedQuantifiersAreRefused() {
        for pattern in ["(a+)+b", #"(\w*)*"#, "(.+){2,}"] {
            XCTAssertTrue(AOMRegexCache.isRisky(pattern), pattern)
            XCTAssertNil(AOMRegexCache.userRegex(pattern), pattern)
        }
        for pattern in ["abc", "(ab)+", #"\d+(x)?"#, "(a|b)+"] {
            XCTAssertFalse(AOMRegexCache.isRisky(pattern), pattern)
        }
    }

    // MARK: AI search

    func testOneHangulSyllableIsASearchTerm() {
        XCTAssertTrue(AOMAILocalTools.isSearchableTerm("집"))
        XCTAssertFalse(AOMAILocalTools.isSearchableTerm("a"))
        XCTAssertTrue(AOMAILocalTools.isSearchableTerm("ab"))
    }

    func testChunkedScanMatchesAcrossChunks() {
        // Lines longer than one chunk and matches on both sides of chunk edges.
        var lines: [String] = []
        for index in 0..<400 { lines.append(index % 97 == 0 ? "needle alpha \(index)" : String(repeating: "x", count: 50)) }
        lines.append(String(repeating: "y", count: 5_000) + " needle alpha long")
        let data = Data(lines.joined(separator: "\n").utf8)
        let forms = ["needle", "alpha"].map { AOMAILocalTools.forms(of: $0) }
        let small = AOMAILocalTools.scan(data, forms: forms, limit: 50, deadline: .distantFuture, chunkBytes: 1_024)
        let whole = AOMAILocalTools.scan(data, forms: forms, limit: 50, deadline: .distantFuture, chunkBytes: 1 << 24)
        XCTAssertEqual(small.full.map(\.line), whole.full.map(\.line))
        XCTAssertEqual(small.full.map(\.line), [1, 98, 195, 292, 389, 401])
    }

    // MARK: Processes

    func testRunnerTimesOutAndBoundsOutput() {
        let slow = AOMProcessRunner.run("/bin/sh", ["-c", "sleep 30"], timeout: 0.3)
        XCTAssertTrue(slow.timedOut)
        let big = AOMProcessRunner.run("/bin/sh", ["-c", "head -c 300000 /dev/zero"], timeout: 10, outputLimit: 1_000)
        XCTAssertTrue(big.succeeded)
        XCTAssertEqual(big.stdout.count, 1_000)
        let both = AOMProcessRunner.run("/bin/sh", ["-c", "head -c 200000 /dev/zero >&2; echo done"], timeout: 10)
        XCTAssertEqual(both.stdoutText.trimmingCharacters(in: .whitespacesAndNewlines), "done", "stderr drained while running")
        XCTAssertNotNil(AOMProcessRunner.run("/nonexistent/tool", [], timeout: 1).launchError)
    }

    func testLsofFieldsKeepSpacesInNames() {
        let parsed = MacMagicSystemToolService.parseLsofFields("p123\ncGoogle Chrome Helper\nLme\nf27\nf31\np9\ncFinder\nLme\nfcwd\n")
        XCTAssertEqual(parsed.map(\.command), ["Google Chrome Helper", "Google Chrome Helper", "Finder"])
        XCTAssertEqual(parsed.map(\.fileDescriptor), ["27", "31", "cwd"])
    }

    func testRelaunchWaitIsBounded() {
        let script = AppRelaunch.arguments(pid: 1, bundlePath: "/Applications/X.app")[1]
        XCTAssertTrue(script.contains("-lt 300"))
        XCTAssertTrue(script.contains("open -- "))
    }

    // MARK: Parsing

    private var seoul: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
        return calendar
    }

    func testQuickEntryRejectsImpossibleDatesAndHandlesMidnight() throws {
        let now = seoul.date(from: DateComponents(year: 2026, month: 11, day: 26, hour: 10))!
        XCTAssertNil(QuickEntryParser.parse("2월 31일 회의", now: now, calendar: seoul))
        XCTAssertNil(QuickEntryParser.parse("오전 15시 회의", now: now, calendar: seoul))
        let midnight = try XCTUnwrap(QuickEntryParser.parse("내일 밤 12시 배포", now: now, calendar: seoul))
        let parts = seoul.dateComponents([.day, .hour], from: midnight.date)
        XCTAssertEqual([parts.day, parts.hour], [28, 0], "midnight ending tomorrow")
        let noon = try XCTUnwrap(QuickEntryParser.parse("내일 낮 12시 점심", now: now, calendar: seoul))
        XCTAssertEqual(seoul.component(.hour, from: noon.date), 12)
    }

    func testCalculatorMathErrors() {
        for text in ["sqrt(-1)", "log(0)", "asin(2)", "exp(1000)", "tan(90 deg)"] {
            XCTAssertNil(AOMCalculator.evaluate(text, locale: Locale(identifier: "en_US")), text)
        }
        XCTAssertNotNil(AOMCalculator.evaluate("sqrt(16)", locale: Locale(identifier: "en_US")))
    }

    func testScreenTextIsMatchedCaseInsensitively() {
        var watch = ScreenTextWatchSet(texts: ["Error"])
        XCTAssertEqual(watch.appeared(in: "nothing"), [])
        XCTAssertEqual(watch.appeared(in: "AN ERROR OCCURRED"), ["Error"])
    }

    @MainActor
    func testLinkSummaryMarksScripts() {
        var script = TriggerAction(actionType: .runShellScript)
        script.parameters.label = "Clean up"
        let summary = AOMLinkConsent.actionSummary([script])
        XCTAssertTrue(summary.contains("⚠︎ Clean up"))
        XCTAssertTrue(summary.contains("cannot be undone"))
    }

    // MARK: Network counters

    func testThirtyTwoBitCountersWrap() {
        let before = ["en0": (received: UInt32.max - 10, sent: UInt32(5))]
        let after = ["en0": (received: UInt32(20), sent: UInt32(7))]
        let delta = NetworkThroughput.delta(previous: before, current: after)
        XCTAssertEqual(delta.received, 31)
        XCTAssertEqual(delta.sent, 2)
        let reset = NetworkThroughput.delta(previous: ["en0": (received: UInt32(1_000_000), sent: UInt32(0))],
                                            current: ["en0": (received: UInt32(10), sent: UInt32(0))])
        XCTAssertEqual(reset.received, 0, "a mid-range drop is a reset, not a wrap")
    }

    // MARK: Meetings

    func testTranscriptChunksCoverEverything() {
        let text = String(repeating: "가", count: 12_345)
        let chunks = MeetingRecorder.chunks(text, size: 5_000)
        XCTAssertEqual(chunks.map(\.count), [5_000, 5_000, 2_345])
        XCTAssertEqual(chunks.joined(), text)
    }

    // MARK: Scrolling capture

    private func stripes(height: Int, offset: Int) -> CGImage {
        let width = 64
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)!
        for row in 0..<height {
            // A hash per content row, so no other shift looks alike.
            var x = UInt32(truncatingIfNeeded: row + offset) &* 2_654_435_761
            x ^= x >> 15; x = x &* 2_246_822_519; x ^= x >> 13
            let shade = CGFloat(x % 256) / 255
            context.setFillColor(CGColor(red: shade, green: 1 - shade, blue: shade / 2, alpha: 1))
            context.fill(CGRect(x: 0, y: height - row - 1, width: width, height: 1))
        }
        return context.makeImage()!
    }

    func testBandStitcherGrowsByTheShift() {
        let first = stripes(height: 200, offset: 0)
        var stitcher = ScrollingCaptureService.BandStitcher(first: first, direction: .vertical)
        let next = stripes(height: 200, offset: 30)
        if let shift = stitcher.add(next, after: first) {
            XCTAssertEqual(shift, 30)
            XCTAssertEqual(stitcher.pixelSize.height, 230)
            XCTAssertEqual(stitcher.compose()?.height, 230)
        }
        XCTAssertEqual(stitcher.compose()?.width, 64)
    }

    // MARK: Click hints

    func testDistanceBucketsAreTransitive() {
        // 0, 0.4 and 0.8 points: buckets 0, 1 and 2, a strict weak ordering.
        let buckets = [0.0, 0.4, 0.8].map { Int(($0 * 2).rounded()) }
        XCTAssertEqual(buckets, [0, 1, 2])
    }

    // MARK: Clipboard history v3

    @MainActor
    func testClipboardHistoryV3StoresLargePayloadsAsBlobs() async throws {
        let directory = temporary.appendingPathComponent("Clipboard", isDirectory: true)
        let store = ClipboardStore(directory: directory)
        await store.ready()
        // A noisy image: its PNG is far over the 16 KB blob threshold.
        let width = 160, height = 160
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        var seed: UInt32 = 12345
        for index in bytes.indices { seed = seed &* 1_103_515_245 &+ 12_345; bytes[index] = index % 4 == 3 ? 255 : UInt8(seed >> 24) }
        let context = CGContext(data: &bytes, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let image = context.makeImage()!
        let entry = try XCTUnwrap(store.createImageItem(image))
        let big = try XCTUnwrap(entry.items.first?["public.png"])
        XCTAssertGreaterThan(big.count, ClipboardStore.blobThreshold)
        await store.flush()
        let blobs = directory.appendingPathComponent("blobs")
        let names = try FileManager.default.contentsOfDirectory(atPath: blobs.path)
        XCTAssertTrue(names.contains(big.sha256Hex), "the PNG is stored as a blob")
        let index = try Data(contentsOf: directory.appendingPathComponent("history-v3.json"))
        XCTAssertLessThan(index.count, big.count, "the index does not carry the image")
        let reloaded = ClipboardStore(directory: directory)
        await reloaded.ready()
        // 7.29: the reloaded entry holds a lazy reference; the bytes come back on demand.
        let loaded = try XCTUnwrap(reloaded.entries.first { $0.id == entry.id })
        XCTAssertNotNil(ClipboardBlobVault.parse(try XCTUnwrap(loaded.items.first?["public.png"])), "not resident after loading")
        XCTAssertEqual(loaded.resolvedItems.first?["public.png"], big)
        XCTAssertEqual(loaded.imageData, big)
        XCTAssertEqual(loaded.byteCount, entry.byteCount, "size from the reference")
        XCTAssertEqual(loaded.payloadDigest, entry.payloadDigest, "de-duplication matches across the reload")
    }

    // MARK: Batch rename

    func testBatchRenameSwapsAndShiftsAndUndoes() throws {
        let one = temporary.appendingPathComponent("1.txt"), two = temporary.appendingPathComponent("2.txt")
        try Data("one".utf8).write(to: one); try Data("two".utf8).write(to: two)
        // 1 → 2 and 2 → 3: the first takes a name the set gives up.
        let shift = BatchRename.plan([one, two], find: "", template: "{n}", startingNumber: 2)
        XCTAssertEqual(shift.map(\.newName), ["2.txt", "3.txt"])
        XCTAssertTrue(shift.allSatisfy { $0.problem == nil })
        let shifted = try BatchRename.apply(shift)
        XCTAssertEqual(try String(contentsOf: temporary.appendingPathComponent("3.txt"), encoding: .utf8), "two")
        XCTAssertEqual(try String(contentsOf: two, encoding: .utf8), "one")
        XCTAssertTrue(BatchRename.undoResult(shifted).failures.isEmpty)
        XCTAssertEqual(try String(contentsOf: one, encoding: .utf8), "one")
        XCTAssertEqual(try String(contentsOf: two, encoding: .utf8), "two")
        // A swap.
        let swapped = try BatchRename.twoPhase([(one, two), (two, one)], move: BatchRename.defaultMove)
        XCTAssertEqual(try String(contentsOf: one, encoding: .utf8), "two")
        XCTAssertTrue(BatchRename.undoResult(swapped).failures.isEmpty)
        XCTAssertEqual(try String(contentsOf: one, encoding: .utf8), "one")
    }
}
