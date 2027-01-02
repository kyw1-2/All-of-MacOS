import AppKit
import Darwin
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.3.1, reader 14: the first half of the clipboard. Synthetic items only;
/// the system clipboard, the network and the person's history aren't touched.
@MainActor
final class AOM931Read14Tests: XCTestCase {
    private func clip(_ text: String, title: String? = nil, source: String? = nil) -> ClipboardEntry {
        var entry = ClipboardEntry.captured(items: [[NSPasteboard.PasteboardType.string.rawValue: Data(text.utf8)]],
                                            sourceName: source, sourceBundleID: source.map { "test.\($0)" }, at: Date(timeIntervalSince1970: 1_780_000_000))
        if let title { entry.title = title }
        return entry
    }

    // MARK: What is kept in memory

    func testABlobIsFoundByItsHashInItsFolder() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("AOM931-14-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let vault = ClipboardBlobVault()
        var references: [(data: Data, payload: Data)] = []
        for (place, text) in [("one", "first payload"), ("one", "second payload"), ("two", "third payload")] {
            let blobs = folder.appendingPathComponent(place, isDirectory: true)
            try FileManager.default.createDirectory(at: blobs, withIntermediateDirectories: true)
            let payload = Data(text.utf8), name = payload.sha256Hex
            try payload.write(to: blobs.appendingPathComponent(name))
            XCTAssertFalse(vault.isRegistered(name))
            vault.register(name: name, file: blobs.appendingPathComponent(name), encrypted: false)
            XCTAssertTrue(vault.isRegistered(name))
            references.append((ClipboardBlobVault.reference(name: name, size: payload.count), payload))
        }
        for (reference, payload) in references { XCTAssertEqual(vault.resolve(reference, caching: false), payload) }
        XCTAssertEqual(vault.cachedByteCount, 0)
        // Its bytes changed on disk, or it is gone: nothing is handed out.
        let changed = references[0].payload.sha256Hex
        try Data("other".utf8).write(to: folder.appendingPathComponent("one").appendingPathComponent(changed))
        XCTAssertNil(vault.resolve(references[0].data))
        // Copied text that only looks like a reference stays that text.
        let capitals = ClipboardBlobVault.reference(name: changed.uppercased(), size: 5)
        XCTAssertEqual(vault.resolve(capitals), capitals)
    }

