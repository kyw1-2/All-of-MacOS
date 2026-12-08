import AppKit
import PDFKit
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 7.40.1: a server delete runs only where it was asked, an erased time
/// record can't move back in from the old folder, a hidden secret isn't
/// found by a search by meaning, a recording is never thrown away by one
/// click, the menu bar layout finds an icon by its app, PDF Compare never
/// shows a blank side, and Headphone EQ says whether its curve is in use.
@MainActor
final class AOM7401Tests: XCTestCase {
    private func source(_ path: String) throws -> String {
        try String(contentsOf: AOMSourceTree.repository.appendingPathComponent(path), encoding: .utf8)
    }

    private func view(_ path: String) throws -> String { try source("AllOfMacOS/Views/\(path)") }

    // MARK: Remote Files — the place is pinned with the question

    func testARemoteActionRunsOnlyWhereItsRowWasListed() {
        let a = RemoteConnection(name: "A", kind: .webdav, address: "https://a.invalid")
        let b = RemoteConnection(name: "B", kind: .webdav, address: "https://b.invalid")
        let item = RemoteItem(path: "/docs/report.pdf", name: "report.pdf", isFolder: false, size: 1)
        let here = RemoteFilesModel.Location(connection: a, folder: "/docs")
        func acts(current: RemoteFilesModel.Location?, listed: RemoteFilesModel.Location?, items: [RemoteItem] = [item]) -> Bool {
            RemoteFilesModel.acts(on: item, pinned: here, current: current, listed: listed, items: items)
        }
        XCTAssertTrue(acts(current: here, listed: here))
        let otherServer = RemoteFilesModel.Location(connection: b, folder: "/docs")
        XCTAssertFalse(acts(current: otherServer, listed: here), "switched servers: the old row's path is not deleted on the new one")
        XCTAssertFalse(acts(current: otherServer, listed: otherServer), "the same path on another server is another file")
        XCTAssertFalse(acts(current: here, listed: nil), "nothing listed yet for the place on screen")
        XCTAssertFalse(acts(current: RemoteFilesModel.Location(connection: a, folder: "/"), listed: here), "another folder")
        var edited = a
        edited.address = "https://elsewhere.invalid"
        XCTAssertFalse(acts(current: RemoteFilesModel.Location(connection: edited, folder: "/docs"), listed: here),
                       "a connection edited since is another place")
        XCTAssertFalse(acts(current: here, listed: here, items: []), "a refresh without the row")
    }

    func testRemoteFilesNeverActsThroughTheSelectedServer() throws {
        let remote = try view("Files/RemoteFilesView.swift")
        XCTAssertFalse(remote.contains("self.client()"), "every action names the connection it was asked on")
        XCTAssertTrue(remote.contains("try await RemoteClients.make(pinned.location.connection).delete(pinned.item.path)"))
        XCTAssertTrue(remote.contains("@Published var selected: RemoteConnection.ID? {\n        didSet { if selected != oldValue { items = []; listedLocation = nil }"),
                      "switching servers empties the list at once")
        XCTAssertTrue(remote.contains(".onChange(of: model.location) { _, _ in pendingDelete = nil }"),
                      "an open question is withdrawn when the place changes")
    }

    // MARK: Time Tracking — Erase reaches the old folder

    func testErasedTimeRecordsDontMoveBackOnTheNextLaunch() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let oldRoot = root.appendingPathComponent("All of MacOS")
        let legacy = oldRoot.appendingPathComponent("TimeTracking")
        let current = root.appendingPathComponent("AllOfMacOS/TimeTracking")
        try fm.createDirectory(at: legacy, withIntermediateDirectories: true)
        try fm.createDirectory(at: current, withIntermediateDirectories: true)
        let sibling = oldRoot.appendingPathComponent("keep.txt")
        try Data([1]).write(to: sibling)
        let day = "2026-12-04.json"
        try Data([2]).write(to: legacy.appendingPathComponent(day))
        try Data([3]).write(to: current.appendingPathComponent(day))
        // The collision stays in the old folder, as 7.40's migration leaves it.
        TimeTracker.migrateLegacyFolder(from: legacy, to: current)
        XCTAssertTrue(fm.fileExists(atPath: legacy.appendingPathComponent(day).path))

        XCTAssertNil(TimeTracker.erase(current, legacy: legacy))
        XCTAssertFalse(fm.fileExists(atPath: current.path))
        XCTAssertFalse(fm.fileExists(atPath: legacy.path), "an emptied old folder goes")
        XCTAssertEqual(try Data(contentsOf: sibling), Data([1]), "other things in the old folder stay")

