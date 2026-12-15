import AppKit
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

@MainActor
final class WorkspaceRecentTargetTests: XCTestCase {
    private func image() throws -> CGImage {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 4, height: 2, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        return try XCTUnwrap(ctx.makeImage())
    }

    func testPrimaryVerbAndDisclosureAnnounceDifferentTargets() {
        let now = Date()
        let row = WorkspaceActivity(id: "sample", module: .automation, title: "Ran Open Notes", date: now,
                                    open: {}, dates: [now, now.addingTimeInterval(-1)], subject: "Open Notes")
        XCTAssertEqual(row.primaryLabel, "Open automation: Open Notes")
        XCTAssertEqual(row.disclosureLabel(expanded: false), "Show 2 run times for Open Notes")
        XCTAssertEqual(row.disclosureLabel(expanded: true), "Hide 2 run times for Open Notes")
        let clip = WorkspaceActivity(id: "clip", module: .clipboard, title: "Copied example", date: now,
                                    open: {}, openLabel: "Copy", subject: "example")
        XCTAssertEqual(clip.primaryLabel, "Copy: example")
    }

    func testCaptureTicketDoesNotRetainOrReaddressAnEditedOrRestoredCapture() throws {
        let id = UUID()
        let date = Date()
        let cgImage = try image()
        func fixture() -> CaptureHistoryEntry {
            CaptureHistoryEntry(id: id, image: cgImage, kind: .area, capturedAt: date,
                                windowTitle: "Preview", fileURL: nil)
        }
        weak var original: CaptureHistoryEntry?
        var summary = WorkspaceCaptureSummary()
        do {
            let entry = fixture()
            original = entry
            summary = WorkspaceCaptureSummary([entry])
            let shown = try XCTUnwrap(summary.head.first)
            XCTAssertTrue(shown.resolve(in: [entry], limit: 5) === entry)
            XCTAssertNil(shown.resolve(in: [entry], limit: 0))
            XCTAssertNil(shown.resolve(in: [], limit: 5))
            XCTAssertNil(shown.resolve(in: [fixture()], limit: 5))
            entry.replaceImage(cgImage, scale: 1)
            XCTAssertNil(shown.resolve(in: [entry], limit: 5))
            XCTAssertNotEqual(summary, WorkspaceCaptureSummary([entry]))
        }
        XCTAssertNil(original)
        XCTAssertEqual(summary.head.first?.displayName, "Preview")
    }

    func testRecentClipsKeepShortLabelsAndRejectExpiryAndRecopy() throws {
        let now = Date()
        var clip = ClipboardEntry(title: String(repeating: "메모 ", count: 26), createdAt: now, items: [])
        let shown = try XCTUnwrap(WorkspaceClipboardSummary([clip], now: now).head.first)
        XCTAssertEqual(shown.title, String(ClipboardSecretDisplay.title(clip).prefix(48)))
        XCTAssertLessThanOrEqual(shown.title.count, 48)
        XCTAssertNotNil(shown.candidate(in: [clip], limit: 1))
        clip.lastCopiedAt.addTimeInterval(5)
        XCTAssertNil(shown.candidate(in: [clip], limit: 1))
        clip.expiresAt = now.addingTimeInterval(-1)
        XCTAssertTrue(WorkspaceClipboardSummary([clip], now: now).head.isEmpty)
    }

    func testANewerCopyOrAnotherVisitSupersedesAPreparedCopy() async throws {
        let board = NSPasteboard(name: .init("WorkspaceCopy." + UUID().uuidString))
        defer { board.releaseGlobally() }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = ClipboardStore(directory: folder, pasteboard: board)
        await store.ready()
        let clip = try XCTUnwrap(store.createTextItem("Reviewed row"))
        let item = WorkspaceClipboardSummary.Item(clip)
        let gate = WorkspaceCopyGate()
        let page = AOMPageActivity(isActive: true)
        for leave in [false, true] {
            let isCurrent = try XCTUnwrap(gate.begin(on: page))
            let generation = board.changeCount
            var calls = 0
            do {
                _ = try await item.intent.write(to: store, playSound: false) {
                    calls += 1
                    if calls == 2 {
                        if leave {
                            page.setActive(false)
                            page.setActive(true)
                        } else {
                            _ = gate.begin(on: page)
                        }
                    }
                    return isCurrent() ? item.candidate(in: store.entries, limit: 5) : nil
                }
                XCTFail("A dismissed or superseded request changed the board")
            } catch is CancellationError { }
            XCTAssertEqual(calls, 2)
            XCTAssertEqual(board.changeCount, generation)
        }
        page.setActive(false)
        XCTAssertNil(gate.begin(on: page))
        await store.flush()
    }
}
