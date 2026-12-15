import AOMCore
import AppKit
import XCTest
@testable import AllOfMacOS

@MainActor
final class ClipboardImageEditTests: XCTestCase {
    private func image() throws -> CGImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8,
            bytesPerRow: 8, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        return try XCTUnwrap(context.makeImage())
    }

    func testReplacementRequiresOriginalRevisionAndPreservesMetadata() async throws {
        let now = Date()
        var entry = ClipboardEntry(title: "Edited title", kind: .image, pinboardIDs: [UUID()], items: [["public.png": Data([1])]])
        entry.recognizedText = "stale"
        entry.recognizedImageDigest = "old"
        entry.recognizedLines = []
        let version = entry.contentVersion
        let replacement = try ClipboardImageEdit.replacement(for: entry, version: version, png: Data([2]), at: now).get()
        XCTAssertEqual(replacement.id, entry.id)
        XCTAssertEqual(replacement.title, entry.title)
        XCTAssertEqual(replacement.pinboardIDs, entry.pinboardIDs)
        XCTAssertNotEqual(replacement.contentVersion, version)
        XCTAssertNil(replacement.recognizedText)
        XCTAssertNil(replacement.recognizedLines)
        XCTAssertNil(replacement.recognizedImageDigest)
        XCTAssertEqual(replacement.items, [["public.png": Data([2])]])
        XCTAssertEqual(ClipboardImageEdit.replacement(for: replacement, version: version, png: Data([3]), at: now), .failure(.changed))
        XCTAssertEqual(ClipboardImageEdit.replacement(for: entry, version: version, png: Data(), at: now), .failure(.encoding))
        XCTAssertEqual(ClipboardImageEdit.replacement(for: entry, version: version,
            png: Data(count: ClipboardStore.maximumEntryBytes + 1), at: now), .failure(.tooLarge))
        entry.expiresAt = now
        XCTAssertEqual(ClipboardImageEdit.replacement(for: entry, version: version, png: Data([4]), at: now), .failure(.changed))
    }

    func testDelayedEncodingCannotCommitAfterTimeoutCancelOrNewRequest() async throws {
        let image = try image()
        var encoders = [@MainActor (Data?) -> Void]()
        var timers = [@MainActor () -> Void]()
        var results: [ClipboardImageEdit.Outcome] = []
        var now: TimeInterval = 0
        let edit = ClipboardImageEdit(expectedVersion: UUID(), encode: { _, reply in encoders.append(reply) },
            commit: { _, _ in XCTFail("Must not stage"); return .failure(.unavailable) },
            confirm: { _, _ in XCTFail("Must not persist") },
            schedule: { timers.append($0) }, now: { now })
        edit.apply(image) { results.append($0) }
        edit.apply(image) { results.append($0) }
        XCTAssertEqual(results, [.failure(.busy)])
        now = 20
        encoders[0](Data([1])) // The timer itself has not run yet.
        edit.apply(image) { results.append($0) }
        timers[0]()
        encoders[0](Data([2]))
        encoders[1](nil)
        edit.apply(image) { results.append($0) }
        edit.cancel()
        timers[2]()
        encoders[2](Data([3]))
        XCTAssertEqual(results, [.failure(.busy), .failure(.timedOut), .failure(.encoding)])
    }

    func testRequiresPositiveReceiptAndRetryUsesOnlyTheLastStagedVersion() async throws {
        let image = try image()
        let original = UUID()
        var staged = [original]
        var replies = [@MainActor (Bool) -> Void]()
        var timers = [@MainActor () -> Void]()
        var results: [ClipboardImageEdit.Outcome] = []
        let edit = ClipboardImageEdit(expectedVersion: original, encode: { _, reply in reply(Data([1])); reply(Data([2])) },
            commit: { version, _ in
                XCTAssertEqual(version, staged.last)
                let new = UUID()
                staged.append(new)
                return .success(new)
            }, confirm: { version, reply in
                XCTAssertEqual(version, staged.last)
                replies.append(reply)
            }, schedule: { timers.append($0) }, now: { 0 })
        edit.apply(image) { results.append($0) }
        XCTAssertTrue(results.isEmpty, "Staging a change is not success")
        replies[0](false)
        edit.apply(image) { results.append($0) }
        timers[1]()
        edit.apply(image) { results.append($0) }
        replies[1](true) // stale completion for the previous write
        XCTAssertEqual(results, [.failure(.unconfirmed), .failure(.unconfirmed)])
        replies[2](true)
        timers[2]()
        XCTAssertEqual(staged.count, 4)
        XCTAssertEqual(results.last, .success(staged[3]))
        XCTAssertEqual(results.count, 3)
    }

    func testStaleHistoryOrMissingStoreDoesNotStartAWrite() async throws {
        let image = try image()
        for failure in [ClipboardImageEdit.Failure.changed, .unavailable, .tooLarge] {
            let edit = ClipboardImageEdit(expectedVersion: UUID(), encode: { _, reply in reply(Data([1])) },
                commit: { _, _ in .failure(failure) }, confirm: { _, _ in XCTFail("Unexpected write") },
                schedule: { _ in }, now: { 0 })
            var result: ClipboardImageEdit.Outcome?
            edit.apply(image) { result = $0 }
            XCTAssertEqual(result, .failure(failure))
            XCTAssertTrue(AnnotationEditorView.isProblem(failure.message))
        }
    }

    func testHistoryReceiptRequiresSuccessfulIsolatedIndexWriteAndCurrentVersion() async throws {
        struct Fixture: Codable {
            var entries: [ClipboardEntry]
            var boards: [ClipboardPinboard] = []
            var version = 1
        }
        let board = NSPasteboard(name: .init("AOMImageReceipt.\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: folder) }
        let file = folder.appendingPathComponent("history-v3.json")
        var entry = ClipboardEntry(title: "Fixture", kind: .image, items: [["public.png": Data([1])]])
        entry.recognizedImageDigest = entry.payloadDigest // no OCR needed
        try JSONEncoder().encode(Fixture(entries: [entry])).write(to: file)
        let store = ClipboardStore(directory: folder, pasteboard: board)
        await store.ready()
        XCTAssertEqual(store.editImage(entryID: UUID(), expectedVersion: entry.contentVersion, png: Data([2])), .failure(.changed))
        XCTAssertEqual(store.editImage(entryID: entry.id, expectedVersion: UUID(), png: Data([2])), .failure(.changed))
        let stale = await store.confirmEditedImage(entryID: entry.id, version: UUID())
        XCTAssertFalse(stale)
        let saved = await store.confirmEditedImage(entryID: entry.id, version: entry.contentVersion)
        XCTAssertTrue(saved)
        XCTAssertEqual(try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: file)).entries.first?.contentVersion, entry.contentVersion)
        // A directory at the fixture's index URL makes the next write fail.
        try fm.moveItem(at: file, to: folder.appendingPathComponent("saved-fixture"))
        try fm.createDirectory(at: file, withIntermediateDirectories: false)
        let failed = await store.confirmEditedImage(entryID: entry.id, version: entry.contentVersion)
        XCTAssertFalse(failed)
        XCTAssertEqual(store.entries.first?.contentVersion, entry.contentVersion)
    }
}