        // The next launch: the migration runs again and finds nothing to bring back.
        TimeTracker.migrateLegacyFolder(from: legacy, to: current)
        let days = (try? fm.contentsOfDirectory(atPath: current.path)) ?? []
        XCTAssertTrue(days.filter(TimeTracker.isDayRecord).isEmpty, "an erased day came back: \(days)")
    }

    func testEraseKeepsWhatIsntADayRecord() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let legacy = root.appendingPathComponent("All of MacOS/TimeTracking")
        try fm.createDirectory(at: legacy, withIntermediateDirectories: true)
        try Data([1]).write(to: legacy.appendingPathComponent("2026-11-30.json"))
        try Data([2]).write(to: legacy.appendingPathComponent("notes.txt"))
        XCTAssertNil(TimeTracker.erase(root.appendingPathComponent("missing"), legacy: legacy), "a missing folder is not a failure")
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: legacy.path), ["notes.txt"])
        XCTAssertTrue(TimeTracker.isDayRecord("2026-12-04.json"))
        XCTAssertTrue(TimeTracker.isDayRecord("2026-12-04.json.sb-1a2b"), "an atomic writer's leftover")
        XCTAssertFalse(TimeTracker.isDayRecord("notes.txt"))
        XCTAssertFalse(TimeTracker.isDayRecord("projects.json"))
    }

    func testPruningRemovesOnlyOldDays() throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: folder) }
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        for name in ["2026-01-01.json", "2026-11-30.json", "projects.json"] {
            try Data([0]).write(to: folder.appendingPathComponent(name))
        }
        TimeTracker.prune(folder, before: "2026-06-01")
        XCTAssertEqual(Set(try fm.contentsOfDirectory(atPath: folder.path)), ["2026-11-30.json", "projects.json"])
    }

    // MARK: Clipboard — a hidden secret, by meaning too

    private func secretEntry() -> ClipboardEntry {
        ClipboardEntry(title: "Deploy token", text: "deploy token ghp_" + String(repeating: "a1", count: 12), items: [])
    }

    func testAHiddenSecretDoesntMatchByItsWords() {
        let secret = secretEntry()
        XCTAssertTrue(ClipboardMeaningIndex.matchesWords(secret, "deploy", hidden: { _ in false }))
        XCTAssertFalse(ClipboardMeaningIndex.matchesWords(secret, "deploy", hidden: { _ in true }))
        var asked = 0
        XCTAssertFalse(ClipboardMeaningIndex.matchesWords(secret, "invoice", hidden: { _ in asked += 1; return true }))
        XCTAssertEqual(asked, 0, "hidden is asked only when the words are there")
    }

    func testASearchByMeaningLeavesAHiddenSecretOut() throws {
        let secret = secretEntry()
        let plain = ClipboardEntry(title: "Deploy notes", text: "deploy notes for the friday release", items: [])
        let ranked = try XCTUnwrap(ClipboardMeaningIndex.shared.rank("deploy", in: [secret, plain], hidden: { $0.id == secret.id }))
        XCTAssertFalse(ranked.contains { $0.id == secret.id }, "found by the words-only branch before 7.40.1")
        // Where the system has the sentence model, the same secret shown is found by its words.
        let open = try XCTUnwrap(ClipboardMeaningIndex.shared.rank("deploy", in: [secret, plain], hidden: { _ in false }))
        if open.contains(where: { $0.id == plain.id }) {
            XCTAssertTrue(open.contains { $0.id == secret.id })
        }
    }

    func testHidingARevealedSecretInvalidatesTheCurrentSearch() async throws {
        let preferences = ClipboardPreferences.shared
        let previous = preferences.concealSecrets
        preferences.concealSecrets = true
        defer { preferences.concealSecrets = previous }

        let store = ClipboardStore()
        await store.ready()
        let sample = try XCTUnwrap(secretEntry().text)
        let secret = try XCTUnwrap(store.createTextItem(sample))
        XCTAssertEqual(ClipboardItemClassifier.classify(secret), .secret)
        let state = ClipboardPanelState()
        state.query = "deploy"
        state.revealedSecrets.insert(secret.id)

        func results() async throws -> [ClipboardEntry] {
            let deadline = ContinuousClock.now + .seconds(5)
            while true {
                let entries = state.displayedResults(in: store)
                if !state.isSearchPending { return entries }
                if ContinuousClock.now >= deadline { throw POSIXError(.ETIMEDOUT) }
                try await Task.sleep(for: .milliseconds(20))
            }
        }

        let revealed = try await results()
        XCTAssertTrue(revealed.contains { $0.id == secret.id })
        state.revealedSecrets.remove(secret.id)
        let hidden = try await results()
        XCTAssertFalse(hidden.contains { $0.id == secret.id })
    }

    func testBothSearchesShareTheHiddenRuleAndMeaningIsOffTheMainThread() throws {
        let state = try view("ClipboardPanelState.swift")
        XCTAssertTrue(state.contains("ClipboardMeaningIndex.shared.rank(meaning, in: scope, hidden: hidden)"))
        XCTAssertTrue(state.contains("search.matches(entry, boards: boards, contentHidden: hidden)"))
        let meaning = try XCTUnwrap(state.range(of: "if let meaning = Self.meaningQuery(query) {"))
        let detached = try XCTUnwrap(state.range(of: "searchTask = Task.detached", range: meaning.upperBound..<state.endIndex))
        let rank = try XCTUnwrap(state.range(of: "ClipboardMeaningIndex.shared.rank(", range: meaning.upperBound..<state.endIndex))
        XCTAssertLessThan(detached.lowerBound, rank.lowerBound, "ranked in the background task")
        let studio = try view("ClipboardStudioView.swift")
        XCTAssertTrue(studio.contains("ToolbarItem(placement: .primaryAction) { meaningSwitch }"), "the library has the switch too")
        XCTAssertTrue(studio.contains("ClipboardPanelState.togglingMeaning(search.query)"))
    }

    // MARK: Recording — Discard asks

    func testAHiddenSecretIsNamedByTheLockLabelInToastsAndActivity() throws {
        let home = try view("HomeDashboardView.swift")
        XCTAssertTrue(home.contains("Copied “\\(ClipboardSecretDisplay.title(entry).prefix(48))”"))
        XCTAssertFalse(home.contains("entry.title.prefix("), "Workspace's activity and toast showed the start of a hidden secret")
        let studio = try view("ClipboardStudioView.swift")
        XCTAssertFalse(studio.contains("entry.title.prefix("), "Clipboard's toasts showed the start of a hidden secret")
        let compare = try view("Launcher/QuickCommandPalette+Tools712.swift")
        XCTAssertFalse(compare.contains("first.title.prefix("))
        let panel = try view("MenuBar/AOMMenuBarPanelSupport.swift")
        XCTAssertTrue(panel.contains(".lazy.filter({ !ClipboardSecretDisplay.conceals($0) }).prefix(4)"),
                      "hidden secrets are dropped before the panel takes its four clips")
    }

    func testDiscardingARecordingTakesASecondYes() throws {
        let capture = try view("CaptureStudioView.swift")
        XCTAssertTrue(capture.contains("Button(\"Discard…\", role: .destructive) { confirmingDiscard = true }"))
        XCTAssertTrue(capture.contains(".confirmationDialog(\"Discard this recording?\""))
        XCTAssertTrue(capture.contains("Button(\"Keep Recording\", role: .cancel) {}"))
        let bar = try view("Recording/ScreenRecordingService+Views.swift")
        let second = try XCTUnwrap(bar.range(of: "if confirmingDiscard {"))
        let cancel = try XCTUnwrap(bar.range(of: "service.cancelRecording()"))
        XCTAssertLessThan(second.lowerBound, cancel.lowerBound, "the bar's ✕ discards only on the second click")
        XCTAssertEqual(bar.components(separatedBy: "cancelRecording()").count, 2, "one way to discard from the bar")
    }

    // MARK: Menu bar layout — find an icon by its app

    private func icon(_ ordinal: Int, owner: String, title: String, x: CGFloat) -> MenuBarLayoutItem {
        MenuBarLayoutItem(item: AOMMenuShelfItem(pid: 7401, ownerBundleID: "test.aom7401.\(ordinal)", ownerName: owner, title: title,
                                                 axIdentifier: "", ordinal: ordinal, siblings: 1,
                                                 frame: CGRect(x: x, y: 0, width: 24, height: 24)),
                          section: .shown)
    }

    func testTheLayoutFindsAnIconByItsAppOrName() {
        let gmail = icon(0, owner: "Gmail Notifier", title: "Gmail", x: 10)
        let mail = icon(1, owner: "Mail Helper", title: "Inbox", x: 50)
        let vpn = icon(2, owner: "Tunnelblick", title: "VPN", x: 90)
        let cafe = icon(3, owner: "Café Timer", title: "Timer", x: 130)
        let lanes = MenuBarLayoutPolicy.lanes([gmail, mail, vpn, cafe])
        XCTAssertEqual(MenuBarMapCursor.matches("tunnel", in: lanes).map(\.id), [vpn.id], "by the app's name")
        XCTAssertEqual(MenuBarMapCursor.matches("VPN", in: lanes).map(\.id), [vpn.id], "by the icon's name, any case")
        XCTAssertEqual(MenuBarMapCursor.matches("cafe", in: lanes).map(\.id), [cafe.id], "accents ignored")
        XCTAssertEqual(MenuBarMapCursor.matches("mail", in: lanes).map(\.id), [mail.id, gmail.id],
                       "names that start with the text first, then the bar's order")
        XCTAssertEqual(MenuBarMapCursor.matches("mail inbox", in: lanes).map(\.id), [mail.id], "every word")
        XCTAssertTrue(MenuBarMapCursor.matches("   ", in: lanes).isEmpty)
        XCTAssertTrue(MenuBarMapCursor.matches("dropbox", in: lanes).isEmpty)
    }

    func testTheFinderSelectsTheIconAndHandsTheKeyboardToTheMap() throws {
        let editor = try view("MenuBar/MenuBarLayoutEditor.swift")
        XCTAssertTrue(editor.contains("TextField(\"Find an icon by app or name\", text: $findText)"))
        XCTAssertTrue(editor.contains(".onSubmit { if let first = found.first { jump(to: first) } }"), "Return takes the first match")
        XCTAssertTrue(editor.contains("selectedID = entry.id\n        findText = \"\"\n        returnToMap(entry.id)"))
    }

    // MARK: PDF Compare — no blank side

    func testAPDFSideSaysWhyItHasNothingToShow() {
        let url = URL(fileURLWithPath: "/tmp/Empty.pdf")
        let empty = PDFCompareModel.checked(PDFCompareModel.Pane(url: url, document: PDFDocument()))
        XCTAssertNil(empty.document)
        XCTAssertEqual(empty.problem, "“Empty.pdf” has no pages to compare.")

        let unopened = PDFCompareModel.checked(PDFCompareModel.Pane(url: url, document: nil, locked: true))
        XCTAssertFalse(unopened.locked, "no password field for a document that isn't there")
        XCTAssertEqual(unopened.problem, PDFTools.Failure.unreadable("Empty.pdf").localizedDescription)

        let failed = PDFCompareModel.checked(PDFCompareModel.Pane(url: url, document: PDFDocument(), locked: true, problem: "Broken"))
        XCTAssertNil(failed.document)
        XCTAssertFalse(failed.locked)
        XCTAssertEqual(failed.problem, "Broken")

        let waiting = PDFCompareModel.checked(PDFCompareModel.Pane())
        XCTAssertNil(waiting.problem, "an empty side still invites a file")

        let document = PDFDocument()
        document.insert(PDFPage(), at: 0)
        let readable = PDFCompareModel.checked(PDFCompareModel.Pane(url: url, document: document))
        XCTAssertNil(readable.problem)
        XCTAssertEqual(readable.document?.pageCount, 1)
    }

    // MARK: Headphone EQ — whether the curve is in use

    func testHeadphoneEQSaysWhetherTheCurveIsInUse() {
        XCTAssertEqual(HeadphoneEQCard.appliedStatus(curve: "Harman", output: "AirPods Pro", playing: true),
                       "“Harman” is in use — AirPods Pro is playing now")
        XCTAssertEqual(HeadphoneEQCard.appliedStatus(curve: "Harman", output: "AirPods Pro", playing: false),
                       "“Harman” switches in when AirPods Pro plays")
        XCTAssertEqual(HeadphoneEQCard.appliedStatus(curve: "", output: "AirPods Pro", playing: true),
                       "No curve in use — AirPods Pro is playing now")
        XCTAssertEqual(HeadphoneEQCard.appliedStatus(curve: "", output: "AirPods Pro", playing: false),
                       "No curve for AirPods Pro")
    }

    // MARK: Menu bar weather and the release

    func testCombinedWeatherIsNeverDrawnDisabled() throws {
        let delegate = try source("AllOfMacOS/App/AppDelegate.swift")
        let update = try XCTUnwrap(delegate.range(of: "private func updateStatusIcon() {"))
        let flag = try XCTUnwrap(delegate.range(of: "button.appearsDisabled = false", range: update.upperBound..<delegate.endIndex))
        let end = try XCTUnwrap(delegate.range(of: "\n    }\n", range: update.upperBound..<delegate.endIndex))
        XCTAssertLessThan(flag.lowerBound, end.lowerBound, "set in updateStatusIcon itself")
    }

    func testTheVersionHasAHigherBuildAndAChangelogEntry() throws {
        let data = try Data(contentsOf: AOMSourceTree.repository.appendingPathComponent("AllOfMacOS/App/Info.plist"))
        let info = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        let version = try XCTUnwrap(info["CFBundleShortVersionString"] as? String)
        let build = try XCTUnwrap(Int(info["CFBundleVersion"] as? String ?? ""))
        XCTAssertGreaterThan(build, 2_026_120_501, "7.40.0 was published as 2026120501")
        let changelog = try source("CHANGELOG.md")
        XCTAssertTrue(changelog.hasPrefix("## [\(version)]"), "the newest entry is the version being built")
    }
}
