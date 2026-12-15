import AppKit
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// Measurement-only branch. Real ClipboardEntry URL decoder plus detached
/// writers; no pasteboard, file access, events, views, app icons or drag session.
@MainActor
final class ClipboardNativeDragBenchmarkTests: XCTestCase {
    private struct Output {
        let urls: [URL]
        let writers: [NSPasteboardItem]
        let passes: Int
    }

    @inline(never)
    private func prepare(_ entry: ClipboardEntry, old: Bool, writers: Bool) -> Output {
        var passes = 0
        func read(_ source: ClipboardEntry) -> [URL] {
            passes += 1
            return source.fileURLs
        }
        if old {
            // bb6bbb7c, only the drag event crossing the threshold (not the
            // extra reads in the view body, mouse-down, or earlier motion).
            guard !read(entry).isEmpty else { return Output(urls: [], writers: [], passes: passes) }
            let source = read(entry)
            let items: [NSPasteboardItem] = writers ? source.map { url in
                let writer = NSPasteboardItem()
                writer.setString(url.absoluteString, forType: .fileURL)
                writer.setString(entry.id.uuidString, forType: .init(PasteClipboardDrag.entryType))
                return writer
            } : []
            let urls = source.indices.map { idx in read(entry)[idx] }
            return Output(urls: urls, writers: items, passes: passes)
        }
        // Include the full snapshot construction even though the actual
        // threshold event reuses the snapshot from the view update.
        guard let files = ClipboardFileDrag(entry, resolve: read) else {
            return Output(urls: [], writers: [], passes: passes)
        }
        let items: [NSPasteboardItem] = writers ? files.urls.map { files.writer(for: $0) } : []
        return Output(urls: files.urls, writers: items, passes: passes)
    }

    private func measure(_ n: Int, mixed: Bool, writers: Bool) {
        let key = NSPasteboard.PasteboardType.fileURL.rawValue
        var expected: [String] = []
        let items: [[String: Data]] = (0..<n).map { index in
            if mixed {
                if index % 8 == 0 { return [:] }
                if index % 8 == 1 { return [key: Data([0xff])] }
                if index % 8 == 2 { return [key: Data("https://example.invalid".utf8)] }
            }
            let index = mixed ? index % 31 : index
            let path = "file:///fixture/A%20B-%ED%95%9C-\(index).txt"
            expected.append(path)
            return [key: Data(path.utf8)]
        }
        let entry = ClipboardEntry(title: "Fixture", kind: .file, items: items)
        var oldTimes: [UInt64] = []
        var newTimes: [UInt64] = []
        let oldPasses = expected.count + 2
        for pass in -1..<8 {
            for old in pass.isMultiple(of: 2) ? [true, false] : [false, true] {
                autoreleasepool {
                    let start = DispatchTime.now().uptimeNanoseconds
                    let output = prepare(entry, old: old, writers: writers)
                    let ns = DispatchTime.now().uptimeNanoseconds - start
                    XCTAssertEqual(output.urls.map(\.absoluteString), expected)
                    XCTAssertEqual(output.passes, old ? oldPasses : 1)
                    XCTAssertEqual(output.writers.count, writers ? expected.count : 0)
                    for (index, writer) in output.writers.enumerated() {
                        XCTAssertEqual(writer.string(forType: .fileURL), expected[index])
                        XCTAssertEqual(writer.string(forType: .init(PasteClipboardDrag.entryType)), entry.id.uuidString)
                    }
                    if pass >= 0 {
                        if old { oldTimes.append(ns) } else { newTimes.append(ns) }
                    }
                }
            }
        }
        print("DRAG_AB_NANO n=\(n) matched=\(expected.count) mixed=\(mixed) writers=\(writers) oldPasses=\(oldPasses) newPasses=1 old=\(oldTimes) snapshot=\(newTimes)")
    }

    func testNativeFilePreparation() {
        for writers in [false, true] {
            for n in [1, 10, 100, 500] { measure(n, mixed: false, writers: writers) }
            measure(200, mixed: true, writers: writers)
        }
    }
}
