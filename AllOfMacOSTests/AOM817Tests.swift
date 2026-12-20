import CryptoKit
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 8.17: the utility spec v2 — Uninstall Sentinel (U06), Paste Recipe Studio
/// (U01), Clip Notes & Tags (U02), Finder tags in Files (U08) — and the
/// clipboard key that no longer asks for the login password on every update.
@MainActor
final class AOM817Tests: XCTestCase {
    // MARK: Clipboard key (no Keychain prompt on updates)

    private final class KeyBox {
        var file: Data?
        var written: Data?
        var keychainReads = 0
        init(file: Data? = nil) { self.file = file }
    }

    private func sources(_ box: KeyBox, keychain: (OSStatus, Data?) = (errSecItemNotFound, nil)) -> ClipboardArchiveEncryption.KeySources {
        .init(readFile: { box.file },
              createFile: { data in
                  if let file = box.file { return file }
                  box.file = data
                  box.written = data
                  return data
              },
              readKeychain: { box.keychainReads += 1; return keychain })
    }

    func testKeyFileWinsAndTheKeychainIsNotRead() throws {
        let key = Data(repeating: 7, count: 32)
        let box = KeyBox(file: key)
        let resolved = try ClipboardArchiveEncryption.resolveKey(
            createIfMissing: true, sources: sources(box, keychain: (errSecSuccess, Data(repeating: 1, count: 32))))
        XCTAssertEqual(resolved.withUnsafeBytes { Data($0) }, key)
        XCTAssertEqual(box.keychainReads, 0, "an update that finds the key file never touches the Keychain")
        XCTAssertNil(box.written)
    }

    func testOldKeychainKeyMovesIntoTheFileOnce() throws {
        let old = Data(repeating: 3, count: 32)
        let box = KeyBox()
        let resolved = try ClipboardArchiveEncryption.resolveKey(createIfMissing: false, sources: sources(box, keychain: (errSecSuccess, old)))
        XCTAssertEqual(resolved.withUnsafeBytes { Data($0) }, old, "old history still opens with the same key")
        XCTAssertEqual(box.written, old)
        // The next launch (and every later update) reads the file only.
        _ = try ClipboardArchiveEncryption.resolveKey(createIfMissing: false, sources: sources(box, keychain: (errSecSuccess, old)))
        XCTAssertEqual(box.keychainReads, 1)
    }

    func testDeniedKeychainKeepsHistoryAndWritesNothing() {
        let box = KeyBox()
        XCTAssertThrowsError(try ClipboardArchiveEncryption.resolveKey(
            createIfMissing: true, sources: sources(box, keychain: (errSecAuthFailed, nil)))) { error in
            guard case .keychain(errSecAuthFailed)? = error as? ClipboardArchiveEncryption.Failure else {
                return XCTFail("expected a transient Keychain failure, got \(error)")
            }
        }
        XCTAssertNil(box.written, "no new key may replace one the person didn't hand over")
    }

    func testFreshInstallMakesAKeyFile() throws {
        let box = KeyBox()
        let resolved = try ClipboardArchiveEncryption.resolveKey(createIfMissing: true, sources: sources(box))
        XCTAssertEqual(box.written?.count, 32)
        XCTAssertEqual(resolved.withUnsafeBytes { Data($0) }, box.written)
        XCTAssertThrowsError(try ClipboardArchiveEncryption.resolveKey(createIfMissing: false, sources: sources(KeyBox())))
    }

