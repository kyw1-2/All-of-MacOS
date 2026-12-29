import AOMCore
import AppKit
import XCTest
@testable import AllOfMacOS

/// 9.4 (U17): what a capture and a clip can become where they are.
@MainActor
final class AOM94CaptureFinishTests: XCTestCase {
    func testReturnIsTheOneTheSettingsName() {
        XCTAssertEqual(CaptureFinish.usual(.copyToClipboard), .copy)
        XCTAssertEqual(CaptureFinish.usual(.saveToDisk), .save)
        XCTAssertEqual(CaptureFinish.usual(.openAnnotate), .annotate)
        XCTAssertNil(CaptureFinish.usual(.showOverlay), "none of the four: the bar says what Return does")
        XCTAssertNil(CaptureFinish.usual(.doNothing))
        XCTAssertTrue(AfterCaptureAction.allCases.allSatisfy { CaptureFinish.words($0).hasPrefix("↩ ") })
        XCTAssertEqual(CaptureFinish.allCases.map(\.key), ["c", "s", "e", "p"], "the keys of a list of captures")
        XCTAssertNil(CaptureFinish.forKey("r"))
    }

    func testMarksHaveKeysOfTheirOwn() {
        XCTAssertEqual(["1", "2", "3"].map(CaptureMark.Kind.forKey), [.arrow, .box, .cover])
        XCTAssertNil(CaptureMark.Kind.forKey("a"))
        XCTAssertNil(CaptureMark.Kind.forKey("4"))
        XCTAssertFalse(CaptureMark(kind: .box, start: .zero, end: CGPoint(x: 2, y: 40)).isDrawn, "a click that slipped")
        XCTAssertTrue(CaptureMark(kind: .arrow, start: .zero, end: CGPoint(x: 0, y: 40)).isDrawn)
    }

    func testAMarkIsWhereItWasDrawn() {
        let area = CGRect(x: -500, y: 200, width: 300, height: 100)
        let arrow = CaptureMark(kind: .arrow, start: CGPoint(x: -400, y: 280), end: CGPoint(x: -450, y: 220)).object(on: area)
        XCTAssertEqual(arrow.points, [CGPoint(x: 100, y: 80), CGPoint(x: 50, y: 20)], "from where it began")
        XCTAssertEqual(CaptureMark(kind: .box, start: CGPoint(x: -400, y: 280), end: CGPoint(x: -450, y: 220)).object(on: area).rect,
                       CGRect(x: 50, y: 20, width: 50, height: 60))
    }

    func testACoverLeavesNothingOfWhatIsUnderIt() async throws {
        let capture = CaptureResult(image: try white(200, 100), globalRect: CGRect(x: 1000, y: 0, width: 100, height: 50), scale: 2, kind: .area)
        let mark = CaptureMark(kind: .cover, start: CGPoint(x: 1010, y: 10), end: CGPoint(x: 1040, y: 30))
        let drawn = await CaptureMark.drawn([mark], on: capture)
        let marked = try XCTUnwrap(drawn)
        XCTAssertEqual([marked.image.width, marked.image.height], [200, 100])
        let picture = NSBitmapImageRep(cgImage: marked.image)
        XCTAssertLessThan(try XCTUnwrap(picture.colorAt(x: 50, y: 40)).brightnessComponent, 0.1)
        XCTAssertGreaterThan(try XCTUnwrap(picture.colorAt(x: 150, y: 80)).brightnessComponent, 0.9)
    }