    func testClipboardSaveRepairsShortBlobAndLeavesUnrelatedFiles() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let blobs = folder.appendingPathComponent("blobs")
        let fm = FileManager.default
        try fm.createDirectory(at: blobs, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: folder) }
        let bytes = Data(repeating: 42, count: ClipboardHistoryArchive.blobThreshold + 1)
        let payload = blobs.appendingPathComponent(bytes.sha256Hex)
        try Data([1]).write(to: payload)
        let note = blobs.appendingPathComponent("notes")
        try Data([2]).write(to: note)
        let other = blobs.appendingPathComponent(String(repeating: "a", count: 64))
        try fm.createDirectory(at: other, withIntermediateDirectories: false)
        let entry = ClipboardEntry(title: "Fixture", kind: .image, items: [["public.png": bytes]])
        let document = ClipboardHistoryArchive.Document(entries: [entry], boards: [])
        XCTAssertNotNil(ClipboardHistoryArchive.writeIndex(document, directory: folder, encrypt: false))
        XCTAssertEqual(try Data(contentsOf: payload), bytes)
        XCTAssertEqual(try Data(contentsOf: note), Data([2]))
        XCTAssertTrue(fm.fileExists(atPath: other.path))
    }

    func testClipboardRestoreRejectsLinkedFoldersAndNonFilePayloads() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let other = root.appendingPathComponent("other")
        let blobs = root.appendingPathComponent("blobs")
        let fm = FileManager.default
        try fm.createDirectory(at: other, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let data = Data("fixture".utf8), name = data.sha256Hex
        try data.write(to: other.appendingPathComponent(name))
        try fm.createSymbolicLink(at: blobs, withDestinationURL: other)
        let ref = ClipboardHistoryArchive.indexValue(for: data, blobName: name)
        let entry = ClipboardEntry(title: "Fixture", kind: .image, items: [["public.png": ref]])
        var doc = ClipboardHistoryArchive.Document(entries: [entry], boards: [])
        XCTAssertThrowsError(try ClipboardHistoryArchive.restoreBlobs(&doc, from: root, encrypted: false))
        try fm.removeItem(at: blobs)
        try fm.createDirectory(at: blobs.appendingPathComponent(name), withIntermediateDirectories: true)
        XCTAssertThrowsError(try ClipboardHistoryArchive.restoreBlobs(&doc, from: root, encrypted: false))
    }

    func testAReferenceIsReadStrictly() {
        let name = String(repeating: "0f", count: 32)
        func parsed(_ text: String) -> Int? { ClipboardBlobVault.parse(Data(text.utf8))?.size }
        XCTAssertEqual(parsed("AOMLAZY1:\(name):0"), 0)
        XCTAssertEqual(parsed("AOMLAZY1:\(name):20971520"), 20_971_520)
        XCTAssertEqual(ClipboardBlobVault.parse(Data("AOMLAZY1:\(name):7".utf8))?.name, name)
        for text in ["AOMLAZY1:\(name):", "AOMLAZY1:\(name)-7", "AOMLAZY1:\(name):7x", "AOMLAZY1:\(name):-7",
                     "AOMLAZY1:\(name.dropLast())g:7", "AOMLAZY1:\(name):99999999999999999999", "AOMLAZY2:\(name):7"] {
            XCTAssertNil(parsed(text), text)
            XCTAssertEqual(ClipboardBlobVault.size(of: Data(text.utf8)), text.utf8.count, "ordinary text counts as itself")
        }
        // A slice of other data has indices of its own.
        let slice = Data("xx AOMLAZY1:\(name):42".utf8).dropFirst(3)
        XCTAssertEqual(ClipboardBlobVault.parse(slice)?.name, name)
        XCTAssertEqual(ClipboardBlobVault.size(of: slice), 42)
    }

    func testOversizedReferenceTextCountsAsOrdinaryBytes() {
        let name = String(repeating: "01", count: 32)
        for size in [ClipboardStore.maximumEntryBytes + 1, Int.max] {
            let marker = ClipboardBlobVault.reference(name: name, size: size)
            let entry = ClipboardEntry(title: "Fixture", kind: .image, items: [["a": marker, "b": Data([1])]])
            XCTAssertNil(ClipboardBlobVault.parse(marker))
            XCTAssertEqual(entry.byteCount, marker.count + 1)
        }
    }

    func testAnIdleCacheIsEmptiedOnce() async {
        let emptied = expectation(description: "emptied")
        let idle = ClipboardIdleClear(after: 0) { emptied.fulfill() }
        idle.touch()
        await fulfillment(of: [emptied], timeout: 5)
        withExtendedLifetime(idle) {}
    }

    // MARK: A copy

    func testWhatACopyIsIsReadFromItsStart() {
        func kind(_ text: String) -> ClipboardEntry.Kind { clip(text).kind }
        for link in ["https://example.com", " HTTP://EXAMPLE.COM/a \n", "mailto:a@example.com"] { XCTAssertEqual(kind(link), .link, link) }
        for text in ["https://example.com and more", "ftp://example.com", "note: http", "a:b", "http", ":", "C:\\x"] { XCTAssertEqual(kind(text), .text, text) }
        for color in ["#abc", " #A1B2C3\n", "#A1B2C3D4", "rgb(1, 2, 3)"] { XCTAssertEqual(kind(color), .color, color) }
        for text in ["#abcde", "#A1B2C3 and more", "rgb(1, 2)"] { XCTAssertEqual(kind(text), .text, text) }
    }

    func testACopysTitleIsItsFirstLine() {
        XCTAssertEqual(clip("\n\n  first line\nsecond").title, "first line")
        XCTAssertEqual(clip("one\r\ntwo").title, "one")
        XCTAssertEqual(clip(String(repeating: "가", count: 300)).title, String(repeating: "가", count: 100))
        XCTAssertEqual(clip(String(repeating: "x", count: 99) + "\nnext").title.count, 99)
        XCTAssertEqual(clip(" \n ").title, "Text")
        // As the card works it out by itself, so that its header says "Text".
        for text in ["  a title\nmore", String(repeating: "long ", count: 60)] {
            XCTAssertEqual(clip(text).title, ClipboardCardText.automaticTitle(text))
        }
    }

    /// Every stored property of an item is in its archive, under the name it
    /// always had: one left out would be lost with the next save.
    func testAnItemIsSavedWhole() throws {
        var entry = clip("https://example.com", title: "Example", source: "Browser")
        entry.pinboardIDs = [UUID()]
        entry.recognizedText = "Total\n12 000원"
        entry.recognizedImageDigest = "digest"
        entry.recognizedLines = [ClipboardOCRLine(text: "Total", box: CGRect(x: 0.1, y: 0.2, width: 0.4, height: 0.1)),
                                 ClipboardOCRLine(text: "", box: .zero),
                                 ClipboardOCRLine(text: "\u{0301}12 000원", box: CGRect(x: 0.5, y: 0.2, width: 0.25, height: 0.1))]
        entry.duplicatedFrom = UUID()
        entry.contentRevision = UUID()
        entry.expiresAt = Date(timeIntervalSince1970: 1_790_000_000)
        entry.burnAfterPaste = true
        entry.note = "why"
        entry.tags = ["receipt"]
        XCTAssertEqual(entry.recognizedLines?.map(\.text), ["Total", "", "\u{0301}12 000원"])

        let data = try JSONEncoder().encode(entry)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(Set(object.keys), ["id", "title", "text", "kind", "sourceName", "sourceBundleID", "createdAt", "lastCopiedAt", "pinboardIDs",
                                          "items", "recognizedText", "recognizedImageDigest", "recognizedLines", "duplicatedFrom",
                                          "contentRevision", "expiresAt", "burnAfterPaste", "note", "tags"])
        XCTAssertEqual(Mirror(reflecting: entry).children.count, object.count, "a new stored property needs a name in CodingKeys")
        XCTAssertEqual((object["recognizedLines"] as? [[String: Any]])?.first?["text"] as? String, "Total", "the list of lines, as before")
        XCTAssertEqual(try JSONDecoder().decode(ClipboardEntry.self, from: data), entry)

        // An archive from before a property existed.
        let old = object.filter { ["id", "title", "kind", "createdAt", "lastCopiedAt", "pinboardIDs", "items"].contains($0.key) }
        let restored = try JSONDecoder().decode(ClipboardEntry.self, from: JSONSerialization.data(withJSONObject: old))
        XCTAssertEqual(restored.id, entry.id)
        XCTAssertNil(restored.recognizedLines)
        XCTAssertNil(restored.tags)
    }

    // MARK: Search

    func testASearchByMeaningWithoutAModelStillFindsTheWords() {
        let items = [clip("회의록 초안"), clip("lunch at noon"), clip("다음 회의록은 금요일")]
        let found = ClipboardMeaningIndex.byWords("회의록", in: items[...])
        XCTAssertEqual(found?.map(\.id), [items[0].id, items[2].id])
    }

    /// Whichever models this Mac has, an item with the words is in the answer.
    func testASearchByMeaningNeverLosesAnItemWithTheWords() throws {
        let index = ClipboardMeaningIndex()
        let far = clip("invoice invoice 4471 parking garage umbrella volcano"), korean = clip("영수증 4471")
        XCTAssertTrue(try XCTUnwrap(index.rank("umbrella", in: [far, korean])).contains { $0.id == far.id })
        XCTAssertTrue(try XCTUnwrap(index.rank("영수증", in: [far, korean])).contains { $0.id == korean.id })
    }

    func testAWordThatMatchesNothingHidesNoOtherPlace() {
        let line = ClipboardOCRLine(text: "abc abc", box: CGRect(x: 0, y: 0, width: 1, height: 1))
        XCTAssertEqual(ClipboardImageText.matchBoxes(in: [line], terms: ["\u{0301}", "abc"]).count, 2)
    }

    // MARK: AI tools

    private func call(_ name: String, _ arguments: [String: Any], _ store: ClipboardStore) async throws -> (value: [String: Any], isError: Bool, text: String) {
        let message: [String: Any] = ["jsonrpc": "2.0", "id": 7, "method": "tools/call", "params": ["name": name, "arguments": arguments] as [String: Any]]
        let answered = await ClipboardMCPHandler.respond(to: message, store: store)
        let response = try XCTUnwrap(answered)
        XCTAssertEqual(response["id"] as? Int, 7)
        let result = try XCTUnwrap(response["result"] as? [String: Any])
        let content = try XCTUnwrap((result["content"] as? [[String: Any]])?.first?["text"] as? String)
        return (result["structuredContent"] as? [String: Any] ?? [:], result["isError"] as? Bool == true, content)
    }

    func testASearchByAnAIToolRefusesWhatItCantRead() async throws {
        let store = try await store(["meeting notes", "invoice"])
        let all = try await call("search", [:], store)
        XCTAssertEqual(all.value["total"] as? Int, 2)
        let one = try await call("search", ["query": "invoice", "type": "text"], store)
        XCTAssertEqual(one.value["total"] as? Int, 1)
        // Each of these came back with the whole history.
        for wrong in [["type": "picturez"], ["after": "last week-ish"], ["before": "31/12/2026"],
                      ["pinboard_id": "Work"], ["pinboard_id": UUID().uuidString]] {
            let answer = try await call("search", wrong, store)
            XCTAssertTrue(answer.isError, "\(wrong)")
            XCTAssertFalse(answer.text.isEmpty)
        }
        let later = try await call("search", ["after": "2100-01-01"], store)
        XCTAssertEqual(later.value["total"] as? Int, 0)
        // A quotation mark left open in the query doesn't take the app in.
        let elsewhere = try await call("search", ["query": "\"notes", "app": "No Such App"], store)
        XCTAssertEqual(elsewhere.value["total"] as? Int, 0)
        await store.flush()
    }

    func testMalformedMCPSearchNeverReturnsUnfilteredHistory() async throws {
        let store = try await store(["fixture row"])
        for key in ["query", "type", "app", "pinboard_id", "after", "before", "limit"] {
            let answer = try await call("search", [key: ["bad type"]], store)
            XCTAssertTrue(answer.isError, key)
            XCTAssertFalse(answer.text.contains("fixture row"))
        }
        let blank = try await call("search", ["query": "fixture", "type": NSNull(), "limit": NSNull()], store)
        XCTAssertFalse(blank.isError)
        XCTAssertTrue(blank.text.contains("fixture row"))
        let params: [String: Any] = ["name": "search", "arguments": ["bad type"]]
        let answer = await ClipboardMCPHandler.respond(to: ["jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": params], store: store)
        XCTAssertEqual((answer?["result"] as? [String: Any])?["isError"] as? Bool, true)
        await store.flush()
    }

    func testHistoryPasteRechecksCancellationAndBoardLock() async throws {
        let store = try await store(["fixture"])
        let entry = try XCTUnwrap(store.entries.first)
        let board = store.createBoard(name: "Fixture")
        store.pin(entryID: entry.id, boardID: board.id)
        XCTAssertTrue(ParityActions.canPaste(entry, from: board.id, store: store, cancelled: false))
        XCTAssertFalse(ParityActions.canPaste(entry, from: board.id, store: store, cancelled: true))
        store.setBoardLocked(id: board.id, locked: true)
        XCTAssertFalse(ParityActions.canPaste(entry, from: nil, store: store, cancelled: false))
        await store.flush()
    }

    func testMCPExcludesExpiredAndLockedRowsFromReadsAndCounts() async throws {
        let past = Date().addingTimeInterval(-7200)
        let store = ClipboardStore(now: { past })
        await store.ready()
        let open = store.createBoard(name: "Work")
        let locked = store.createBoard(name: "Private")
        let expired = try XCTUnwrap(store.createTextItem("old note"))
        let hidden = try XCTUnwrap(store.createTextItem("private note"))
        store.pin(entryID: hidden.id, boardID: open.id)
        store.pin(entryID: hidden.id, boardID: locked.id)
        store.pin(entryID: expired.id, boardID: open.id)
        store.setBoardLocked(id: locked.id, locked: true)
        store.setLifetime(.hour, entryIDs: [expired.id])
        XCTAssertTrue(store.entries.contains { $0.id == expired.id })
        for id in [expired.id, hidden.id] {
            let read = try await call("read_item", ["id": id.uuidString], store)
            XCTAssertTrue(read.isError)
        }
        let search = try await call("search", [:], store)
        XCTAssertEqual(search.value["total"] as? Int, 0)
        let list = try await call("list_pinboards", [:], store)
        let boards = try XCTUnwrap(list.value["pinboards"] as? [[String: Any]])
        XCTAssertEqual(boards.first { $0["id"] as? String == open.id.uuidString }?["itemCount"] as? Int, 0)
        await store.flush()
    }

    func testMCPClosingMidBatchDropsRemainingRequests() async throws {
        var pair = [Int32](repeating: -1, count: 2)
        guard socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0 else { return XCTFail("socketpair") }
        defer { Darwin.close(pair[1]) }
        let connection = ClipboardMCPServer.Connection(fd: pair[0], queue: DispatchQueue(label: "test.mcp"))
        defer { connection.close() }
        let closed = expectation(description: "closed")
        var seen: [String] = []
        connection.onLine = { [weak connection] line in
            seen.append(line)
            connection?.close()
        }
        connection.onClose = { closed.fulfill() }
        let data = Data("first\nsecond\n".utf8)
        try FileHandle(fileDescriptor: pair[1], closeOnDealloc: false).write(contentsOf: data)
        connection.start()
        await fulfillment(of: [closed], timeout: 3)
        XCTAssertEqual(seen, ["first"])
    }

    func testMCPLimitsIndividualLinesAcrossReads() {
        var lines = ClipboardMCPLines(limit: 5)
        XCTAssertEqual(lines.append(Array("abcd".utf8)[...]), [])
        XCTAssertEqual(lines.append(Array("e\nxyz\n\n12".utf8)[...]), ["abcde", "xyz"])
        XCTAssertEqual(lines.append(Array("345".utf8)[...]), [])
        XCTAssertNil(lines.append(Array("6\n".utf8)[...]))
        var single = ClipboardMCPLines(limit: 5)
        XCTAssertNil(single.append(Array("123456\n".utf8)[...]))
    }

    func testMCPSocketPreservesFilesAndRejectsUnrelatedOK() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let link = file.appendingPathExtension("link")
        defer { try? FileManager.default.removeItem(at: link); try? FileManager.default.removeItem(at: file) }
        XCTAssertTrue(ClipboardMCPServer.removeSocket(at: file.path))
        try Data("fixture".utf8).write(to: file)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
        XCTAssertFalse(ClipboardMCPServer.removeSocket(at: file.path))
        XCTAssertFalse(ClipboardMCPServer.removeSocket(at: link.path))
        XCTAssertEqual(try Data(contentsOf: link), Data("fixture".utf8))
        XCTAssertFalse(ClipboardMCPBridge.accepted(#"{"aom_mcp_auth":"denied","other":"ok"}"#))
        XCTAssertTrue(ClipboardMCPBridge.accepted(#"{"aom_mcp_auth":"ok"}"#))
    }

    func testMCPRedactsSecretBoardNamesAndSourceLabels() async throws {
        let token = "ghp_" + String(repeating: "a1", count: 18)
        let store = try await store(["fixture"])
        let board = store.createBoard(name: token)
        let entry = try XCTUnwrap(store.entries.first)
        store.pin(entryID: entry.id, boardID: board.id)
        let source = ClipboardMCPHandler.summary(clip("fixture", source: token), store: store)
        XCTAssertEqual(source["app"] as? String, ClipboardSecretScanner.placeholder)
        for (tool, args) in [("search", [String: Any]()), ("list_pinboards", [:]), ("delete_pinboard", ["pinboard_id": board.id.uuidString])] {
            let reply = try await call(tool, args, store)
            XCTAssertFalse(reply.isError)
            XCTAssertFalse(reply.text.contains(token))
        }
        await store.flush()
    }

    func testMCPDeletionNeedsABooleanConfirmation() async throws {
        let store = try await store(["keep this"])
        let id = try XCTUnwrap(store.entries.first?.id)
        let board = store.createBoard(name: "Fixture")
        store.pin(entryID: id, boardID: board.id)
        let one = NSNumber(value: 1)
        _ = try await call("delete_item", ["id": id.uuidString, "confirm": one], store)
        XCTAssertTrue(store.entries.contains { $0.id == id })
        _ = try await call("delete_pinboard", ["pinboard_id": board.id.uuidString, "confirm": one], store)
        XCTAssertTrue(store.boards.contains { $0.id == board.id })
        _ = try await call("delete_pinboard", ["pinboard_id": board.id.uuidString, "confirm": true, "delete_items": one], store)
        XCTAssertFalse(store.boards.contains { $0.id == board.id })
        XCTAssertTrue(store.entries.contains { $0.id == id })
        _ = try await call("delete_item", ["id": id.uuidString, "confirm": true], store)
        XCTAssertFalse(store.entries.contains { $0.id == id })
        await store.flush()
    }

    func testDatesFromAnAIToolAreReadInEachCommonForm() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Seoul"))
        let nine = Date(timeIntervalSince1970: 1_798_070_400) // 2026-12-24 00:00 UTC, 09:00 in Seoul
        XCTAssertEqual(ClipboardMCPHandler.date("2026-12-24T00:00:00Z", calendar: calendar), nine)
        XCTAssertEqual(ClipboardMCPHandler.date("2026-12-24T09:00:00+09:00", calendar: calendar), nine)
        XCTAssertEqual(ClipboardMCPHandler.date("2026-12-24T00:00:00.000Z", calendar: calendar), nine)
        XCTAssertEqual(ClipboardMCPHandler.date("2026-12-24T09:00:00", calendar: calendar), nine)
        XCTAssertEqual(ClipboardMCPHandler.date("2026-12-24", calendar: calendar), nine.addingTimeInterval(-9 * 3_600))
        XCTAssertNil(ClipboardMCPHandler.date("2026-02-30", calendar: calendar))
        XCTAssertNil(ClipboardMCPHandler.date("soon", calendar: calendar))
    }

    func testASecretAnswersAnAIToolByItsMetadataOnly() async throws {
        let store = try await store(["deploy token ghp_" + String(repeating: "a1", count: 18), "deploy notes"])
        let secret = try XCTUnwrap(store.entries.last)
        store.setNote(entryID: secret.id, note: "staging key")
        let words = try await call("search", ["query": "deploy"], store)
        XCTAssertEqual(words.value["total"] as? Int, 1)
        let note = try await call("search", ["query": "note:staging"], store)
        XCTAssertEqual(note.value["total"] as? Int, 0, "its note can't be guessed at either")
        let everything = try await call("search", [:], store)
        XCTAssertEqual(everything.value["total"] as? Int, 2)
        XCTAssertFalse(everything.text.contains("ghp_"))
        let read = try await call("read_item", ["id": secret.id.uuidString], store)
        XCTAssertTrue(read.isError)
        XCTAssertFalse(read.text.contains("ghp_"))
        await store.flush()
    }

    func testAnAIToolCantEmptyAnItem() async throws {
        let store = try await store(["keep me"])
        let id = try XCTUnwrap(store.entries.first).id
        let answer = try await call("update_item", ["id": id.uuidString, "content": " \n"], store)
        XCTAssertTrue(answer.isError)
        XCTAssertEqual(store.entries.first?.text, "keep me")
        await store.flush()
    }

    // MARK: Suggestions

    /// The words of the window's title are looked for only where they can still
    /// matter; what is suggested stays the same.
    func testTheTitlesWordsStillLiftAnItem() {
        let now = Date(timeIntervalSince1970: 1_780_000_000)
        var matching = clip("quarterly budget review for the design team"), other = clip("something else entirely")
        matching.lastCopiedAt = now
        other.lastCopiedAt = now
        var context = ClipboardDestinationContext(bundleID: "test.editor", appName: "Editor", windowTitle: "Quarterly budget review", kind: .text)
        func suggested(_ context: ClipboardDestinationContext, age: TimeInterval = 0) -> [UUID] {
            ClipboardSuggestionRanker.rank([other, matching], context: context, events: [], classes: { _ in .unclassified },
                                           now: now.addingTimeInterval(age))
        }
        XCTAssertEqual(suggested(context), [matching.id], "0.35 for now and 0.5 for its words")
        XCTAssertEqual(suggested(context, age: 86_400), [], "a day later the words alone aren't enough")
        context.windowTitle = nil
        XCTAssertEqual(suggested(context), [])
    }

    func testSuggestionsForAnAIToolLeaveTheShelfsDestinationAlone() async throws {
        let store = try await store(["https://example.com/a"])
        let suite = "AOM931-14.\(UUID().uuidString)"
        let intelligence = ClipboardIntelligence(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        addTeardownBlock { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        intelligence.secureInputProbe = { false }
        intelligence.classifier = { _ in .link }
        intelligence.destinationReader = { _, bundleID, name, _ in .init(bundleID: bundleID, appName: name, kind: .search) }
        let before = intelligence.lastContext
        let target = ClipboardSuggestionTarget(pid: 1, bundleID: "test.browser", appName: "Browser")
        let answer = await intelligence.suggestions(for: target, store: store)
        XCTAssertEqual(answer.ids, store.entries.map(\.id))
        XCTAssertEqual(answer.context.kind, .search)
        XCTAssertEqual(intelligence.lastContext, before)
        intelligence.secureInputProbe = { true }
        let refused = await intelligence.suggestions(for: target, store: store)
        XCTAssertTrue(refused.ids.isEmpty)
        XCTAssertTrue(refused.context.blocksSuggestions)
        await store.flush()
    }

    // MARK: The shelf

    func testUndoSaysWhatCameBack() {
        XCTAssertEqual(ClipboardPanelState.restoredStatus(items: 0, boards: 0), "Nothing to restore.")
        XCTAssertEqual(ClipboardPanelState.restoredStatus(items: 1, boards: 0), "Restored 1 item.")
        XCTAssertEqual(ClipboardPanelState.restoredStatus(items: 3, boards: 0), "Restored 3 items.")
        XCTAssertEqual(ClipboardPanelState.restoredStatus(items: 0, boards: 2), "Restored 2 pinboards.")
        XCTAssertEqual(ClipboardPanelState.restoredStatus(items: 2, boards: 1), "Restored 1 pinboard and 2 items.")
    }

    private func store(_ texts: [String]) async throws -> ClipboardStore {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("AOM931-14-\(UUID().uuidString)", isDirectory: true)
        let board = NSPasteboard(name: .init("AOM931-14.\(UUID().uuidString)"))
        addTeardownBlock {
            board.releaseGlobally()
            try? FileManager.default.removeItem(at: folder)
        }
        let store = ClipboardStore(directory: folder, pasteboard: board)
        await store.ready()
        for text in texts { _ = try XCTUnwrap(store.createTextItem(text)) }
        return store
    }

    func testAClosedShelfForgetsItsListAndFindsItAgain() async throws {
        let store = try await store(["one", "two"])
        let state = ClipboardPanelState()
        let page = try XCTUnwrap(state.displayedSnapshot(in: store))
        XCTAssertEqual(state.displayedIDs, page.ids)
        state.forgetResults()
        XCTAssertTrue(state.displayedIDs.isEmpty, "nothing of the old list is kept")
        XCTAssertFalse(state.isSearchPending)
        XCTAssertEqual(state.displayedSnapshot(in: store)?.ids, page.ids)
        await store.flush()
    }

    /// Suggestions lead the history. A search under way isn't theirs, and was
    /// started again when they came.
    func testSuggestionsDontRestartASearch() async throws {
        let store = try await store(["Fixture A", "Fixture B"])
        let state = ClipboardPanelState()
        state.query = "Fixture"
        XCTAssertNil(state.displayedSnapshot(in: store))
        let deadline = ContinuousClock.now + .seconds(5)
        while state.isSearchPending {
            if ContinuousClock.now >= deadline { throw POSIXError(.ETIMEDOUT) }
            try await Task.sleep(for: .milliseconds(10))
        }
        let found = try XCTUnwrap(state.displayedSnapshot(in: store))
        state.suggestedIDs = [try XCTUnwrap(found.ids.last)]
        XCTAssertTrue(state.displayedSnapshot(in: store) === found, "the same page, not a new search")
        await store.flush()
    }
}
