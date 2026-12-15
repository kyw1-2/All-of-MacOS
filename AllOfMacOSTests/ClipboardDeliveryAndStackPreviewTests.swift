import AOMCore
import AppKit
import ImageIO
import os
import XCTest
@testable import AllOfMacOS

@MainActor
final class ClipboardDeliveryAndStackPreviewTests: XCTestCase {
    func testDestinationRuleDoesNotFormatCopyOnly() {
        var settings = ClipboardStore.Settings()
        settings.plainTextAppList = ["com.apple.Terminal"]
        XCTAssertTrue(settings.pastesPlainText(into: "com.apple.terminal"))
        XCTAssertFalse(settings.pastesPlainText(into: "com.apple.terminal", forDirectPaste: false))
        XCTAssertFalse(settings.pastesPlainText(into: nil))
        settings.plainText = true
        XCTAssertTrue(settings.pastesPlainText(into: "com.apple.terminal", forDirectPaste: false),
                      "An explicitly saved global text preference is independent of the per-app rule")
        XCTAssertFalse(settings.pastesPlainText(into: "com.apple.TextEdit", explicitPlainText: false))
        XCTAssertTrue(settings.pastesPlainText(into: "com.apple.Terminal", explicitPlainText: false),
                      "An intentional always-plain rule still wins for its named destination")
    }

    func testMixedPlainPasteStripsRichTextWithoutRewritingFilesOrImages() throws {
        let string = NSPasteboard.PasteboardType.string.rawValue
        let rich = NSPasteboard.PasteboardType.rtf.rawValue
        let file = NSPasteboard.PasteboardType.fileURL.rawValue
        let png = NSPasteboard.PasteboardType.png.rawValue
        let message = ClipboardEntry(title: "Message", text: "hello", items: [[string: Data("hello".utf8), rich: Data("rich".utf8)]])
        let image = ClipboardEntry(title: "Image", text: "alternative", kind: .image, items: [[png: Data([1, 2, 3])]])
        let reference = ClipboardEntry(title: "File", kind: .file, items: [[file: Data("file:///tmp/test-file".utf8)]])
        XCTAssertEqual(try ClipboardWritePayload.make([message, image, reference], plainText: true, separator: "\n"),
                       [[string: Data("hello".utf8)], image.items[0], reference.items[0]])
        XCTAssertEqual(try ClipboardWritePayload.make([message], plainText: false, separator: "\n"), message.items)
        XCTAssertEqual(try ClipboardWritePayload.make([message, message], plainText: true, separator: "\n"),
                       [[string: Data("hello\nhello".utf8)]])
    }

    func testMenuBarClipboardRequestCannotInheritNewPanelOrOverlay() {
        func canContinue(_ generation: UInt64, _ current: UInt64, shown: Bool,
                         closedForRequest: Bool, anotherOverlay: Bool = false) -> Bool {
            AOMStatusPanelController.ownsClipboardRequest(generation, current: current, isShown: shown,
                closedForRequest: closedForRequest, overlayOwnsKeys: anotherOverlay)
        }
        XCTAssertTrue(canContinue(1, 1, shown: false, closedForRequest: true))
        XCTAssertTrue(canContinue(1, 1, shown: true, closedForRequest: false))
        XCTAssertFalse(canContinue(1, 2, shown: true, closedForRequest: true))
        XCTAssertFalse(canContinue(1, 2, shown: false, closedForRequest: true))
        XCTAssertFalse(canContinue(1, 1, shown: false, closedForRequest: false))
        XCTAssertFalse(canContinue(1, 1, shown: false, closedForRequest: true, anotherOverlay: true))
    }

