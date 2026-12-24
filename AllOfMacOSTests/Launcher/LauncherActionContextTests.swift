import AOMCore
import SwiftUI
import XCTest
@testable import AllOfMacOS

@MainActor
final class LauncherActionContextTests: XCTestCase {
    private typealias Palette = QuickCommandPalette
    private typealias Plan = LauncherActionPanel
    private typealias Action = Palette.PaletteAction
    private typealias Choice = Palette.QuickChoice
    private typealias Key = PaletteResultsCache.Key

    private let source = Key(query: "report", refresh: 4, generation: 7, scope: .files)

    private func item(_ secondary: [Action], id: String = "files.latestDownload",
                      title: String = "Latest Download", disabled: Bool = false) -> Palette.PaletteItem {
        Palette.PaletteItem(id: id, title: title, subtitle: "Report.pages", icon: "doc", section: .recentFiles,
                            primary: Action(title: "Open") { XCTFail("Do not execute the row") },
                            secondaries: secondary, isDimmed: disabled)
    }

    func testSecondaryIsOptInAndNeverPromotesADifferentKeyOrDestructiveAction() {
        let reveal = Action(title: "Show in Finder", quickRole: .reveal) { XCTFail("Presentation only") }
        let unmarked = Action(title: "Show in Finder") { XCTFail("Not an eligible implementation") }
        let danger = Action(title: "Quit", isDestructive: true, quickRole: .reveal) { XCTFail("Forbidden") }
        let edit = Action(title: "Edit", inlineEditor: .alias, quickRole: .copy) { XCTFail("Forbidden") }
        XCTAssertEqual(Choice(item([reveal]), source: source)?.role, .reveal)
        XCTAssertNil(Choice(item([unmarked, reveal]), source: source))
        XCTAssertNil(Choice(item([danger]), source: source))
        XCTAssertNil(Choice(item([edit]), source: source))
        XCTAssertNil(Choice(item([reveal], disabled: true), source: source))
        XCTAssertNil(Choice(item([reveal]), source: nil))
        XCTAssertNil(Choice(item([reveal]), source: Key(query: "report", refresh: 4, generation: 7, route: .confirm)))
    }

    func testQuickButtonValidatesCurrentResultAndFetchesOnlyTheLiveCallback() throws {
        let old = Action(title: "Show in Finder", quickRole: .reveal) { XCTFail("Stale callback") }
        var invoked = 0
        let current = Action(title: "Show in Finder", quickRole: .reveal) { invoked += 1 }
        let choice = try XCTUnwrap(Choice(item([old]), source: source))
        for key in [
            Key(query: "reports", refresh: 4, generation: 7, scope: .files),
            Key(query: "report", refresh: 5, generation: 7, scope: .files),
            Key(query: "report", refresh: 4, generation: 8, scope: .files),
            Key(query: "report", refresh: 4, generation: 7, scope: .all)
        ] {
            XCTAssertNil(choice.resolve(item([current]), source: key))
        }
        XCTAssertNil(choice.resolve(item([current], id: "files.other"), source: source))
        XCTAssertNil(choice.resolve(item([current], title: "Different"), source: source))
        XCTAssertNil(choice.resolve(item([current], disabled: true), source: source))
        XCTAssertNil(choice.resolve(item([]), source: source))
        XCTAssertNil(choice.resolve(item([Action(title: old.title, quickRole: .copy) {}]), source: source))
        XCTAssertEqual(invoked, 0)
        let live = try XCTUnwrap(choice.resolve(item([current]), source: source))
        live.run()
        XCTAssertEqual(invoked, 1)
    }

    func testNewDownloadWithSameDisplayNameCannotInheritPanelOrQuickChoice() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let firstURL = folder.appendingPathComponent("Report.pages")
        let secondURL = folder.appendingPathComponent("other/Report.pages")
        try FileManager.default.createDirectory(at: secondURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        for url in [firstURL, secondURL] { try Data([1]).write(to: url) }
        let firstTicket = await PaletteLatestFile.capture(firstURL)
        let nextTicket = await PaletteLatestFile.capture(secondURL)
        let first = try XCTUnwrap(firstTicket)
        let next = try XCTUnwrap(nextTicket)
        let reveal = Action(title: "Show in Finder", quickRole: .reveal) { XCTFail("Not an activation test") }
        var old = item([reveal])
        old.sourceIntent = .latest(first)
        let target = Palette.ActionTarget(item: old, actions: old.actions)
        let choice = try XCTUnwrap(Choice(old, source: source))
        XCTAssertEqual(choice.subject, "Report.pages")
        XCTAssertTrue(target.matches(old, actions: old.actions))
        var replacement = old
        replacement.sourceIntent = .latest(next)
        XCTAssertFalse(target.matches(replacement, actions: replacement.actions))
        XCTAssertNil(choice.resolve(replacement, source: source))

        let service = PaletteRecentFiles()
        let oldFile = PaletteFile(url: firstURL, name: "Report.pages", date: .distantPast, latest: first)
        let newFile = PaletteFile(url: secondURL, name: "Report.pages", date: .distantPast, latest: next)
        service.showSamples([], download: oldFile, screenshot: nil)
        // The launcher tears down its view and stops Spotlight before dispatch.
        service.stop()
        XCTAssertTrue(service.contains(first))
        service.showSamples([], download: newFile, screenshot: nil)
        XCTAssertFalse(service.contains(first))
        XCTAssertTrue(service.contains(next))
        service.showSamples([], download: nil, screenshot: nil)
        XCTAssertFalse(service.contains(next))
    }

