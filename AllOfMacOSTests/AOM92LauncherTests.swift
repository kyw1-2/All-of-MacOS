import AppKit
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.2 (re-review 06, 07): what the launcher asked the disk and other apps
/// for while someone typed.
@MainActor
final class AOM92LauncherTests: XCTestCase {
    private func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("AOM92Launcher-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock {
            chmod(folder.path, 0o755)
            try? FileManager.default.removeItem(at: folder)
        }
        return folder
    }

    func testAFolderSaysWhyItCantBeSearched() throws {
        let folder = try folder()
        XCTAssertNil(PaletteLauncherData.unavailability(of: folder))
        XCTAssertTrue(try XCTUnwrap(PaletteLauncherData.unavailability(of: folder.appendingPathComponent("gone"))).hasSuffix("isn't there any more"))
        XCTAssertEqual(chmod(folder.path, 0), 0)
        XCTAssertTrue(try XCTUnwrap(PaletteLauncherData.unavailability(of: folder)).contains("isn't allowed to read"))
    }

    func testMenusOfALauncherThatClosedAreNotKeptInPart() async {
        let index = PaletteMenuIndex()
        index.isTrusted = { true }
        index.reader = { _ in
            while !Task.isCancelled { usleep(1_000) }
            return [PaletteMenuNode(title: "File", children: [PaletteMenuNode(title: "New")])]
        }
        let read = Task.detached { index.snapshot(pid: 1, appName: "App", bundleID: nil, version: nil) }
        read.cancel()
        guard case .failure(.unreadable) = await read.value else { return XCTFail("a read that was given up on isn't an answer") }
        XCTAssertNil(index.cached(pid: 1, maxAge: 60))
    }

    func testARowFetchesItsIconWhenItIsDrawn() {
        AOMIconCache.removeAll()
        var row = QuickCommandPalette.PaletteItem(id: "a", title: "Finder", subtitle: "", icon: "app", section: .applications,
                                                  primary: .init(title: "Open") {}, iconPath: "/System/Library/CoreServices/Finder.app")
        XCTAssertNotNil(row.image)
        XCTAssertTrue(row.image === row.image, "from the cache the second time")
        row.iconPath = nil
        XCTAssertNil(row.image)
        XCTAssertEqual(PaletteKillApps.memoryDescription(300 << 20), "300 MB")
        XCTAssertTrue(PaletteKillApps.memoryDescription(3 << 30)?.hasSuffix("GB") == true)
        XCTAssertNil(PaletteKillApps.memoryDescription(0))
    }

    func testACopiedFileOffersItsPreviewWithoutAskingTheDisk() {
        let type = NSPasteboard.PasteboardType.fileURL.rawValue
        let gone = ClipboardEntry(title: "Report.pdf", kind: .file, items: [[type: Data("file:///Volumes/Away/Report.pdf".utf8)]])
        XCTAssertEqual(QuickCommandPalette.previewFile(gone)?.path, "/Volumes/Away/Report.pdf")
        XCTAssertNil(QuickCommandPalette.previewFile(ClipboardEntry(title: "Text", kind: .text, items: [])))
    }

    func testTheCaretIsNotWaitedForLongerThanALimit() async {
        let place = CGRect(x: 10, y: 20, width: 1, height: 16)
        let answered = await AOMAX.caretRect(within: 5) { _, pid in pid == nil ? place : nil }
        XCTAssertEqual(answered, place)
        // 9.3.1: this app answers once the test has its result, not after a
        // time that a busy Mac takes for other things.
        let start = Date(), over = DispatchSemaphore(value: 0)
        let late = await AOMAX.caretRect(within: 0.05, pid: 1) { _, _ in _ = over.wait(timeout: .now() + 8); return place }
        over.signal()
        XCTAssertNil(late)
        XCTAssertLessThan(Date().timeIntervalSince(start), 4)
    }

    /// Re-review 05-6: the known models keep their names, the rest follow, and
    /// a list that says nothing leaves the suggestions.
    func testAProvidersListIsReadFromWhatWasSaved() throws {
        let known = try XCTUnwrap(AOMAIProvider.anthropic.suggestedModels.first)
        let saved = try JSONEncoder().encode([AOMAIModelOption(id: "new-model", title: "New", detail: ""),
                                              AOMAIModelOption(id: known.id, title: "Another Name", detail: "")])
        let models = AOMAIConfig.models(from: saved, for: .anthropic)
        XCTAssertEqual(models.map(\.id), [known.id, "new-model"])
        XCTAssertEqual(models.first?.title, known.title)
        XCTAssertEqual(AOMAIConfig.models(from: Data("[]".utf8), for: .anthropic).map(\.id), AOMAIProvider.anthropic.suggestedModels.map(\.id))
    }

    /// Re-review 06-2: an answer read as it grows is the answer read at once.
    func testAGrowingAnswerReadsTheSame() {
        let answer = """
        # Title
        First words
        and more **bold** ones.

        - one
        - two
          goes on
        1. first

        > quoted
        > twice

        ```swift
        let a = 1

        let b = 2
        ```
        | a | b |
        |---|---|
        | 한글 | 2 |
        ---

           \u{20}
        Last line, still coming
        """
        let bytes = Array(answer.utf8)
        for step in [1, 7, 40] {
            let reader = AOMMarkdownReader()
            for end in stride(from: 0, through: bytes.count + step - 1, by: step) {
                // A letter cut in half never reaches the screen.
                guard let part = String(bytes: bytes.prefix(end), encoding: .utf8) else { continue }
                XCTAssertEqual(reader.blocks(of: part), AOMMarkdown.parse(part), "\(step) bytes at a time, after \(end)")
            }
            XCTAssertEqual(reader.blocks(of: "Another answer\n\nwith two parts"), [.paragraph("Another answer"), .paragraph("with two parts")])
        }
    }

    /// Re-review 06-12: folders that didn't change aren't read again, and an
    /// app that was added in one, or one level down, is found.
    func testTheInstalledAppsAreReadAgainOnlyWhenAFolderChanged() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("AOMApps-\(UUID().uuidString)")
        let vendor = folder.appendingPathComponent("Vendor")
        func add(_ url: URL) throws { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
        try add(vendor.appendingPathComponent("Inner.app"))
        try add(folder.appendingPathComponent("Top.app"))
        let saved = PaletteApplications.scanner
        defer {
            PaletteApplications.scanner = saved
            PaletteApplications.reset()
            try? FileManager.default.removeItem(at: folder)
        }
        func idle() async throws {
            for _ in 0..<600 where PaletteApplications.isRefreshing { try await Task.sleep(for: .milliseconds(50)) }
            XCTAssertFalse(PaletteApplications.isRefreshing)
        }
        try await idle()
        PaletteApplications.scanner = { PaletteApplications.read([folder]) }
        PaletteApplications.reset()
        PaletteApplications.refresh()
        try await idle()
        XCTAssertEqual(PaletteApplications.all().map(\.name), ["Inner", "Top"])

        let scans = PaletteApplications.scans
        PaletteApplications.refresh()
        try await idle()
        XCTAssertEqual(PaletteApplications.scans, scans, "nothing changed: nothing is read")
        XCTAssertEqual(PaletteApplications.all().map(\.name), ["Inner", "Top"])

        try add(vendor.appendingPathComponent("New.app"))
        PaletteApplications.refresh()
        try await idle()
        XCTAssertEqual(PaletteApplications.all().map(\.name), ["Inner", "New", "Top"])
    }

    /// Re-review 06-15: approval is looked at with the scripts, not per letter.
    func testApprovedScriptsAreTheOnesThatHaventChanged() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("AOMScripts-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for name in ["one", "two"] {
            try "#!/bin/bash\n# @raycast.schemaVersion 1\n# @raycast.title \(name)\n# @raycast.mode silent\necho \(name)\n"
                .write(to: folder.appendingPathComponent("\(name).sh"), atomically: true, encoding: .utf8)
        }
        let suite = "AOMScripts-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let scripts = PaletteScripts.scan(folder)
        XCTAssertEqual(scripts.count, 2)
        XCTAssertEqual(PaletteScripts.approved(scripts, defaults: defaults), [])
        for script in scripts { PaletteScripts.trust(script, defaults: defaults) }
        XCTAssertEqual(PaletteScripts.approved(scripts, defaults: defaults), Set(scripts.map(\.id)))
        try "#!/bin/bash\n# @raycast.title one\nrm -rf nothing\n".write(to: scripts[0].url, atomically: true, encoding: .utf8)
        XCTAssertEqual(PaletteScripts.approved(scripts, defaults: defaults), [scripts[1].id], "an edited one asks again")
    }

    /// Re-review 06-4: a search in a big folder makes few rows, the best
    /// first, and says how many it found.
    func testASearchInAFolderKeepsTheBestNames() {
        func hit(_ name: String) -> PaletteFileHit {
            PaletteFileHit(url: URL(fileURLWithPath: "/tmp/" + name, isDirectory: false), date: nil, isFolder: false)
        }
        let photos = (1...3_000).map { hit("IMG_\($0).heic") }
        let items = photos + [hit("Old img.png"), hit("img.txt"), hit("Images"), hit("In My Garden.md"), hit("notes.md")]
        let found = PaletteLauncherData.folderMatches(items, query: "img", limit: 50)
        XCTAssertEqual(found.hits.count, 50)
        XCTAssertEqual(found.total, 3_004, "the photos, two with the word in the name and two with its letters")
        XCTAssertEqual(found.hits.prefix(2).map(\.name), ["img.txt", "IMG_1.heic"])
        XCTAssertEqual(PaletteLauncherData.folderMatches(items, query: "in gard").hits.map(\.name), ["In My Garden.md"])
        XCTAssertEqual(PaletteLauncherData.folderMatches(items, query: "  ", limit: 3).hits.count, 3)
    }

    /// Re-review 06-25: texts that name no meeting service aren't searched for
    /// links; those that do still are, with or without "https://" (macOS
    /// finds no link in "Zoom.US/j/42": its ending is in capitals).
    func testAMeetingLinkIsFoundInWhateverCase() {
        for text in ["Join at Zoom.us/j/42", "Join at zoom.us/j/42", "https://ZOOM.US/j/42"] {
            XCTAssertEqual(PaletteSchedule.meetingLink(in: ["Room 301", text])?.host?.lowercased(), "zoom.us", text)
        }
        XCTAssertNil(PaletteSchedule.meetingLink(in: ["See https://example.com/agenda", "zoom.us.example.com"]))
        XCTAssertNil(PaletteSchedule.meetingLink(in: [nil, ""]))
    }

    /// Re-review 06-23: a list in which nothing happened stays the same list.
    func testProcessesKeepTheirPlacesWhileNothingHappens() {
        func entry(_ pid: pid_t, _ megabytes: UInt64) -> PaletteProcesses.Entry {
            .init(pid: pid, name: "p\(pid)", path: nil, started: 1, kind: .process, owner: nil, bundleID: nil,
                  memory: megabytes << 20, isProtected: false)
        }
        let shown = [entry(1, 400), entry(2, 101), entry(3, 100), entry(4, 9)]
        XCTAssertEqual(PaletteProcesses.steadied(PaletteProcesses.ordered([entry(1, 412), entry(2, 100), entry(3, 102), entry(4, 10)]),
                                                 shown: shown), shown)
        let grown = PaletteProcesses.steadied([entry(1, 400), entry(2, 100), entry(3, 180), entry(4, 9)], shown: shown)
        XCTAssertEqual(grown.map(\.pid), [1, 3, 2, 4], "one that grew moves up")
        XCTAssertEqual(PaletteProcesses.steadied([entry(2, 101)], shown: shown).map(\.pid), [2], "one that ended goes")
    }

    /// Re-review 06-22: the tables of folded letters say what folding says.
    func testAccentsFoldTheSameFromTheTables() {
        for text in ["Café Ångström", "Žižkov", "ΑΒΓ άλφα", "Ёлка Москва", "ガイド がくせい", "Ünïcödé — naïve", "e\u{301}te\u{301}"] {
            let plain = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            XCTAssertEqual(PaletteFuzzy.Candidate(text).scalars, plain.unicodeScalars.map(\.value), text)
        }
        XCTAssertNotNil(PaletteFuzzy.score("cafe", "Le Café"))
        XCTAssertNotNil(PaletteFuzzy.score("МОСКВА", "москва"))
        XCTAssertNotNil(PaletteFuzzy.score("한글", "한글 문서"))
    }

    /// Re-review 06-26: menus past their ten minutes aren't kept.
    func testMenusReadLongAgoAreLetGo() {
        let index = PaletteMenuIndex()
        var now = Date()
        index.now = { now }
        index.isTrusted = { true }
        index.reader = { _ in [PaletteMenuNode(title: "File", children: [PaletteMenuNode(title: "New")])] }
        for pid in [pid_t(1), 2] {
            guard case .success = index.snapshot(pid: pid, appName: "App", bundleID: nil, version: nil) else { return XCTFail("not read") }
        }
        now.addTimeInterval(PaletteMenuIndex.sheetLifetime - 1)
        XCTAssertNotNil(index.cached(pid: 1, maxAge: .infinity))
        index.invalidate(pid: 2)
        XCTAssertNil(index.cached(pid: 2, maxAge: .infinity), "the app quit")
        now.addTimeInterval(2)
        XCTAssertNil(index.cached(pid: 1, maxAge: .infinity))
    }

    /// Re-review 06-20: the table of cities finds what the list of zones did.
    func testEveryZoneIsFoundByItsCity() {
        for identifier in ["Asia/Seoul", "America/Argentina/Buenos_Aires", "Europe/London", "Pacific/Auckland"] {
            let city = identifier.split(separator: "/").last!.replacingOccurrences(of: "_", with: " ")
            XCTAssertEqual(AOMWorldClock.zone(named: city)?.identifier, identifier)
        }
        XCTAssertEqual(AOMWorldClock.zone(named: "argentina/buenos aires")?.identifier, "America/Argentina/Buenos_Aires")
        XCTAssertNil(AOMWorldClock.zone(named: "seou"))
        XCTAssertNil(AOMWorldClock.zone(named: "asia"))
    }

    private func row(_ id: String, _ title: String, _ subtitle: String = "", keywords: String = "", aliases: [String] = [],
                     section: QuickCommandPalette.Section = .commands) -> QuickCommandPalette.PaletteItem {
        var item = QuickCommandPalette.PaletteItem(id: id, title: title, subtitle: subtitle, icon: "app", section: section,
                                                   primary: .init(title: "Open") {})
        item.keywords = keywords
        item.aliases = aliases
        return item
    }

    /// Re-review 07-5: the commands and pages are made once, not per letter.
    func testFixedRowsAreMadeOnceUntilASourceChanges() {
        let cache = PaletteResultsCache()
        var made: [String] = []
        func rows(_ part: String, generation: Int = 0, searching: Bool = true, minute: Int = 0) {
            _ = cache.fixed(part, for: .init(refresh: 0, generation: generation, isSearching: searching, minute: minute)) {
                made.append(part)
                return []
            }
        }
        rows("commands"); rows("places"); rows("commands"); rows("places")
        XCTAssertEqual(made, ["commands", "places"])
        rows("commands", generation: 1)
        XCTAssertEqual(made.count, 3, "a source changed")
        rows("places", generation: 1)
        XCTAssertEqual(made.count, 4, "the other part is as old")
        rows("commands", generation: 1, minute: 1)
        rows("commands", generation: 1, searching: false, minute: 1)
        XCTAssertEqual(made.count, 6)
    }

    /// The words kept with a row find what comparing them each time did.
    func testKeptWordsAreComparedLikeTheTextItself() {
        let search = QuickCommandPalette.PaletteSearch.self
        let mixer = row("mixer", "Floating Mixer", "Per-app Volume and mute", keywords: "audio 볼륨 믹서", aliases: ["Sound Mix"])
        XCTAssertEqual(search.rank(of: mixer, matching: "FLOAT"), 0)
        XCTAssertEqual(search.rank(of: mixer, matching: "sound mix"), 0)
        XCTAssertEqual(search.rank(of: mixer, matching: "sou"), 2)
        XCTAssertEqual(search.rank(of: mixer, matching: "mixer"), 1)
        XCTAssertEqual(search.rank(of: mixer, matching: "volume"), 2)
        XCTAssertEqual(search.rank(of: mixer, matching: "믹서  floating"), 2, "each word somewhere")
        XCTAssertNil(search.rank(of: mixer, matching: "믹서 영상"))
        XCTAssertEqual(search.rank(of: mixer, matching: "command"), 3)
        XCTAssertNil(search.rank(of: mixer, matching: "command", matchingSection: false))
        let file = row("file", "보고서".decomposedStringWithCanonicalMapping)
        XCTAssertEqual(search.rank(of: file, matching: "보고"), 0, "a file name comes with its letters apart")
        XCTAssertEqual(search.rank(of: file, matching: "고서"), 1)
        XCTAssertEqual(search.rank(of: row("cafe", "Café Notes"), matching: "CAFÉ"), 0)
        var renamed = mixer
        renamed.keywords = "loudness"
        XCTAssertEqual(search.rank(of: renamed, matching: "loudness"), 2)
        XCTAssertNil(search.rank(of: mixer, matching: "loudness"), "the copy's words are its own")
    }

    func testASnippetIsReadFromItsAutomation() throws {
        let signature = PaletteSnippets.trigger(abbreviation: ";sig", text: "Best,\nKim")
        let address = PaletteSnippets.trigger(abbreviation: ";addr", text: "{arg:Street} {cursor}, Seoul", placeholders: true)
        let drawing = Trigger(name: "Up", input: .drawingPattern("Up"))
        XCTAssertNil(PaletteSnippets.Snippet(drawing))
        let all = PaletteSnippets.snippets(in: [signature, drawing, address])
        XCTAssertEqual(all.map(\.abbreviation), [";addr", ";sig"])
        XCTAssertEqual(all.last, PaletteSnippets.Snippet(signature))
        XCTAssertEqual(all.last?.name, "Best,")
        let street = try XCTUnwrap(all.first)
        XCTAssertEqual(PaletteSnippets.preview(street).text, "‹Street› ▏, Seoul")
        XCTAssertEqual(PaletteSnippets.preview(street, arguments: ["Street": "Main"]).text, "Main ▏, Seoul")
        XCTAssertNotNil(PaletteSnippets.preview(text: "{nothing}", syntax: SnippetTemplate.currentSyntax).problem)
        XCTAssertEqual(PaletteSnippets.preview(text: "{nothing}", syntax: nil).text, "{nothing}")
    }

    func testTheClipboardIsReadAgainAfterTheNextCopy() {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let cache = PaletteResultsCache()
        func copy(_ text: String) -> String? {
            board.clearContents()
            board.setString(text, forType: .string)
            return cache.copiedText(on: board)
        }
        XCTAssertEqual(copy("  hello\n"), "hello")
        XCTAssertEqual(cache.copiedText(on: board), "hello")
        XCTAssertNil(copy(" \n "))
        XCTAssertNil(copy("password%3Dabcdef"), "a password is not offered as a snippet")
        XCTAssertEqual(copy("second"), "second")
    }

    /// 07-32: a check mark says "chosen", whatever the word at the row's end.
    func testARowIsChosenByItsMarkNotItsWord() {
        typealias Item = QuickCommandPalette.PaletteItem
        func row(_ accessory: String?) -> Item {
            Item(id: "r", title: "Row", subtitle: "", icon: "circle", section: .commands,
                 primary: .init(title: "Use") {}, accessory: accessory)
        }
        XCTAssertFalse(row("Current").isChosen, "a folder of that name")
        XCTAssertFalse(row(nil).chosen(false).isChosen)
        XCTAssertNil(row(nil).chosen(false).accessory)
        XCTAssertTrue(row(nil).chosen(true).isChosen)
        XCTAssertEqual(row(nil).chosen(true).accessory, "Current")
        XCTAssertEqual(row(nil).chosen(true, as: "In Use").accessory, "In Use")
    }

    /// 07-14: a clip's row is made once while someone types.
    func testClipRowsAreKeptWhileTyping() {
        typealias Item = QuickCommandPalette.PaletteItem
        let cache = PaletteResultsCache()
        let clips = (0..<4).map { ClipboardEntry(title: "Clip \($0)", items: []) }
        func key(_ revision: Int = 1, minute: Int = 5, title: String = "Copy") -> PaletteResultsCache.ClipKey {
            .init(revision: revision, concealsSecrets: true, minute: minute, pasteTitle: title, target: nil)
        }
        var made: [String] = []
        func rows(_ entries: [ClipboardEntry], _ key: PaletteResultsCache.ClipKey) -> [String] {
            cache.rows(for: entries, key: key) { entry in
                made.append(entry.title)
                return Item(id: entry.title, title: entry.title, subtitle: "", icon: "doc", section: .clipboard, primary: .init(title: "Copy") {})
            }.map(\.id)
        }
        XCTAssertEqual(rows(clips, key()), clips.map(\.title))
        XCTAssertEqual(rows([clips[3], clips[1]], key()), ["Clip 3", "Clip 1"], "in the order asked")
        XCTAssertEqual(made.count, 4)
        for changed in [key(2), key(2, minute: 6), key(2, minute: 6, title: "Paste to Notes")] {
            made = []
            _ = rows([clips[0]], changed)
            XCTAssertEqual(made, ["Clip 0"])
        }
    }

    // MARK: 14-11: modules that are off

    func testARowsModuleIsToldFromItsMark() {
        let owners: [String: AOMModuleSwitch] = [
            "rules.run.1": .folderRules, "ruleitem.1": .folderRules, "go.\(AOMMainTab.folderRules.rawValue)": .folderRules,
            "files.tool.zip": .files, "go.\(AOMMainTab.files.rawValue)": .files,
            "go.\(AOMMainTab.textActions.rawValue)": .textActions, "focus.start": .focus, "go.\(AOMMainTab.focus.rawValue)": .focus
        ]
        for (id, module) in owners { XCTAssertEqual(AOMModuleSwitch.owner(ofPaletteItem: id), module, id) }
        for id in ["", "go", "go.\(AOMMainTab.home.rawValue)", "ruler", "files.recent.1", "focus", "app.com.apple.finder", "글"] {
            XCTAssertNil(AOMModuleSwitch.owner(ofPaletteItem: id), id)
        }
    }
}
