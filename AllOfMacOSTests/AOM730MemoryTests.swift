import AppKit
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 7.30 memory and modularization pass (docs/design-7.30.md § 6): the blob
/// cache is read through by one-pass scans, the shared icon cache.
@MainActor
final class AOM730MemoryTests: XCTestCase {
    private func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("aom730mem-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    func testOnePassReadsDoNotFillThePasteCache() async throws {
        let directory = try temporaryFolder().appendingPathComponent("Clipboard", isDirectory: true)
        let store = ClipboardStore(directory: directory)
        await store.ready()
        let text = String(repeating: "api line\n", count: 4_000)
        _ = store.createTextItem(text)
        await store.flush()
        let entry = try XCTUnwrap(store.entries.first)
        let raw = try XCTUnwrap(entry.items.first?[NSPasteboard.PasteboardType.string.rawValue])
        XCTAssertNotNil(ClipboardBlobVault.parse(raw), "the payload lives in its blob")

        ClipboardBlobVault.shared.clearCache()
        // The secret scan reads every text blob once: through, not into the cache.
        let scanned = ClipboardBlobVault.shared.resolve(raw, caching: false)
        XCTAssertEqual(scanned.map { String(decoding: $0, as: UTF8.self) }, text)
        XCTAssertEqual(ClipboardBlobVault.shared.cachedByteCount, 0)
        _ = ClipboardSecretScanner.textualForms(of: entry)
        XCTAssertEqual(ClipboardBlobVault.shared.cachedByteCount, 0, "the scanner reads through")

        // Paste and preview still reuse it.
        _ = ClipboardBlobVault.shared.resolve(raw)
        XCTAssertGreaterThan(ClipboardBlobVault.shared.cachedByteCount, 0)
        ClipboardBlobVault.shared.clearCache()
        XCTAssertEqual(ClipboardBlobVault.shared.cachedByteCount, 0)
    }

    func testIconsComeFromOneCache() throws {
        AOMIconCache.removeAll()
        let path = FileManager.default.temporaryDirectory.path
        XCTAssertTrue(AOMIconCache.file(path) === AOMIconCache.file(path), "a second read is the cached image")
        XCTAssertTrue(FilesIcons.icon(path) === AOMIconCache.file(path), "the Files page shares it")
        let thumbnail = NSImage(size: NSSize(width: 4, height: 4))
        AOMIconCache.setThumbnail(thumbnail, forKey: "k")
        XCTAssertTrue(AOMIconCache.thumbnail(forKey: "k") === thumbnail)
    }
}