    func testIdenticallyLabeledClipCannotInheritCopyWhenPasteOnceChanges() throws {
        var clip = ClipboardEntry(title: "Sample", items: [])
        let intent = ClipboardLibraryIntent(clip)
        var old = item([Action(title: "Copy", quickRole: .copy) { XCTFail("Stale copy") }], id: "clip", title: clip.title)
        old.sourceIntent = .clipboard(intent)
        let target = Palette.ActionTarget(item: old, actions: old.actions)
        let choice = try XCTUnwrap(Choice(old, source: source))
        XCTAssertNotNil(intent.resolve(clip))
        clip.burnAfterPaste = true
        var changed = old
        changed.sourceIntent = .clipboard(ClipboardLibraryIntent(clip))
        XCTAssertNil(intent.resolve(clip))
        XCTAssertFalse(target.matches(changed, actions: changed.actions))
        XCTAssertNil(choice.resolve(changed, source: source))
    }

    func testClipSendRouteContainsOnlyAnIDAndResolvesAtDispatch() throws {
        let now = Date(timeIntervalSinceReferenceDate: 1_000)
        let expiry = now.addingTimeInterval(1)
        var clip = ClipboardEntry(title: "Example", text: "Sample text", items: [])
        clip.expiresAt = expiry
        var row = item([], id: "clipboard.fixture", title: clip.title)
        row.sourceIntent = .clipboard(ClipboardLibraryIntent(clip), shareable: true)
        let ticket = try XCTUnwrap(LauncherClipboardSend(row))
        XCTAssertTrue(row.canSend)
        XCTAssertNil(row.sendText)
        XCTAssertEqual(ticket.route.text, "")
        XCTAssertNotEqual(ticket.route.title, clip.title)
        XCTAssertEqual(ticket.route.clipboardEntry, clip.id)
        let open = try XCTUnwrap(ticket.resolve(clip, now: now, concealed: { _ in false }))
        XCTAssertEqual(open.text, clip.text)
        XCTAssertEqual(open.clipboardEntry, clip.id)
        // A click before expiry followed by a dismissal ending at expiry.
        XCTAssertNil(ticket.resolve(clip, now: expiry, concealed: { _ in false }))
        XCTAssertNil(ticket.resolve(clip, now: now, concealed: { _ in true }))
        XCTAssertNil(ticket.resolve(nil, now: now, concealed: { _ in false }))
        var changed = clip
        changed.burnAfterPaste = true
        XCTAssertNil(ticket.resolve(changed, now: now, concealed: { _ in false }))
        changed = clip
        changed.expiresAt = nil
        XCTAssertNil(ticket.resolve(changed, now: now, concealed: { _ in false }))
        changed = clip
        changed.contentRevision = UUID()
        XCTAssertNil(ticket.resolve(changed, now: now, concealed: { _ in false }))
    }

    func testStackTransferKeepsPrivacyAndCannotRequeueItself() throws {
        let clip = ClipboardEntry(title: "Example", text: "Sample text", items: [])
        var row = item([], id: "stack.fixture", title: clip.title)
        row.sourceIntent = .clipboard(ClipboardLibraryIntent(clip), shareable: false)
        XCTAssertFalse(row.canSend)
        XCTAssertNil(LauncherClipboardSend(row))
        row.sourceIntent = .clipboard(ClipboardLibraryIntent(clip), shareable: true)
        let ticket = try XCTUnwrap(LauncherClipboardSend(row))
        XCTAssertEqual(ticket.route.clipboardEntry, clip.id)
        let current = try XCTUnwrap(ticket.resolve(clip, concealed: { _ in false }))
        XCTAssertNil(current.clipboardEntry)
        XCTAssertNil(ticket.resolve(clip, concealed: { _ in true }))
    }

