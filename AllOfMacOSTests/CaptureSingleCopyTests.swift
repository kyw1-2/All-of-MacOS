import AppKit
import XCTest
@testable import AllOfMacOS

/// Every clipboard dependency is a fake. The encoder yields the main actor
/// then runs the simulated intervening action before handing back its item.
@MainActor
final class CaptureSingleCopyTests: XCTestCase {
    private func sample(id: UUID = UUID()) throws -> CaptureHistoryEntry {
        let context = try XCTUnwrap(CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        return CaptureHistoryEntry(id: id, image: try XCTUnwrap(context.makeImage()), kind: .area,
                                   capturedAt: Date(), windowTitle: nil, fileURL: nil)
    }

    @MainActor
    private final class Board {
        var generation = 19
        var writes: [NSPasteboardItem] = []
        var encodes = 0
        let item = NSPasteboardItem()

        func copy(_ entry: CaptureHistoryEntry, includeVerifiedFile: Bool = false, beforeTask: () -> Void = {},
                  duringEncode: @escaping @MainActor () throws -> Void = {},
                  isCurrent: @escaping @MainActor () -> Bool = { true }) async -> String? {
            let board = CapturePreviewActions.ImageClipboard(
                changeCount: { self.generation },
                prepare: { _ in
                    self.encodes += 1
                    await Task.yield()
                    try duringEncode()
                    return self.item
                },
                replace: {
                    self.writes.append($0)
                    self.generation += 1
                }
            )
            return await withCheckedContinuation { continuation in
                CapturePreviewActions.copyReporting(entry, clipboard: board, includeVerifiedFile: includeVerifiedFile,
                                                    isCurrent: isCurrent) {
                    continuation.resume(returning: $0)
                }
                beforeTask()
            }
        }
    }

    func testNewerClipboardWinsBeforeFirstTaskTurnAndWhileEncoding() async throws {
        let entry = try sample()
        for late in [false, true] {
            let board = Board()
            let error = await board.copy(entry, beforeTask: {
                if !late { board.generation += 1 }
            }, duringEncode: {
                if late { board.generation += 1 }
            })
            XCTAssertNotNil(error)
            XCTAssertTrue(board.writes.isEmpty)
            XCTAssertEqual(board.generation, 20)
        }
    }

    func testLateEditAndNewFileAssociationDoNotClearClipboard() async throws {
        for edit in [true, false] {
            let entry = try sample()
            let board = Board()
            let error = await board.copy(entry, duringEncode: {
                if edit { entry.replaceImage(entry.image, scale: 1) }
                else { entry.fileURL = URL(fileURLWithPath: "/fixture/other.png") }
            })
            XCTAssertNotNil(error)
            XCTAssertTrue(board.writes.isEmpty)
            XCTAssertEqual(board.generation, 19)
        }
    }

    func testLosingSelectionOrReplacingRowWithSameIDPreventsCommit() async throws {
        let entry = try sample()
        let replacement = try sample(id: entry.id)
        let changes: [[CaptureHistoryEntry]] = [[], [replacement]]
        for newSelection in changes {
            var chosen = [entry]
            let owner = try XCTUnwrap(CaptureSelectionSnapshot(chosen))
            let board = Board()
            let error = await board.copy(entry, duringEncode: { chosen = newSelection },
                                         isCurrent: { owner.matches(chosen) })
            XCTAssertNotNil(error)
            XCTAssertTrue(board.writes.isEmpty)
            XCTAssertEqual(board.generation, 19)
        }
    }

    func testUnchangedRequestReplacesExactlyOnceUsingThePreparedItemEvenForASavedImage() async throws {
        let entry = try sample()
        entry.fileURL = URL(fileURLWithPath: "/fixture/image.png")
        let board = Board()
        let error = await board.copy(entry)
        XCTAssertNil(error)
        XCTAssertEqual(board.encodes, 1)
        XCTAssertEqual(board.writes.count, 1)
        XCTAssertTrue(board.writes.first === board.item)
        XCTAssertEqual(board.generation, 20)
    }

    func testWorkspaceIncludesTheURLOnlyWhileItIsTheSavedFile() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("Shot.png")
        try Data([1]).write(to: file)
        let entry = try sample()
        entry.fileURL = file
        let before = Board()
        let error = await before.copy(entry, includeVerifiedFile: true)
        XCTAssertNil(error)
        XCTAssertEqual(before.writes.first?.string(forType: .fileURL), file.absoluteString)
        let after = Board()
        let changed = await after.copy(entry, includeVerifiedFile: true, duringEncode: {
            try FileManager.default.moveItem(at: file, to: file.appendingPathExtension("old"))
            try Data([2]).write(to: file)
        })
        XCTAssertNil(changed)
        XCTAssertEqual(after.writes.count, 1)
        XCTAssertNil(after.writes.first?.string(forType: .fileURL))
    }

    func testFailedEncodeLeavesClipboardAlone() async throws {
        let board = Board()
        let error = await board.copy(try sample(), duringEncode: { throw CaptureError.encodeFailed })
        XCTAssertNotNil(error)
        XCTAssertTrue(board.writes.isEmpty)
        XCTAssertEqual(board.generation, 19)
    }
}
