import AppKit
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 7.27.1: the defects a review of 7.27.0 found (docs/refactor-7.27.md, "7.27.1").
final class AOM7271Tests: XCTestCase {
    private var temporary: URL!

    override func setUpWithError() throws {
        temporary = FileManager.default.temporaryDirectory.appendingPathComponent("aom7271-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: temporary)
    }

    // MARK: Clipboard history v3 markers

    func testIndexValuesEscapeTextThatLooksLikeAMarker() {
        let hex = String(repeating: "ab", count: 32)
        let samples = ["AOMBLOB1:test", "AOMBLOB1:" + hex, "AOMRAW1:x", "AOMBLOB1:", "plain"].map { Data($0.utf8) }
        for data in samples {
            let stored = ClipboardStore.indexValue(for: data, blobName: nil)
            XCTAssertEqual(ClipboardStore.parseIndexValue(stored, format: ClipboardStore.blobFormat), .inline(data),
                           String(decoding: data, as: UTF8.self))
        }
        let reference = ClipboardStore.indexValue(for: Data(), blobName: hex)
        XCTAssertEqual(ClipboardStore.parseIndexValue(reference, format: ClipboardStore.blobFormat), .blob(hex))
        // A 7.27.0 index (no format): copied text that is not a reference stays text.
        XCTAssertEqual(ClipboardStore.parseIndexValue(Data("AOMBLOB1:test".utf8), format: nil), .inline(Data("AOMBLOB1:test".utf8)))
        XCTAssertEqual(ClipboardStore.parseIndexValue(Data("AOMRAW1:x".utf8), format: nil), .inline(Data("AOMRAW1:x".utf8)))
    }

    @MainActor
    func testCopiedMarkerTextSurvivesAReload() async throws {
        let directory = temporary.appendingPathComponent("Clipboard", isDirectory: true)
        let store = ClipboardStore(directory: directory)
        await store.ready()
        let texts = ["AOMBLOB1:test", "AOMBLOB1:" + String(repeating: "0", count: 64), "AOMRAW1:keep"]
        let ids = texts.compactMap { store.createTextItem($0)?.id }
        XCTAssertEqual(ids.count, texts.count)
        await store.flush()
        let reloaded = ClipboardStore(directory: directory)
        await reloaded.ready()
        for (id, text) in zip(ids, texts) {
            let entry = try XCTUnwrap(reloaded.entries.first { $0.id == id }, text)
            XCTAssertEqual(entry.items.first?[NSPasteboard.PasteboardType.string.rawValue].map { String(decoding: $0, as: UTF8.self) }, text)
        }
    }

    // MARK: Share extension staging

    func testShareStagingIsOneFolderInTheExtensionsContainer() {
        XCTAssertEqual(AOMSharedImages.stagingDirectory, AOMSharedImageStaging.directory)
        let path = AOMSharedImageStaging.directory.path
        XCTAssertTrue(path.hasSuffix("/Library/Containers/com.kyw.allofmacos.annotationshare/Data/tmp/AOMSharedImages"), path)
        let home = String(cString: getpwuid(getuid())!.pointee.pw_dir)
        XCTAssertTrue(path.hasPrefix(home + "/"), "the account's real home, not a container's")
    }

    // MARK: Scrolling capture

    private func columns(width: Int, height: Int, offset: Int) -> CGImage {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)!
        for column in 0..<width {
            var x = UInt32(truncatingIfNeeded: column + offset) &* 2_654_435_761
            x ^= x >> 15; x = x &* 2_246_822_519; x ^= x >> 13
            let shade = CGFloat(x % 256) / 255
            context.setFillColor(CGColor(red: shade, green: 1 - shade, blue: shade / 2, alpha: 1))
            context.fill(CGRect(x: column, y: 0, width: 1, height: height))
        }
        return context.makeImage()!
    }

    func testHorizontalShiftIsRefinedWithTheRightSign() {
        // 1,600 px wide: the coarse search is 1/10 scale, so the refinement runs.
        for shift in [10, 90] {
            let first = columns(width: 1_600, height: 240, offset: 0)
            let next = columns(width: 1_600, height: 240, offset: shift)
            XCTAssertEqual(ScrollingCaptureService.horizontalShift(from: first, to: next), CGFloat(shift))
        }
    }

    // MARK: Regular expressions

    func testNestedAndOverlappingRepeatsAreRisky() {
        for pattern in ["((a)+)+", "(?:(a+))+", "(a|aa)+", "(foo|foobar)+", "(|a)+", "(a{2,5})+"] {
            XCTAssertTrue(AOMRegexCache.isRisky(pattern), pattern)
        }
        for pattern in ["(a|b)+", "(?:com|net)+", #"\(a+\)+"#, "[(+]+", "(ab){3}", "Mail — (.*)"] {
            XCTAssertFalse(AOMRegexCache.isRisky(pattern), pattern)
        }
    }

    // MARK: Deadlines and processes

    func testDeadlineAnswersACancelThatCameFirst() async {
        let task = Task { () -> Bool in
            withUnsafeCurrentTask { $0?.cancel() }
            let started = Date()
            do {
                _ = try await ScreenCaptureService.withDeadline(seconds: 5) {
                    try await Task.sleep(nanoseconds: 5_000_000_000); return 1
                }
                return false
            } catch {
                return error is CancellationError && Date().timeIntervalSince(started) < 1
            }
        }
        let answeredAtOnce = await task.value
        XCTAssertTrue(answeredAtOnce)
    }

    func testRunnerDoesNotWaitForAGrandchildHoldingThePipe() {
        let started = Date()
        let result = AOMProcessRunner.run("/bin/sh", ["-c", "(sleep 5 &); echo hi"], timeout: 10)
        XCTAssertEqual(result.stdoutText.trimmingCharacters(in: .whitespacesAndNewlines), "hi")
        XCTAssertLessThan(Date().timeIntervalSince(started), 3)
    }

    // MARK: Gesture statistics

    @MainActor
    func testStatisticsMoveToTheFileOnlyWhenWritten() throws {
        let suite = "AOM7271.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let old = GestureStatistics(defaults: defaults)
        old.recordDetection("swipe")
        old.flushPendingWrites()
        XCTAssertNotNil(defaults.data(forKey: "AOMGestureStatistics.v2"))
        // A file that cannot be written: the defaults entry stays.
        _ = GestureStatistics(defaults: defaults, fileURL: URL(fileURLWithPath: "/dev/null/stats.json"))
        XCTAssertNotNil(defaults.data(forKey: "AOMGestureStatistics.v2"), "kept when the write failed")
        // A writable file: written, then dropped from defaults.
        let file = temporary.appendingPathComponent("gesture-stats-v2.json")
        let moved = GestureStatistics(defaults: defaults, fileURL: file)
        XCTAssertEqual(moved.totalGestures, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        XCTAssertNil(defaults.data(forKey: "AOMGestureStatistics.v2"))
    }
}
