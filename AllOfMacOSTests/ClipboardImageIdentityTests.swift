import AOMCore
import AppKit
import XCTest
@testable import AllOfMacOS

/// No system pasteboard, live OCR or timing assumptions. The isolated
/// recognizer lets an operation land after pixels were read but before commit.
@MainActor
final class ClipboardImageIdentityTests: XCTestCase {
    private let recognized = ClipboardImageText.Recognition(text: "Searchable", lines: [
        ClipboardOCRLine(text: "Searchable", box: CGRect(x: 0.1, y: 0.2, width: 0.4, height: 0.1))
    ])

    private func usingStore(_ body: (ClipboardStore, CGImage) async throws -> Void) async throws {
        let board = NSPasteboard(name: .init("AOMImageIdentity.\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = ClipboardStore(directory: folder, pasteboard: board)
        await store.ready()
        // Uncompressible enough to exercise the real lazy-blob transition.
        let width = 160
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: width, bitsPerComponent: 8,
            bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let count = width * width * 4
        let bytes = try XCTUnwrap(context.data).bindMemory(to: UInt8.self, capacity: count)
        var seed: UInt32 = 37
        for index in 0..<count {
            seed = seed &* 1_103_515_245 &+ 12_345
            bytes[index] = index % 4 == 3 ? 255 : UInt8(seed >> 24)
        }
        let image = try XCTUnwrap(context.makeImage())
        try await body(store, image)
        await store.finishImageIndexing()
        await store.flush()
    }

    func testIndexSurvivesEvictionWhileRecognizingAndReload() async throws {
        try await usingStore { store, image in
            store.imageRecognitionOverride = { [weak store, recognized = self.recognized] _ in
                await store?.flush()
                return recognized
            }
            let made = await store.createImageItem(image)
            let entry = try XCTUnwrap(made)
            XCTAssertGreaterThan(entry.byteCount, ClipboardHistoryArchive.blobThreshold)
            await store.finishImageIndexing()
            let indexed = try XCTUnwrap(store.entries.first)
            XCTAssertNotNil(ClipboardBlobVault.parse(try XCTUnwrap(indexed.items.first?["public.png"])))
            XCTAssertEqual(indexed.contentVersion, entry.contentVersion)
            XCTAssertEqual(indexed.recognizedImageDigest, entry.payloadDigest)
            XCTAssertEqual(indexed.recognizedText, recognized.text)
            XCTAssertEqual(indexed.recognizedLines, recognized.lines)
            await store.flush()
            let board = NSPasteboard(name: .init("AOMImageReload.\(UUID().uuidString)"))
            defer { board.releaseGlobally() }
            let reloaded = ClipboardStore(directory: store.directory, pasteboard: board)
            await reloaded.ready()
            XCTAssertEqual(reloaded.entries.first?.recognizedLines, recognized.lines)
        }
    }

    func testShelfRetainsOnlyThePendingLayoutAcrossEviction() async throws {
        try await usingStore { store, image in
            store.imageRecognitionOverride = { _ in nil }
            let made = await store.createImageItem(image)
            let entry = try XCTUnwrap(made)
            await store.finishImageIndexing()
            store.defersBackgroundUpdates = true
            store.imageRecognitionOverride = { [recognized = self.recognized] _ in recognized }
            let first = await store.recognizedLayout(for: entry.id, revision: entry.contentVersion)
            XCTAssertEqual(first, recognized.lines)
            await store.flush()
            store.imageRecognitionOverride = { _ in XCTFail("Reuse the pending boxes"); return nil }
            let second = await store.recognizedLayout(for: entry.id, revision: entry.contentVersion)
            XCTAssertEqual(second, first)
            XCTAssertNil(store.entries.first?.recognizedLines)
            store.defersBackgroundUpdates = false
            XCTAssertEqual(store.entries.first?.recognizedLines, first)
        }
    }

    func testIdenticalPixelsAfterEditOrDeleteUndoRejectTheOldIndexJob() async throws {
        for edit in [true, false] {
            try await usingStore { store, image in
                store.imageRecognitionOverride = { [weak store, recognized = self.recognized] _ in
                    guard let store, let original = store.entries.first else { return nil }
                    store.imageRecognitionOverride = { _ in nil }
                    if edit {
                        guard let png = original.imageData else { XCTFail("Missing fixture PNG"); return nil }
                        if case .failure(let error) = store.editImage(entryID: original.id,
                            expectedVersion: original.contentVersion, png: png) {
                            XCTFail("Fixture edit rejected: \(error)")
                        }
                    } else {
                        store.delete(entryIDs: [original.id])
                        XCTAssertEqual(store.undoDeletion(), [original.id])
                    }
                    return recognized
                }
                let made = await store.createImageItem(image)
                let entry = try XCTUnwrap(made)
                await store.finishImageIndexing()
                let current = try XCTUnwrap(store.entries.first)
                XCTAssertEqual(current.id, entry.id)
                XCTAssertEqual(current.contentVersion != entry.contentVersion, edit)
                XCTAssertNil(current.recognizedText)
                XCTAssertNil(current.recognizedImageDigest)
            }
        }
    }

    func testDeletedAndRestoredPreviewCannotPublishOrReturnStaleLines() async throws {
        try await usingStore { store, image in
            store.imageRecognitionOverride = { _ in nil }
            let made = await store.createImageItem(image)
            let entry = try XCTUnwrap(made)
            await store.finishImageIndexing()
            store.defersBackgroundUpdates = true
            store.imageRecognitionOverride = { [weak store, recognized = self.recognized] _ in
                store?.imageRecognitionOverride = { _ in nil }
                store?.delete(entryIDs: [entry.id])
                _ = store?.undoDeletion()
                return recognized
            }
            let result = await store.recognizedLayout(for: entry.id, revision: entry.contentVersion)
            XCTAssertTrue(result.isEmpty)
            store.defersBackgroundUpdates = false
            await store.finishImageIndexing()
            XCTAssertEqual(store.entries.first?.id, entry.id)
            XCTAssertNil(store.entries.first?.recognizedLines)
        }
    }
}
