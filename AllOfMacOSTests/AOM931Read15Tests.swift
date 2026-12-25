import AppKit
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.3.1: what a full read of the clipboard's second half found (store,
/// library page, recipes, runbooks and Smart Rules).
@MainActor
final class AOM931Read15Tests: XCTestCase {
    private var folder: URL!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("AOM931Read15-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    private func names(in directory: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []).sorted()
    }

    // MARK: Saving

    func testASaveWaitsForAPicturesWordsButNotForever() {
        XCTAssertEqual(ClipboardStore.saveDelay(readsPictures: false, unsavedFor: 0), 0.8)
        XCTAssertEqual(ClipboardStore.saveDelay(readsPictures: true, unsavedFor: 0), 3)
        XCTAssertEqual(ClipboardStore.saveDelay(readsPictures: true, unsavedFor: 5), 1)
        XCTAssertEqual(ClipboardStore.saveDelay(readsPictures: false, unsavedFor: 60), 0)
        XCTAssertEqual((1...7).map { ClipboardStore.saveRetryDelay(failures: $0) }, [30, 60, 120, 240, 480, 600, 600])
        XCTAssertEqual(ClipboardStore.saveRetryDelay(failures: 10_000), 600)
    }

    func testAFailedSaveSaysSoUntilOneWorks() async throws {
        // A file where the folder should be: nothing can be written in it.
        let blocker = folder.appendingPathComponent("disk")
        try Data().write(to: blocker)
        let directory = blocker.appendingPathComponent("Clipboard", isDirectory: true)
        let store = ClipboardStore(directory: directory)
        await store.ready()
        let clip = try XCTUnwrap(store.createTextItem("kept in memory"))
        await store.flush()
        XCTAssertEqual(store.lastError, ClipboardStore.StoreError.storageUnavailable.localizedDescription)
        XCTAssertEqual(store.entries.map(\.id), [clip.id])

        try FileManager.default.removeItem(at: blocker)
        await store.flush()
        XCTAssertNil(store.lastError, "the message goes once it is saved")
        let again = ClipboardStore(directory: directory)
        await again.ready()
        XCTAssertEqual(again.entries.map(\.id), [clip.id])
    }

    func testQuittingRemovesTheFilesOfWhatWasDeleted() async throws {
        let store = ClipboardStore(directory: folder)
        await store.ready()
        let long = try XCTUnwrap(store.createTextItem(String(repeating: "secret plans ", count: 4_000)))
        await store.flush()
        let blobs = folder.appendingPathComponent("blobs", isDirectory: true)
        XCTAssertEqual(names(in: blobs).count, 1)
        store.delete(entryIDs: [long.id])
        await store.flush()
        XCTAssertEqual(names(in: blobs).count, 1, "Undo Delete can still bring it back")
        store.flushForQuit()
        XCTAssertEqual(names(in: blobs), [])
    }

