import AppKit
import XCTest
import AOMCore
@testable import AllOfMacOS

@MainActor
final class ContentWorkbenchTests: XCTestCase {
    func testNoHiddenMetadataOrSecondImageDecode() {
        for kind in ClipboardEntry.Kind.allCases {
            XCTAssertFalse(ClipboardReadingPlan.requestsSummary(kind: kind, concealed: true, detailsVisible: true))
            XCTAssertEqual(ClipboardReadingPlan.requestsSummary(kind: kind, concealed: false, detailsVisible: false),
                           kind == .text)
            XCTAssertEqual(ClipboardReadingPlan.requestsSummary(kind: kind, concealed: false, detailsVisible: true),
                           kind != .image)
        }
    }

    func testShortClipboardPreviewAvoidsSchedulingFullSummaryUntilDetailsOpen() {
        let short = ClipboardCardSnippet.immediateCount(String(repeating: "é", count: 256))
        XCTAssertEqual(short, 256)
        XCTAssertNil(ClipboardCardSnippet.immediateCount(String(repeating: "é", count: 257)))
        XCTAssertFalse(ClipboardReadingPlan.requestsSummary(kind: .text, concealed: false, detailsVisible: false,
                                                             immediateCount: short))
        XCTAssertTrue(ClipboardReadingPlan.requestsSummary(kind: .text, concealed: false, detailsVisible: true,
                                                            immediateCount: short))
        XCTAssertFalse(ClipboardReadingPlan.requestsSummary(kind: .text, concealed: true, detailsVisible: true,
                                                             immediateCount: short))
        XCTAssertTrue(ClipboardReadingPlan.requestsSummary(kind: .text, concealed: false, detailsVisible: false))
    }

    func testRecentSelectionNeverChangesSourceByPathAlone() {
        let url = URL(fileURLWithPath: "/fixture/Downloads/Capture.png")
        let downloads = FilesRecentScope.downloads, screenshots = FilesRecentScope.screenshots
        XCTAssertEqual(downloads.reconcile(.download(url), visible: [url]), .download(url))
        XCTAssertNil(downloads.reconcile(.screenshot(url), visible: [url]))
        XCTAssertNil(screenshots.reconcile(.download(url), visible: [url]))
        XCTAssertNil(screenshots.reconcile(.screenshot(url), visible: []))
        XCTAssertEqual(screenshots.reconcile(.favorite("/fixture"), visible: []), .favorite("/fixture"))
    }

    func testVerticalMovementFollowsPartlyFilledRowsAtEachDayBoundary() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        calendar.firstWeekday = 2
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 12)))
        let dates = try [0, 0, 0, 0, 0, 1, 1, 2, 2, 2, 2, 8].map { days in
            try XCTUnwrap(calendar.date(byAdding: .day, value: -days, to: now))
        }
        let timeline = CaptureLibraryTimeline(dates, date: \.self, now: now, calendar: calendar)
        XCTAssertEqual(timeline.groups.map(\.period), [.today, .yesterday, .recent, .older])
        XCTAssertEqual(timeline.groups.map(\.range), [0..<5, 5..<7, 7..<11, 11..<12])
        XCTAssertEqual(timeline.verticalTarget(from: 2, columns: 3, down: true), 4)
        XCTAssertEqual(timeline.verticalTarget(from: 4, columns: 3, down: true), 6)
        XCTAssertEqual(timeline.verticalTarget(from: 5, columns: 3, down: false), 3)
        XCTAssertEqual(timeline.verticalTarget(from: 6, columns: 3, down: true), 8)
        XCTAssertEqual(timeline.verticalTarget(from: 11, columns: 3, down: false), 10)
        XCTAssertEqual(timeline.verticalTarget(from: 11, columns: 3, down: true), 11)
        for index in dates.indices {
            XCTAssertEqual(timeline.verticalTarget(from: index, columns: 1, down: false), max(index - 1, 0))
            XCTAssertEqual(timeline.verticalTarget(from: index, columns: 1, down: true), min(index + 1, dates.count - 1))
        }
    }

    func testTimelineRefreshesAtLocalMidnightAndReadingKeyRejectsEditedOrReplacedCapture() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 9 * 3600))
        let night = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 23, minute: 59)))
        let context = try XCTUnwrap(CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let image = try XCTUnwrap(context.makeImage())
        let entry = CaptureHistoryEntry(id: UUID(), image: image, kind: .area, capturedAt: night,
                                        windowTitle: nil, fileURL: nil)
        let replacement = CaptureHistoryEntry(id: entry.id, image: image, kind: .area, capturedAt: night,
                                              windowTitle: nil, fileURL: nil)
        let search = CaptureGallerySearch()
        let later = night.addingTimeInterval(120)
        XCTAssertEqual(search.library(in: [entry], query: "", scope: .all, now: night, calendar: calendar)
            .timeline.groups.first?.period, .today)
        XCTAssertEqual(search.library(in: [entry], query: "", scope: .all, now: later, calendar: calendar)
            .timeline.groups.first?.period, .yesterday)
        XCTAssertTrue(search.library(in: [entry], query: "", scope: .recordings, now: later, calendar: calendar)
            .timeline.groups.isEmpty)
        XCTAssertEqual(search.scans, 1)
        let key = CaptureReadingKey(entry)
        XCTAssertNotEqual(key, CaptureReadingKey(replacement))
        entry.replaceImage(image, scale: 1)
        XCTAssertNotEqual(key, CaptureReadingKey(entry))
    }

    func testRulePreviewSummarizesNonRunnableReasonsAndReportsHiddenPicks() {
        let states: [FolderRulePreviewItem.State] = [.willRun, .needsReview("PDF"), .cloudOnly(.skip), .handled,
                                                    .waiting, .earlierRule("Earlier"), .noMatch, .willRun, .willRun]
        let items = states.enumerated().map { index, state in
            FolderRulePreviewItem(id: "\(index)", info: FolderRuleFileInfo(url: URL(fileURLWithPath: "/fixture/\(index).pdf")),
                                  state: state, steps: [], conditionResults: [])
        }
        let preview = FolderRulePreview(ruleID: UUID(), folderState: .ok(items: items.count), items: items,
                                        inProgress: 0, scanned: items.count)
        let tally = FolderPreviewTally(preview)
        XCTAssertEqual(tally.ready, 3)
        XCTAssertTrue(tally.summary.contains("1 for review"))
        XCTAssertTrue(tally.summary.contains("1 cloud-only"))
        let first = Array(items[FolderRulesPreviewPage.range(page: 0, count: items.count)])
        XCTAssertEqual(FolderRulesPreviewPage.offPageCount(["0", "7", "8"], visible: first), 1)
        XCTAssertEqual(FolderRulesPreviewPage.offPageCount(["0", "7"], visible: first), 0)
        XCTAssertEqual(FolderRulesPreviewPage.offPageCount(["8"], visible: []), 1)
    }
}