    func testNewClipboardValueDuringFinalSessionValidationSurvives() async throws {
        let board = NSPasteboard(name: .init("AOMFinalWrite.\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        let store = ClipboardStore(pasteboard: board)
        await store.ready()
        let item = try XCTUnwrap(store.createTextItem("Do not overwrite a newer copy"))
        store.setLifetime(.pasteOnce, entryIDs: [item.id])
        do {
            _ = try await store.writeAsync(entryIDs: [item.id], playSound: false, shouldCommit: {
                // Reproduce a competing pasteboard owner at the last
                // validation, after the asynchronous snapshot check passed.
                board.clearContents()
                board.setString("New owner", forType: .string)
                return true
            })
            XCTFail("the clipboard changed during final validation")
        } catch ClipboardStore.StoreError.cannotWrite { }
        XCTAssertEqual(board.string(forType: .string), "New owner")
        XCTAssertTrue(store.entries.contains { $0.id == item.id && $0.pastesOnce })
        XCTAssertNil(store.lastBurnReceipt)
    }

    func testUnattendedDeliveryNeverSendsAfterFocusOrClipboardChanges() async {
        var sameForeground = false
        var currentVersion = 10
        var sendCount = 0
        let environment = ClipboardPasteDelivery.Environment(
            relinquishFocus: {}, targetIsAlive: { true }, targetIsFrontmost: { sameForeground },
            activateTarget: { false }, clipboardVersion: { currentVersion },
            send: { sendCount += 1; return true })
        let wrongApp = await ClipboardPasteDelivery.deliver(version: 10, environment: environment, attempts: 1)
        XCTAssertEqual(wrongApp, .unavailable)
        sameForeground = true
        currentVersion = 11
        let otherCopy = await ClipboardPasteDelivery.deliver(version: 10, environment: environment, attempts: 1)
        XCTAssertEqual(otherCopy, .clipboardChanged)
        XCTAssertEqual(sendCount, 0)
        let original = await ClipboardPasteDelivery.deliver(version: 11, environment: environment, attempts: 1)
        XCTAssertEqual(original, .pasted)
        XCTAssertEqual(sendCount, 1)
    }

    private func fixtureImage() throws -> Data {
        let context = try XCTUnwrap(CGContext(data: nil, width: 512, height: 256, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 512, height: 256))
        let image = try XCTUnwrap(context.makeImage())
        let data = NSMutableData()
        let dest = try XCTUnwrap(CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(dest, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return data as Data
    }

    func testStackGlyphCacheDoesNotReadPayloadOnHitAndSeparatesSizeAndRevision() async throws {
        let bytes = try fixtureImage()
        let reads = OSAllocatedUnfairLock(initialState: 0)
        let load: @Sendable () -> Data? = { reads.withLock { $0 += 1 }; return bytes }
        let id = UUID(), revision = UUID()
        let cache = ClipboardThumbnailCache()
        let rowPixels = ClipboardStackThumbnail.maximumPixels
        let small = await cache.cancellablePreview(id: id, revision: revision, maximumPixels: rowPixels, load: load)
        let cached = await cache.cancellablePreview(id: id, revision: revision, maximumPixels: rowPixels, load: load)
        let large = await cache.cancellablePreview(id: id, revision: revision, maximumPixels: 600, load: load)
        let edited = await cache.cancellablePreview(id: id, revision: UUID(), maximumPixels: rowPixels, load: load)
        XCTAssertEqual(small?.image?.width, 96)
        XCTAssertTrue(small === cached)
        XCTAssertEqual(large?.image?.width, 512)
        XCTAssertEqual(edited?.image?.width, 96)
        XCTAssertEqual(reads.withLock { $0 }, 3)
    }

    func testCancelledStackGlyphDoesNotReadOriginal() async {
        let worker = DispatchQueue(label: "test.clipboard.stack")
        let blocked = DispatchSemaphore(value: 0)
        worker.async { blocked.wait() }
        let cache = ClipboardThumbnailCache(queue: worker)
        let reads = OSAllocatedUnfairLock(initialState: 0)
        let request = Task {
            await cache.cancellablePreview(id: UUID(), maximumPixels: 96, load: {
                reads.withLock { $0 += 1 }
                return Data([1])
            })
        }
        request.cancel()
        blocked.signal()
        let result = await request.value
        XCTAssertNil(result)
        XCTAssertEqual(reads.withLock { $0 }, 0)
    }
}