    func testQuittingTakesAPasteOnceCopyOffTheClipboard() async throws {
        let pasteboard = NSPasteboard(name: .init("AOM931Read15.\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        let store = ClipboardStore(directory: folder, pasteboard: pasteboard)
        await store.ready()
        let clip = try XCTUnwrap(store.createTextItem("one time only"))
        store.setLifetime(.pasteOnce, entryIDs: [clip.id])
        try store.write(entryIDs: [clip.id], playSound: false)
        XCTAssertEqual(pasteboard.string(forType: .string), "one time only")
        store.flushForQuit()
        XCTAssertNil(pasteboard.string(forType: .string))
    }

    // MARK: Copies around a borrowed clipboard

    func testACopyMadeJustBeforeAHoldIsRecorded() async throws {
        let pasteboard = NSPasteboard(name: .init("AOM931Read15.\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        func put(_ text: String, isPrivate: Bool = false) {
            pasteboard.clearContents()
            pasteboard.setString(text, forType: .string)
            if isPrivate { pasteboard.setString("", forType: .init("org.nspasteboard.ConcealedType")) }
        }
        let store = ClipboardStore(directory: folder, pasteboard: pasteboard)
        await store.ready()
        store.start()
        defer { store.stop() }
        func borrowed(restoring text: String) async {
            let release = store.beginInternalSuppression()
            put("borrowed")
            put(text)
            release()
            await store.finishPendingCaptures()
        }
        put("from a menu")
        await borrowed(restoring: "from a menu")
        XCTAssertEqual(store.entries.map(\.text), ["from a menu"])
        await borrowed(restoring: "from a menu")
        XCTAssertEqual(store.entries.count, 1)
        put("a password", isPrivate: true)
        await borrowed(restoring: "a password")
        XCTAssertEqual(store.entries.map(\.text), ["from a menu"], "a private copy stays out, also without its mark")
    }

    // MARK: What a clip keeps

    func testAnExpiredClipBroughtBackStays() async throws {
        let clock = AOMLocked(Date(timeIntervalSince1970: 2_000_000_000))
        let store = ClipboardStore(directory: folder, now: { clock.value })
        await store.ready()
        let clip = try XCTUnwrap(store.createTextItem("for an hour"))
        store.setLifetime(.hour, entryIDs: [clip.id])
        clock.withValue { $0 += 3_601 }
        store.settings.maxEntries -= 1
        XCTAssertTrue(store.entries.isEmpty, "it has expired")
        XCTAssertEqual(store.undoDeletion(), [clip.id])
        XCTAssertNil(store.entries.first?.expiresAt)
        store.settings.maxEntries += 1
        XCTAssertEqual(store.entries.map(\.id), [clip.id], "the next trim leaves it")
    }

    func testTextAndItsFormattingStayWithinOneLimit() throws {
        let bold = NSAttributedString(string: "Hello", attributes: [.font: NSFont.boldSystemFont(ofSize: 14)])
        let rtf = try bold.data(from: NSRange(location: 0, length: bold.length),
                                documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
        let type = NSPasteboard.PasteboardType.rtf.rawValue
        XCTAssertEqual(ClipboardStore.textRepresentations("Hello", rtfData: rtf)[type], rtf)
        let huge = String(repeating: "a", count: ClipboardStore.maximumEntryBytes - 1)
        XCTAssertNil(ClipboardStore.textRepresentations(huge, rtfData: rtf)[type])
    }

    func testAClipWhoseFileIsGoneIsNotWrittenEmpty() {
        let name = String(repeating: "a1", count: 32)
        ClipboardBlobVault.shared.register(name: name, file: folder.appendingPathComponent(name), encrypted: false)
        let type = NSPasteboard.PasteboardType.png.rawValue
        let lost = ClipboardEntry(title: "Image", kind: .image, items: [[type: ClipboardBlobVault.reference(name: name, size: 90_000)]])
        XCTAssertThrowsError(try ClipboardWritePayload.make([lost], plainText: false, separator: "\n"))
        XCTAssertThrowsError(try ClipboardWritePayload.make([lost], plainText: true, separator: "\n"))
        let words = ClipboardEntry(title: "Hi", text: "Hi", items: [[NSPasteboard.PasteboardType.string.rawValue: Data("Hi".utf8)]])
        XCTAssertEqual(try ClipboardWritePayload.make([words], plainText: false, separator: "\n"), words.items)
    }

    // MARK: Recipes

    func testRecipesAreSavedAgainAfterAFailure() throws {
        let file = folder.appendingPathComponent("recipes.json")
        try Data("not json".utf8).write(to: file)
        let store = PasteRecipeStore(fileURL: file)
        XCTAssertNotNil(store.lastError)
        store.upsert(PasteRecipe(name: "A", steps: [PasteRecipeStep(.trimWhitespace)]))
        XCTAssertNil(store.lastError)
        XCTAssertEqual(PasteRecipeStore(fileURL: file).recipes.map(\.name), ["A"])
        XCTAssertEqual(names(in: folder).filter { $0.contains("unreadable") }.count, 1, "the damaged file is kept")

        let blocker = folder.appendingPathComponent("disk")
        try Data().write(to: blocker)
        let away = blocker.appendingPathComponent("recipes.json")
        let later = PasteRecipeStore(fileURL: away)
        later.upsert(PasteRecipe(name: "B", steps: [PasteRecipeStep(.trimWhitespace)]))
        XCTAssertNotNil(later.lastError)
        try FileManager.default.removeItem(at: blocker)
        later.upsert(PasteRecipe(name: "C", steps: [PasteRecipeStep(.trimWhitespace)]))
        XCTAssertNil(later.lastError)
        XCTAssertEqual(PasteRecipeStore(fileURL: away).recipes.map(\.name), ["B", "C"])
    }

    func testCleaningALinkLeavesTheRestAsWritten() throws {
        XCTAssertEqual(try ClipboardRecipeEngine.apply(.cleanLink, to: "https://a.example/c?tel=%2B82-10&utm_source=x&sig=a%2Fb%3D"),
                       "https://a.example/c?tel=%2B82-10&sig=a%2Fb%3D")
        XCTAssertEqual(try ClipboardRecipeEngine.apply(.cleanLink, to: "https://a.example/c?utm%5Fsource=x"), "https://a.example/c")
    }

    func testAnEmptyBulletStaysOnItsLine() throws {
        XCTAssertEqual(try PasteRecipeEngine.apply(PasteRecipeStep(.normalizeBullets), to: "•\n•\tone"), "•\n- one")
    }

    // MARK: Smart Rules

    private func rule(_ conditions: [SmartPinboardCondition], board: UUID = UUID()) -> SmartPinboardRule {
        SmartPinboardRule(name: "Rule", boardID: board, conditions: conditions)
    }

    func testALinkIsFoundAfterTheWordHTTP() {
        XCTAssertEqual(SmartPinboardEngine.firstHost(in: "http or https: see https://github.com/a"), "github.com")
        XCTAssertEqual(SmartPinboardEngine.firstHost(in: "(HTTPS://Example.com/x)")?.lowercased(), "example.com")
        XCTAssertNil(SmartPinboardEngine.firstHost(in: "http is a protocol"))
        XCTAssertNil(SmartPinboardEngine.firstHost(in: String(repeating: "http", count: 5_000)))
        XCTAssertNil(SmartPinboardEngine.firstHost(in: nil))
    }

    func testARuleSaysWhatIsStillMissing() {
        XCTAssertEqual(SmartPinboardEngine.gap(in: rule([.init(.app, " , ")])), "“Copied From” is empty")
        XCTAssertEqual(SmartPinboardEngine.gap(in: rule([.init(.kind, "text"), .init(.maxLength, "many")])),
                       "“At Most (Characters)” needs a whole number")
        XCTAssertNil(SmartPinboardEngine.gap(in: rule([.init(.app, "Figma"), .init(.minLength, "5"), .init(.pattern, "")])))
    }

    /// 9.4.1: a rule files a copy whatever it looks like, and asks for no verdict.
    func testARuleFilesWhatMatches() async throws {
        let suite = "AOM931Read15Tests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = ClipboardStore(directory: folder)
        await store.ready()
        let board = store.createBoard(name: "Invoices").id
        let rules = SmartPinboardRuleStore(defaults: defaults)
        rules.setRules([rule([.init(.textContains, "invoice")])], for: board)
        let intelligence = ClipboardIntelligence.shared, original = intelligence.classifier, asked = AOMLocked<[UUID]>([])
        intelligence.classifier = { entry in
            asked.withValue { $0.append(entry.id) }
            return original(entry)
        }
        defer { intelligence.classifier = original }
        let other = try XCTUnwrap(store.createTextItem("lunch at noon"))
        let invoice = try XCTUnwrap(store.createTextItem("invoice 42"))
        // Made up here: the shape of a key, not one.
        let key = try XCTUnwrap(store.createTextItem("invoice ghp_" + String(repeating: "aB3dE6", count: 6)))
        let filed = [other, invoice, key]
        filed.forEach { store.fileBySmartRules($0.id, rules: rules) }
        XCTAssertTrue(Set(asked.value).isDisjoint(with: filed.map(\.id)))
        XCTAssertEqual(Set(store.entries.filter { $0.pinboardIDs == [board] }.map(\.id)), [invoice.id, key.id])
    }

    // MARK: Words

    func testSettingsCountsInWords() {
        XCTAssertEqual(ClipboardSettingsView.unpinned(1), "1 unpinned item")
        XCTAssertEqual(ClipboardSettingsView.unpinned(1, oldest: true), "the oldest unpinned item")
        XCTAssertEqual(ClipboardSettingsView.unpinned(12, oldest: true), "the 12 oldest unpinned items")
        XCTAssertEqual(ClipboardSettingsView.restored(.init()), "Nothing to restore")
        XCTAssertEqual(ClipboardSettingsView.restored(.init(entryIDs: [UUID()], boardCount: 0)), "Restored 1 item")
        XCTAssertEqual(ClipboardSettingsView.restored(.init(entryIDs: [UUID(), UUID()], boardCount: 1)), "Restored 1 pinboard and 2 items")
    }
}
