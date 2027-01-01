import AppKit
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.3.1, reader 20: the capture history, its cards and pins, and the recording
/// editor. Drawn pictures in folders of their own; no window and no screen.
@MainActor
final class AOM931Read20Tests: XCTestCase {
    private func picture(_ width: Int, _ height: Int) throws -> CGImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(NSColor.blue.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return try XCTUnwrap(context.makeImage())
    }

    private func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock {
            await MainActor.run { CaptureHistory.drainPendingWritesForQuit() }
            try? FileManager.default.removeItem(at: folder)
        }
        return folder
    }

    /// A stored capture whose record says `recorded` points and whose file has `pixels`.
    private func stored(_ kind: CaptureKind, recorded: CGSize, scale: Int, pixels: (Int, Int), in folder: URL) throws -> CaptureHistoryEntry {
        let id = UUID()
        let png = NSBitmapImageRep(cgImage: try picture(pixels.0, pixels.1)).representation(using: .png, properties: [:])
        try XCTUnwrap(png).write(to: folder.appendingPathComponent("\(id.uuidString).png"))
        let row: [String: Any] = ["id": id.uuidString, "kind": kind.rawValue, "capturedAt": 1_000, "scale": scale,
                                  "width": Double(recorded.width), "height": Double(recorded.height), "isPinned": true]
        try JSONSerialization.data(withJSONObject: [row]).write(to: folder.appendingPathComponent("history-v1.json"))
        return try XCTUnwrap(CaptureHistory(directory: folder).entries.first)
    }

    // MARK: The size of a capture

    func testTheSizeIsThePicturesOwnUnlessItIsAPixelOff() {
        func size(_ recorded: CGSize, _ width: Int, _ height: Int, _ scale: CGFloat) -> CGSize {
            CaptureHistory.pointSize(recorded, width: width, height: height, scale: scale)
        }
        XCTAssertEqual(size(CGSize(width: 800, height: 600), 1_600, 1_200, 2), CGSize(width: 800, height: 600))
        XCTAssertEqual(size(CGSize(width: 100.4, height: 50.2), 201, 100, 2), CGSize(width: 100.4, height: 50.2), "as it was on screen, to the fraction")
        XCTAssertEqual(size(CGSize(width: 800, height: 600), 1_600, 12_000, 2), CGSize(width: 800, height: 6_000), "scrolled")
        XCTAssertEqual(size(CGSize(width: 800, height: 600), 1_920, 1_440, 2), CGSize(width: 960, height: 720), "with a background round it")
        XCTAssertEqual(size(.zero, 40, 20, 1), CGSize(width: 40, height: 20))
        XCTAssertEqual(size(.zero, 40, 20, .nan), CGSize(width: 40, height: 20))
    }

    func testANewCaptureIsRecordedAsLargeAsItIs() throws {
        let history = CaptureHistory(directory: try folder())
        let area = CGRect(x: 10, y: 10, width: 40, height: 30)
        let scrolled = history.add(CaptureResult(image: try picture(80, 400), globalRect: area, scale: 2, kind: .scrolling), url: nil)
        XCTAssertEqual(scrolled.pointSize, CGSize(width: 40, height: 200))
        XCTAssertEqual(scrolled.pixelSize, CGSize(width: 80, height: 400))
        let movie = history.add(CaptureResult(image: try picture(32, 20), globalRect: CGRect(x: 0, y: 0, width: 1_440, height: 900),
                                              scale: 2, kind: .videoRecording), url: nil)
        XCTAssertEqual(movie.pointSize, CGSize(width: 1_440, height: 900))
        XCTAssertEqual(movie.pixelSize, CGSize(width: 2_880, height: 1_800), "the recording's, not its small picture's")
        XCTAssertEqual(movie.residentByteCost, 32 * 20 * 4)
    }

    func testRebuildingALateManifestKeepsNewRecordingMetadata() throws {
        let root = try folder(), manifest = root.appendingPathComponent("history-v1.json")
        try FileManager.default.createDirectory(at: manifest, withIntermediateDirectories: false)
        let history = CaptureHistory(directory: root)
        let movie = root.appendingPathComponent("test.mov")
        let entry = history.add(CaptureResult(image: try picture(16, 10), globalRect: CGRect(x: 0, y: 0, width: 160, height: 100),
                                              scale: 2, kind: .videoRecording), url: movie)
        CaptureHistory.drainPendingWritesForQuit()
        try FileManager.default.removeItem(at: manifest)
        let damaged = Data("[{".utf8)
        try damaged.write(to: manifest)
        history.retryUnreadableIndex()
        XCTAssertTrue(history.entries.first === entry)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(history.preservedManifestURL)), damaged)
        let reopened = CaptureHistory(directory: root)
        XCTAssertEqual(reopened.entries.map(\.id), [entry.id])
        XCTAssertEqual(reopened.entries.first?.kind, .videoRecording)
        XCTAssertEqual(reopened.entries.first?.fileURL?.path, movie.path)
        XCTAssertEqual(reopened.entries.first?.isPinned, false)
    }

    func testACaptureRecordedWithAnotherSizeCanBeReadAfterAStart() async throws {
        let entry = try stored(.scrolling, recorded: CGSize(width: 40, height: 30), scale: 2, pixels: (80, 400), in: folder())
        XCTAssertEqual(entry.pixelSize, CGSize(width: 80, height: 400))
        XCTAssertEqual(entry.pointSize, CGSize(width: 40, height: 200))
        let copied = try await CapturePreviewActions.result(entry)
        XCTAssertEqual(copied.image.height, 400)
        let movie = try stored(.videoRecording, recorded: CGSize(width: 1_440, height: 900), scale: 2, pixels: (32, 20), in: folder())
        XCTAssertEqual(movie.pixelSize, CGSize(width: 2_880, height: 1_800))
    }

    // MARK: Pictures that aren't there

    func testAPictureThatIsGoneIsAnErrorNotAnEmptyPixel() async throws {
        let place = try folder()
        let entry = try stored(.area, recorded: CGSize(width: 40, height: 20), scale: 1, pixels: (40, 20), in: place)
        // The index is written again after a start; the picture goes behind it.
        CaptureHistory.drainPendingWritesForQuit()
        try FileManager.default.removeItem(at: place.appendingPathComponent("\(entry.id.uuidString).png"))
        let shown = await entry.loadImage()
        XCTAssertTrue(CaptureHistoryEntry.isEmpty(shown))
        do {
            _ = try await entry.readImage()
            XCTFail("an empty pixel was handed on")
        } catch {
            XCTAssertEqual(error.localizedDescription, CaptureError.unreadable.localizedDescription)
        }
    }

    func testACaptureThatCouldNotBeWrittenIsCountedAndWrittenAgain() async throws {
        try XCTSkipIf(CaptureSettings.historyCapacity == 0)
        // A file where the folder should be: nothing can be written in it.
        let place = try folder().appendingPathComponent("History")
        try Data([1]).write(to: place)
        let history = CaptureHistory(directory: place)
        let entry = history.add(CaptureResult(image: try picture(20, 10), globalRect: CGRect(x: 0, y: 0, width: 20, height: 10), scale: 1, kind: .area), url: nil)
        func settle(_ count: Int) async {
            CaptureHistory.drainPendingWritesForQuit()
            for _ in 0..<200 where history.unwrittenCount != count { await Task.yield() }
        }
        await settle(1)
        XCTAssertEqual(history.unwrittenCount, 1)
        XCTAssertFalse(entry.canEvictResidentImage, "it is nowhere but in memory")
        try FileManager.default.removeItem(at: place)
        history.writeAgain()
        await settle(0)
        XCTAssertEqual(history.unwrittenCount, 0)
        XCTAssertEqual(CaptureHistory(directory: place).entries.map(\.id), [entry.id], "there after the next start")
    }

    // MARK: Pins

    func testEveryPinOpensOnTheScreen() {
        let visible = CGRect(x: -1_440, y: 200, width: 1_440, height: 860)
        for size in [CGSize(width: 1_008, height: 602), CGSize(width: 60, height: 44), visible.size] {
            for number in 0..<60 {
                let origin = PinnedGeometry.origin(number: number, size: size, visible: visible)
                XCTAssertTrue(visible.contains(CGRect(origin: origin, size: size)), "\(number) at \(origin)")
            }
        }
        let first = PinnedGeometry.origin(number: 0, size: CGSize(width: 100, height: 60), visible: visible)
        let second = PinnedGeometry.origin(number: 1, size: CGSize(width: 100, height: 60), visible: visible)
        XCTAssertEqual(first, CGPoint(x: visible.midX - 50, y: visible.midY - 30))
        XCTAssertEqual(second, CGPoint(x: first.x + 24, y: first.y - 24))
    }

    // MARK: Hide Private Info

    func testACardIsFoundBesideOtherDigits() {
        // A test number of the card networks, never a real one.
        let card = "4111 1111 1111 1111"
        func found(_ text: String) -> [String] {
            SensitiveTextScanner.scan(text, categories: [.paymentCard]).map { (text as NSString).substring(with: $0.range) }
        }
        XCTAssertEqual(found(card), [card])
        XCTAssertEqual(found(card + " 12/27"), [card])
        XCTAssertEqual(found("05 " + card), [card])
        XCTAssertEqual(found("1234567 " + card + " 1227 99"), [card])
        XCTAssertEqual(found("3782 822463 10005 0727"), ["3782 822463 10005"])
        XCTAssertEqual(found("4111 1111 1111 1112 12/27"), [])
        XCTAssertEqual(found("2026-12-24 17:03 2026-12-24 1234"), [])
    }

    func testAnAreaCodeInBracketsIsPartOfThePhoneNumber() {
        for number in ["02) 123-4567", "02)123-4567", "(031) 123-4567", "02-123-4567"] {
            XCTAssertEqual(SensitiveTextScanner.scan("Office " + number).map(\.category), [.phone], number)
        }
    }

    // MARK: The recording editor and the menu

    func testPausesAtTheEndsAreCounted() {
        let clips = [AOMStudioClip(start: 0, end: 10)]
        XCTAssertEqual(RecordingExportEditor.pausesCut([0...2, 4...5, 9...10], from: clips), 3)
        XCTAssertEqual(RecordingExportEditor.pausesCut([20...21], from: clips), 0, "outside what is kept")
        XCTAssertEqual(RecordingExportEditor.pausesCut([], from: clips), 0)
    }

    func testTheMenusDesktopIconsItemShowsItsShortcut() {
        XCTAssertEqual(CaptureMenuCommand.toggleDesktopIcons.shortcutAction, .toggleDesktopIcons)
        XCTAssertNil(CaptureMenuCommand.captureWindow.shortcutAction, "its shortcut captures the active window")
    }

    func testTheMenuShowsShortcutsOnSpaceAndFKeys() {
        XCTAssertEqual(CaptureMenu.keyEquivalent(21), "4")
        XCTAssertEqual(CaptureMenu.keyEquivalent(3), "f")
        XCTAssertEqual(CaptureMenu.keyEquivalent(49), " ")
        XCTAssertEqual(CaptureMenu.keyEquivalent(96)?.unicodeScalars.first?.value, UInt32(NSF5FunctionKey))
        XCTAssertNil(CaptureMenu.keyEquivalent(115), "Home")
    }
}