    func testKeyFileIsPrivateAndNeverReplaced() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("AOM817Key-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("clipboard-history.key")
        let first = Data(repeating: 9, count: 32)
        XCTAssertEqual(try ClipboardArchiveEncryption.createKeyFile(at: url, data: first), first)
        XCTAssertEqual(try ClipboardArchiveEncryption.createKeyFile(at: url, data: Data(repeating: 1, count: 32)), first,
                       "a second writer gets the first key, never a new one")
        let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o600)
        XCTAssertEqual(try ClipboardArchiveEncryption.readKeyFile(at: url), first)
    }

    // MARK: Uninstall Sentinel (U06)

    func testNewAppsAreOnlyNewTopLevelBundles() {
        XCTAssertEqual(UninstallSentinel.newApps(known: ["Old.app", "notes.txt"],
                                                 current: ["Old.app", "notes.txt", "Foo.app", "Foo 2.app", "Bar.zip"]),
                       ["Foo 2.app", "Foo.app"])
    }

    func testSkipsSystemAOMIgnoredAndRecentlyOffered() {
        let now = Date()
        var state = UninstallSentinel.State()
        XCTAssertEqual(UninstallSentinel.skipReason(bundleID: nil, path: "/x/Foo.app", state: state), .notAnApp)
        XCTAssertEqual(UninstallSentinel.skipReason(bundleID: "com.apple.Safari", path: "/x/Safari.app", state: state), .systemApp)
        XCTAssertEqual(UninstallSentinel.skipReason(bundleID: "com.kyw.allofmacos", path: "/x/AOM.app", state: state), .isAOM)
        XCTAssertNil(UninstallSentinel.skipReason(bundleID: "com.foo.app", path: "/x/Foo.app", state: state, now: now))
        state.ignored.insert("com.foo.app")
        XCTAssertEqual(UninstallSentinel.skipReason(bundleID: "com.foo.app", path: "/x/Foo.app", state: state), .ignored)
        state.ignored = []
        state.uninstalledByAOM["com.foo.app"] = now
        XCTAssertEqual(UninstallSentinel.skipReason(bundleID: "com.foo.app", path: "/x/Foo.app", state: state, now: now),
                       .uninstalledByAOM, "an app AOM's own uninstaller removed is never offered")
        state.uninstalledByAOM = [:]
        state.record(.init(bundleID: "com.foo.app", name: "Foo", trashedPath: "/x/Foo.app", date: now,
                           fileCount: 3, bytes: 1_000, outcome: .offered), now: now)
        XCTAssertEqual(UninstallSentinel.skipReason(bundleID: "com.foo.app", path: "/x/Foo.app", state: state,
                                                    now: now.addingTimeInterval(3_600)), .offeredRecently)
        XCTAssertNil(UninstallSentinel.skipReason(bundleID: "com.foo.app", path: "/x/Foo.app", state: state,
                                                  now: now.addingTimeInterval(UninstallSentinel.repeatWindow + 1)))
    }

    func testRecentListKeepsTwentyAndIgnoreSticks() {
        var state = UninstallSentinel.State()
        for index in 0..<25 {
            state.record(.init(bundleID: "com.app.\(index)", name: "App \(index)", trashedPath: "/t/\(index).app",
                               date: Date(), fileCount: 1, bytes: 1, outcome: .offered))
        }
        XCTAssertEqual(state.recent.count, UninstallSentinel.recentLimit)
        XCTAssertEqual(state.recent.first?.bundleID, "com.app.24")
        state.setOutcome(.ignored, for: state.recent[0].id)
        XCTAssertTrue(state.ignored.contains("com.app.24"))
        let data = try? JSONEncoder().encode(state)
        XCTAssertEqual(data.flatMap { try? JSONDecoder().decode(UninstallSentinel.State.self, from: $0) }, state)
    }

    func testQuestionSaysNothingMovesUntilReviewed() {
        let offer = UninstallSentinel.Offer(bundleID: "com.foo", name: "Foo", trashedPath: "/t/Foo.app", date: Date(),
                                            fileCount: 42, bytes: 83_000_000, outcome: .offered)
        let question = UninstallSentinel.question(for: offer)
        XCTAssertEqual(question.title, "Foo moved to the Trash")
        XCTAssertTrue(question.detail.contains("42 related files"))
        XCTAssertTrue(question.detail.contains("Nothing moves"))
        XCTAssertFalse(UserDefaults(suiteName: "AOM817-\(UUID().uuidString)")!.bool(forKey: UninstallSentinel.enabledKey),
                       "the Trash watcher is off until turned on")
    }

    func testWatcherStaysOffInTestsAndOpensNothing() {
        let watcher = UninstallSentinelWatcher.shared
        watcher.refresh()
        XCTAssertEqual(watcher.status, .off)
    }

    func testTrashedAppReviewStartsWithNothingChecked() throws {
        let library = FileManager.default.temporaryDirectory.appendingPathComponent("AOM817Lib-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: library) }
        let support = library.appendingPathComponent("Application Support/com.foo.app")
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        let scan = CleanupTools.leftoverScan(bundleID: "com.foo.app", appName: "Foo", library: library)
        XCTAssertEqual(scan.matches.count, 1)
        XCTAssertEqual(scan.matches.first?.kind, .bundleID)
    }

    // MARK: Paste Recipe Studio (U01)

    func testBuiltInRecipesMatchTheFixedRewritesByteForByte() throws {
        let samples = ["  <b>Hi</b>&amp;  there\u{200B}  ", "https://a.com/x?utm_source=n&id=1", "b\na\nb\n", "{\"b\":1,\"a\":[1,2]}"]
        for builtIn in ClipboardRecipe.allCases {
            let recipe = try XCTUnwrap(PasteRecipe.builtIns.first { $0.id == PasteRecipe.builtInID(builtIn) })
            for sample in samples {
                let fixed = try? ClipboardRecipeEngine.apply(builtIn, to: sample)
                let stacked = try? PasteRecipeEngine.apply(recipe, to: sample)
                XCTAssertEqual(Data((fixed ?? "").utf8), Data((stacked ?? "").utf8), "\(builtIn) on \(sample)")
                XCTAssertEqual(PasteRecipeEngine.preview(recipe, input: sample).output, fixed, "the preview is what pastes")
            }
        }
    }

    func testStepsRunInOrderAndOffStepsDoNothing() throws {
        var recipe = PasteRecipe(name: "Tidy", steps: [PasteRecipeStep(.removeTracking), PasteRecipeStep(.uppercase),
                                                       PasteRecipeStep(.trimWhitespace)])
        let input = "  see https://a.com/p?utm_medium=x&q=1  "
        XCTAssertEqual(try PasteRecipeEngine.apply(recipe, to: input), "SEE HTTPS://A.COM/P?Q=1")
        recipe.steps[1].isEnabled = false
        XCTAssertEqual(try PasteRecipeEngine.apply(recipe, to: input), "see https://a.com/p?q=1")
        recipe.steps.swapAt(0, 2)
        XCTAssertEqual(PasteRecipeEngine.preview(recipe, input: input).trace.map(\.status), [.changed, .off, .changed])
    }

    func testCleanupStepsFromPurePasteAndPastePal() throws {
        func run(_ op: PasteRecipeOperation, _ text: String) throws -> String {
            try PasteRecipeEngine.apply(PasteRecipeStep(op), to: text)
        }
        XCTAssertEqual(try run(.normalizeQuotes, "“Hi” it’s"), "\"Hi\" it's")
        XCTAssertEqual(try run(.normalizeBullets, "• one\n  ◦ two\n* three"), "- one\n  - two\n- three")
        XCTAssertEqual(try run(.removeFootnotes, "Fact[12] and more¹."), "Fact and more.")
        XCTAssertEqual(try run(.removeMailto, "mailto:a@b.com"), "a@b.com")
        XCTAssertEqual(try run(.removeBlankLines, "a\n\n \nb"), "a\nb")
        XCTAssertEqual(try run(.joinLines, "a\n b \n\nc"), "a b c")
        XCTAssertEqual(try run(.slug, "Héllo, World! 2026"), "hello-world-2026")
        XCTAssertEqual(try run(.minifyJSON, "{ \"b\": 1, \"a\": 2 }"), "{\"a\":2,\"b\":1}")
        XCTAssertEqual(try run(.uniqueLines, "a\nb\na"), "a\nb")
        XCTAssertEqual(try run(.sortLines, "b\nA\nc\n"), "A\nb\nc\n")
        XCTAssertThrowsError(try run(.prettyJSON, "not json"))
    }

    func testFindReplaceIsCappedAndRefusesRunawayPatterns() throws {
        XCTAssertEqual(try PasteRecipeEngine.apply(PasteRecipeStep(.findReplace, find: "a", replace: "b"), to: "aaa"), "bbb")
        XCTAssertEqual(try PasteRecipeEngine.apply(PasteRecipeStep(.findReplace, find: "(\\d+)-(\\d+)", replace: "$2-$1",
                                                                   usesPattern: true), to: "12-34"), "34-12")
        for bad in ["(a+)+$", "(\\w*)*", "(x+){2,}", "(a)\\1"] {
            XCTAssertEqual(PasteRecipeEngine.problem(in: PasteRecipeStep(.findReplace, find: bad, usesPattern: true)),
                           .unsafePattern, bad)
        }
        XCTAssertEqual(PasteRecipeEngine.problem(in: PasteRecipeStep(.findReplace, find: "[", usesPattern: true)), .invalidPattern)
        XCTAssertEqual(PasteRecipeEngine.problem(in: PasteRecipeStep(.findReplace, find: String(repeating: "a", count: 201),
                                                                     usesPattern: true)), .patternTooLong(limit: 200))
        let tooMany = PasteRecipe(name: "Long", steps: Array(repeating: PasteRecipeStep(.trimWhitespace), count: 25))
        XCTAssertEqual(PasteRecipeEngine.problem(in: tooMany), .tooManySteps(limit: 24))
        XCTAssertThrowsError(try PasteRecipeEngine.apply(PasteRecipeStep(.trimWhitespace),
                                                        to: String(repeating: "x", count: 1_000_001)))
    }

    func testAppRuleAppliesOnlyToItsAppAndEndsWithTheRecipe() throws {
        let recipe = PasteRecipe(name: "Clean Code", steps: [PasteRecipeStep(.normalizeQuotes)])
        var library = PasteRecipeLibrary(recipes: [recipe])
        library.setRule(bundleID: "com.apple.Terminal", appName: "Terminal", recipeID: recipe.id)
        XCTAssertEqual(library.autoRecipe(for: "com.apple.Terminal")?.id, recipe.id)
        XCTAssertNil(library.autoRecipe(for: "com.microsoft.VSCode"))
        XCTAssertNil(library.autoRecipe(for: nil))
        library.recipes[0].isEnabled = false
        XCTAssertNil(library.autoRecipe(for: "com.apple.Terminal"), "a turned-off recipe means plain old pasting")
        library.deleteRecipe(recipe.id)
        XCTAssertTrue(library.appRules.isEmpty)
        let data = try JSONEncoder().encode(PasteRecipeLibrary(recipes: [recipe], appRules: [
            PasteRecipeAppRule(bundleID: "com.apple.Terminal", appName: "Terminal", recipeID: recipe.id)]))
        let back = try JSONDecoder().decode(PasteRecipeLibrary.self, from: data)
        XCTAssertEqual(back.recipes, [recipe])
        XCTAssertEqual(back.all.count, 7, "the six built-ins are always there")
    }

    func testAutoRecipeSkipsSecretsImagesAndPasteOnce() {
        let store = PasteRecipeStore(fileURL: nil)
        let recipe = PasteRecipe(name: "Upper", steps: [PasteRecipeStep(.uppercase)])
        var library = PasteRecipeLibrary(recipes: [recipe])
        library.setRule(bundleID: "com.example.editor", appName: "Editor", recipeID: recipe.id)
        store.replaceLibrary(library)
        let text = ClipboardEntry(title: "a", text: "a", kind: .text, items: [])
        XCTAssertEqual(store.autoRewrite(for: "com.example.editor", entries: [text], isSecret: { _ in false }), .recipe(recipe))
        XCTAssertNil(store.autoRewrite(for: "com.example.editor", entries: [text], isSecret: { _ in true }))
        XCTAssertNil(store.autoRewrite(for: "com.example.other", entries: [text], isSecret: { _ in false }))
        let image = ClipboardEntry(title: "img", kind: .image, items: [])
        XCTAssertNil(store.autoRewrite(for: "com.example.editor", entries: [image], isSecret: { _ in false }))
    }

    func testPasteAsWritesTheRecipeAndLeavesTheItemAlone() throws {
        let entry = ClipboardEntry(title: "t", text: "“quoted”", kind: .text, items: [["public.utf8-plain-text": Data("“quoted”".utf8)]])
        let recipe = PasteRecipe(name: "Quotes", steps: [PasteRecipeStep(.normalizeQuotes)])
        let payload = try ClipboardWritePayload.make([entry], recipe: .recipe(recipe), separator: "\n")
        XCTAssertEqual(payload.first?["public.utf8-plain-text"].flatMap { String(data: $0, encoding: .utf8) }, "\"quoted\"")
        XCTAssertEqual(entry.text, "“quoted”")
    }

    // MARK: Clip Notes & Tags (U02)

    func testTagsNormalizeOnceAndCompareWithoutCase() {
        XCTAssertEqual(ClipboardTags.parse(" #Receipt, refund ,, card   receipt "), ["Receipt", "refund", "card receipt"])
        XCTAssertTrue(ClipboardTags.same("#Receipt", "receipt"))
        XCTAssertEqual(ClipboardTags.merge(["Receipt"], adding: ["receipt", "Refund"]), ["Receipt", "Refund"])
        let counts = ClipboardTags.counts([["a", "b"], ["A"], ["c"]])
        XCTAssertEqual(counts.first?.tag, "a")
        XCTAssertEqual(counts.first?.count, 2)
        XCTAssertEqual(ClipboardTags.suggestions(for: "re", from: [("refund", 3), ("card receipt", 1), ("x", 9)]), ["refund", "card receipt"])
        XCTAssertEqual(ClipboardTags.accessibilityLabel(["receipt", "refund"]), "Tags, receipt, refund, 2 items")
    }

    func testOlderArchivesReadWithoutNotesAndNewOnesKeepThem() throws {
        var entry = ClipboardEntry(title: "t", text: "x", items: [])
        let old = try JSONEncoder().encode(entry)
        XCTAssertFalse(String(decoding: old, as: UTF8.self).contains("\"note\""), "nil fields are left out")
        XCTAssertNil(try JSONDecoder().decode(ClipboardEntry.self, from: old).note)
        entry.note = "September card receipt"
        entry.tags = ["receipt"]
        let back = try JSONDecoder().decode(ClipboardEntry.self, from: JSONEncoder().encode(entry))
        XCTAssertEqual(back.note, "September card receipt")
        XCTAssertEqual(back.tags, ["receipt"])
    }

    func testSearchFindsTagsNotesAndExcludes() {
        var receipt = ClipboardEntry(title: "IMG 1", text: "lorem", items: [])
        receipt.tags = ["Receipt", "card receipt"]
        receipt.note = "Refund pending"
        let plain = ClipboardEntry(title: "other", text: "ipsum", items: [])
        func matches(_ query: String, _ entry: ClipboardEntry, hidden: Bool = false) -> Bool {
            ClipboardSearchQuery(query).matches(entry, boards: [], contentHidden: { _ in hidden })
        }
        XCTAssertTrue(matches("tag:receipt", receipt))
        XCTAssertTrue(matches("tag:#RECEIPT", receipt))
        XCTAssertTrue(matches("tag:\"card receipt\"", receipt))
        XCTAssertFalse(matches("tag:receipt", plain))
        XCTAssertTrue(matches("-tag:receipt", plain))
        XCTAssertTrue(matches("note:refund", receipt))
        XCTAssertTrue(matches("has:note", receipt))
        XCTAssertFalse(matches("has:tag", plain))
        XCTAssertTrue(matches("tag:receipt type:text", receipt), "AND with the other operators")
        XCTAssertTrue(matches("pending", receipt), "plain words reach the note last")
        XCTAssertFalse(matches("note:refund", receipt, hidden: true), "a hidden secret's note stays hidden")
        XCTAssertTrue(ClipboardSearchQuery.filterTokens(in: "tag:receipt has:note ").contains("has:note"))
    }

    func testStoreKeepsNotesThroughEditsReloadsAndUndo() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("AOM817Clip-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ClipboardStore(directory: directory)
        await store.ready()
        let id = try XCTUnwrap(store.createTextItem("hello")?.id)
        store.setNote(entryID: id, note: "  why I kept it  ")
        store.setTags(entryID: id, tags: ["#One", "two", "one"])
        store.editText(entryID: id, text: "hello again")
        let edited = store.entries.first { $0.id == id }
        XCTAssertEqual(edited?.note, "why I kept it")
        XCTAssertEqual(edited?.tags, ["One", "two"])
        XCTAssertEqual(edited?.text, "hello again")
        let renamed = store.renameTag("one", to: "first")
        XCTAssertEqual(store.entries.first { $0.id == id }?.tags, ["two", "first"])
        store.restoreTags(renamed)
        XCTAssertEqual(store.entries.first { $0.id == id }?.tags, ["One", "two"])
        let removed = store.removeTag("two")
        XCTAssertEqual(store.entries.first { $0.id == id }?.text, "hello again", "deleting a tag keeps the item")
        store.restoreTags(removed)
        let notes = store.clearNotes([id])
        XCTAssertNil(store.entries.first { $0.id == id }?.note)
        store.restoreNotes(notes)
        await store.flush()
        let reloaded = ClipboardStore(directory: directory)
        await reloaded.ready()
        let back = reloaded.entries.first { $0.id == id }
        XCTAssertEqual(back?.note, "why I kept it", "the note survives the encrypted archive")
        XCTAssertEqual(back?.tags, ["One", "two"])
    }
}