    func testDelayedCaptureCopyRechecksIdentityWhereverItStands() throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let image = try XCTUnwrap(context.makeImage())
        func sample(_ id: UUID = UUID()) -> CaptureHistoryEntry {
            CaptureHistoryEntry(id: id, image: image, kind: .area, capturedAt: Date(), windowTitle: nil, fileURL: nil)
        }
        let capture = sample()
        let key = CaptureReadingKey(capture)
        XCTAssertTrue(Palette.currentCapture(key, in: [capture]) === capture)
        XCTAssertNil(Palette.currentCapture(key, in: []))
        XCTAssertNil(Palette.currentCapture(key, in: [sample(capture.id)]))
        // 9.3.1: the Captures scope lists thirty, so one further down is found too.
        XCTAssertTrue(Palette.currentCapture(key, in: (0..<29).map { _ in sample() } + [capture]) === capture)
    }

    func testLatestFileRejectsSamePathReplacementAndDisappearanceAfterDismissal() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let path = folder.appendingPathComponent("capture.png")
        try Data([1]).write(to: path)
        let captured = await PaletteLatestFile.capture(path)
        let ticket = try XCTUnwrap(captured)
        let initial = await ticket.check()
        XCTAssertEqual(initial, .same)
        XCTAssertTrue(initial.allows(revealing: false))
        // Keep the original allocated; replace with the same bytes and name.
        try FileManager.default.moveItem(at: path, to: folder.appendingPathComponent("other.png"))
        try Data([1]).write(to: path)
        let replacement = await ticket.check()
        XCTAssertEqual(replacement, .changed)
        XCTAssertFalse(replacement.allows(revealing: false))
        XCTAssertFalse(replacement.allows(revealing: true))
        try FileManager.default.removeItem(at: path)
        let missing = await ticket.check()
        let absent = await PaletteLatestFile.capture(path)
        XCTAssertEqual(missing, .missing)
        XCTAssertFalse(missing.allows(revealing: false))
        XCTAssertNil(absent)
        try FileManager.default.createSymbolicLink(at: path, withDestinationURL: folder.appendingPathComponent("other.png"))
        let redirected = await ticket.check()
        XCTAssertEqual(redirected, .changed)
        XCTAssertFalse(redirected.allows(revealing: true))
    }

    func testUnverifiedLatestItemOffersFinderReviewButNeverAnAutomaticOpen() async throws {
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let link = folder.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: folder.appendingPathComponent("missing"))
        let captured = await PaletteLatestFile.capture(link)
        let file = try XCTUnwrap(captured)
        let verdict = await file.check()
        XCTAssertTrue(file.needsReview)
        XCTAssertEqual(verdict, .reviewOnly)
        XCTAssertFalse(verdict.allows(revealing: false))
        XCTAssertTrue(verdict.allows(revealing: true))
    }

    private func makeFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        return url
    }

    func testActionHeaderKeepsAVisibleTargetEvenWhenTheActionsReplaceTheList() {
        for width: CGFloat in [360, 420, 599] {
            let editor = Plan.fieldWidth(in: width)
            XCTAssertGreaterThanOrEqual(editor, 192)
            XCTAssertGreaterThanOrEqual(width - editor, 150)
        }
        for width: CGFloat in [600, 640, 760, 920] {
            XCTAssertEqual(Plan.fieldWidth(in: width), Palette.Inspector.actions.width(in: width))
        }
    }

    func testOneActionListingSuppliesTheHeaderRowsAndReturnWithoutReindexing() {
        let actions = [Action(title: "Open") {}, Action(title: "Show in Finder") {}, Action(title: "Copy Path") {}]
        let listing = Plan.Listing(actions, query: "copy")
        XCTAssertEqual(listing.rows.map(\.index), [2])
        XCTAssertFalse(listing.contains(0))
        XCTAssertTrue(listing.contains(2))
        XCTAssertEqual(listing.actions[2].title, "Copy Path")
        XCTAssertTrue(Plan.Listing(actions, query: "missing").rows.isEmpty)
    }

    func testEscapeUnwindsOneEditorFilterOrPanelAndLeavesCompositionAlone() {
        for editor: Plan.Editor? in [.alias, .hotkey, nil] {
            XCTAssertNil(Plan.escape(editor: editor, query: "필터", composing: true))
        }
        XCTAssertEqual(Plan.escape(editor: .alias, query: "set", composing: false), .finishEditor)
        XCTAssertEqual(Plan.escape(editor: .hotkey, query: "", composing: false), .finishEditor)
        XCTAssertEqual(Plan.escape(editor: nil, query: "set", composing: false), .clearFilter)
        XCTAssertEqual(Plan.escape(editor: nil, query: "", composing: false), .returnToResults)
    }
}