    func testTheCaptureMenuHasARowThenWhatOpensIt() {
        let verbs: [AOMVerb] = [.copy, .annotate, .save, .saveAs, .pinToScreen, .share, .quickLook, .showInFinder, .keep, .extractText, .copyTable, .runScript, .removeFromHistory]
        let menu = verbs.map { AOMBarAction($0) {} }.asCaptureMenu
        XCTAssertEqual(menu.filter(\.inRow).compactMap(\.verb), [.copy, .annotate, .save, .pinToScreen, .share])
        XCTAssertEqual(menu.filter { !$0.inRow }.compactMap(\.verb),
                       [.saveAs, .quickLook, .showInFinder, .extractText, .copyTable, .runScript, .keep, .removeFromHistory])
        XCTAssertEqual(menu.count, verbs.count, "nothing is lost")
        let shown = AOMActionBarModel.menu("", menu)
        XCTAssertEqual(shown.items.first?.submenu?.presentationStyle, .palette)
        XCTAssertEqual(shown.items.first?.submenu?.items.map(\.title), ["Copy", "Annotate", "Save", "Pin to Screen", "Share…"])
        XCTAssertFalse(shown.items.contains { $0.title == "Copy" })
    }

    func testPasteMenuChecksTheJoinedSelection() throws {
        let links = ["https://a.example.org", "https://b.example.org"]
        XCTAssertTrue(ClipboardConvertMenu.fitting(links, own: []).contains(.builtIn(.markdownLink)))
        let entries = links.map { ClipboardEntry(title: $0, text: $0, items: []) }
        let payload = try ClipboardWritePayload.make(entries, recipe: .builtIn(.markdownLink), separator: "\n")
        let expected = "[a.example.org](https://a.example.org)\n[b.example.org](https://b.example.org)"
        XCTAssertEqual(payload.first?[NSPasteboard.PasteboardType.string.rawValue], Data(expected.utf8))
        XCTAssertTrue(ClipboardConvertMenu.fitting(["b", "a"], own: []).contains(.builtIn(.sortedLines)))
        XCTAssertFalse(ClipboardConvertMenu.fitting(["a", "b"], own: []).contains(.builtIn(.sortedLines)))
    }

    func testSeparateTableClipsKeepBothTablesInOrder() throws {
        let tables = ["A|B\n---|---\n1|2", "이름|값\n---|---\n라면|3"]
        let entries = tables.map { ClipboardEntry(title: "table", text: $0, items: []) }
        let payload = try ClipboardWritePayload.make(entries, recipe: .builtIn(.spreadsheetCells), separator: "\n")
        XCTAssertEqual(payload.first?[NSPasteboard.PasteboardType.string.rawValue], Data("A\tB\n1\t2\n이름\t값\n라면\t3".utf8))
        XCTAssertFalse(ClipboardConvertMenu.fitting(tables + ["not a table"], own: []).contains(.builtIn(.spreadsheetCells)))
    }

    func testJSONClipsUseTheSameSelectionForPreviewAndPaste() throws {
        let texts = ["[1]", "[2]"]
        let selection = try ClipboardWritePayload.Selection(texts, separator: "\n")
        XCTAssertEqual(try selection.applying(.builtIn(.prettyJSON)), try texts.map {
            try ClipboardRecipeEngine.apply(.prettyJSON, to: $0)
        }.joined(separator: "\n"))
        let large = String(repeating: "x", count: ClipboardRecipeEngine.maxInputBytes / 2)
        XCTAssertThrowsError(try ClipboardWritePayload.Selection([large, large], separator: "\n"))
    }

