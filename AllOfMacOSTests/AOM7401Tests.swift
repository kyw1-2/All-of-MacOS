import AppKit
import PDFKit
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 7.40.1: a server delete runs only where it was asked, an erased time
/// record can't move back in from the old folder, a recording is never
/// thrown away by one click, the menu bar layout finds an icon by its app,
/// PDF Compare never shows a blank side, and Headphone EQ says whether its
/// curve is in use.
@MainActor
final class AOM7401Tests: XCTestCase {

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

    // MARK: Time Tracking — pruning

    func testPruningCannotDeleteFoldersOrFollowALinkedTimeDirectory() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let folder = root.appendingPathComponent("records")
        let directory = folder.appendingPathComponent("2026-01-01.json")
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let link = root.appendingPathComponent("alias")
        try fm.createSymbolicLink(at: link, withDestinationURL: folder)
        let other = folder.appendingPathComponent("2026-01-02.json.notes.json")
        let child = directory.appendingPathComponent("keep")
        let old = folder.appendingPathComponent("2026-01-03.json")
        for file in [child, other, old] { try Data([1]).write(to: file) }
        TimeTracker.prune(link, before: "2026-06-01")
        XCTAssertTrue(fm.fileExists(atPath: old.path))
        TimeTracker.prune(folder, before: "2026-06-01")
        XCTAssertFalse(fm.fileExists(atPath: old.path))
        for file in [child, other] { XCTAssertEqual(try Data(contentsOf: file), Data([1])) }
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

    // MARK: Clipboard — a copy that looks like a key is found as any other (9.4.1)

    func testACopyThatLooksLikeAKeyIsFoundByItsWords() async throws {
        let store = ClipboardStore()
        await store.ready()
        let sample = "deploy token ghp_" + String(repeating: "a1", count: 12)
        let key = try XCTUnwrap(store.createTextItem(sample))
        XCTAssertEqual(ClipboardItemClassifier.classify(key), .secret)
        XCTAssertTrue(ClipboardMeaningIndex.matchesWords(key, "deploy"))
        XCTAssertFalse(ClipboardMeaningIndex.matchesWords(key, "invoice"))
        XCTAssertTrue(store.filtered(query: "deploy").contains { $0.id == key.id })
        let state = ClipboardPanelState()
        state.query = "deploy"
        let deadline = ContinuousClock.now + .seconds(5)
        var found = state.displayedResults(in: store)
        while state.isSearchPending {
            if ContinuousClock.now >= deadline { throw POSIXError(.ETIMEDOUT) }
            try await Task.sleep(for: .milliseconds(20))
            found = state.displayedResults(in: store)
        }
        XCTAssertTrue(found.contains { $0.id == key.id })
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
                       "“Harman” is in use — AirPods Pro is the output now")
        XCTAssertEqual(HeadphoneEQCard.appliedStatus(curve: "Harman", output: "AirPods Pro", playing: false),
                       "“Harman” switches in when AirPods Pro is the output")
        XCTAssertEqual(HeadphoneEQCard.appliedStatus(curve: "", output: "AirPods Pro", playing: true),
                       "No curve in use — AirPods Pro is the output now")
        XCTAssertEqual(HeadphoneEQCard.appliedStatus(curve: "", output: "AirPods Pro", playing: false),
                       "No curve for AirPods Pro")
    }
}