    func testOnlyRecipesThatChangeTheClipAreOffered() {
        func titles(_ texts: String...) -> [String] { ClipboardConvertMenu.fitting(texts, own: []).map(\.title) }
        XCTAssertEqual(titles("hello"), [])
        XCTAssertEqual(titles(#"{"b":1,"a":2}"#), ["Formatted JSON"])
        XCTAssertEqual(titles("https://example.com/a?utm_source=x"), ["Link Without Tracking", "Markdown Link"])
        XCTAssertEqual(titles("b\na"), ["Sorted Lines Without Duplicates"])
        XCTAssertEqual(titles("https://example.com/a?utm_source=x", "hello"), ["Link Without Tracking", "Sorted Lines Without Duplicates"])
        XCTAssertEqual(titles("hello", "https://example.com/a?utm_source=x"), ["Link Without Tracking"])
        XCTAssertEqual(titles(), [])
    }

    func testScriptsThatWereAllowedAndTakeAWord() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("scripts-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = "AOM94Scripts.\(UUID().uuidString)", defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { try? FileManager.default.removeItem(at: folder); defaults.removePersistentDomain(forName: name) }
        func script(_ title: String, _ more: String = "") throws -> URL {
            let url = folder.appendingPathComponent(title + ".sh")
            try "#!/bin/sh\n# @aom.title \(title)\n\(more)\necho \"$1\"\n".write(to: url, atomically: true, encoding: .utf8)
            return url
        }
        let word = "# @aom.argument1 { \"type\": \"text\", \"placeholder\": \"File\" }"
        let upload = try script("Upload", word)
        _ = try script("Plain")
        _ = try script("Secret", "# @aom.argument1 { \"type\": \"password\", \"placeholder\": \"Key\" }")
        XCTAssertEqual(CaptureScripts.offered(in: folder, defaults: defaults), [], "none was allowed yet")
        for script in PaletteScripts.scan(folder) { PaletteScripts.trust(script, defaults: defaults) }
        XCTAssertEqual(CaptureScripts.offered(in: folder, defaults: defaults).map(\.title), ["Upload"])
        try "#!/bin/sh\n# @aom.title Upload\n\(word)\nrm \"$1\"\n".write(to: upload, atomically: true, encoding: .utf8)
        XCTAssertEqual(CaptureScripts.offered(in: folder, defaults: defaults), [], "it is another one now")
    }

    private func white(_ width: Int, _ height: Int) throws -> CGImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue))
        context.setFillColor(.white)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return try XCTUnwrap(context.makeImage())
    }
}

/// 9.4 (U17): a clip that goes by itself says when, and leaves the clipboard too.
@MainActor
final class AOM94ClipTimeLeftTests: XCTestCase {
    private var folder: URL!
    private var time = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUp() {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("clips-\(UUID().uuidString)")
    }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func store() async -> (ClipboardStore, NSPasteboard) {
        let board = NSPasteboard(name: .init("AOM94.\(UUID().uuidString)"))
        let store = ClipboardStore(directory: folder, pasteboard: board, now: { [unowned self] in time })
        await store.ready()
        return (store, board)
    }

    private func copy(_ text: String, into store: ClipboardStore, _ board: NSPasteboard) async throws -> ClipboardEntry {
        board.clearContents()
        board.setString(text, forType: .string)
        store.poll(sourceName: "Test", sourceBundleID: "test")
        await store.flush()
        return try XCTUnwrap(store.entries.first)
    }

    func testAnExpiredClipLeavesTheClipboardToo() async throws {
        let (store, board) = await store()
        let entry = try await copy("only for an hour", into: store, board)
        store.setLifetime(.hour, entryIDs: [entry.id])
        let set = try XCTUnwrap(store.entries.first)
        XCTAssertEqual(ClipboardCardView.lifetimeSuffix(set, now: time.addingTimeInterval(56 * 60)), " · 4 min left")
        time += 3_700
        store.poll()
        XCTAssertTrue(store.entries.isEmpty)
        XCTAssertNil(board.string(forType: .string))
    }

    func testANewerCopyStays() async throws {
        let (store, board) = await store()
        let entry = try await copy("only for an hour", into: store, board)
        store.setLifetime(.hour, entryIDs: [entry.id])
        _ = try await copy("something else", into: store, board)
        time += 3_700
        store.poll()
        XCTAssertEqual(store.entries.map(\.text), ["something else"])
        XCTAssertEqual(board.string(forType: .string), "something else")
    }

    /// 9.4.1: nothing goes by itself that nobody set a time for.
    func testACopyThatLooksLikeAKeyStays() async throws {
        let (store, board) = await store()
        // Made up here: the shape of a key, not one.
        let entry = try await copy("ghp_" + String(repeating: "aB3dE6", count: 6), into: store, board)
        XCTAssertEqual(ClipboardIntelligence.shared.itemClass(entry), .secret)
        XCTAssertEqual(ClipboardCardView.lifetimeSuffix(entry, now: time), "")
        time += 48 * 3_600
        store.poll()
        XCTAssertEqual(store.entries.map(\.id), [entry.id])
    }
}
