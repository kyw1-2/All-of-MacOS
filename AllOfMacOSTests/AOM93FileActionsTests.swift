import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.3 (U2): what can be done to files, on their page and the floating shelf.
@MainActor
final class AOM93FileActionsTests: XCTestCase {
    private var ran: [String] = []
    private var said: [String] = []
    private var now: [URL]? = []

    private func url(_ name: String) -> URL { URL(fileURLWithPath: "/tmp/aom-fixture/\(name)") }

    private func list(_ urls: [URL], exist: Bool = true, folders: Set<URL> = [], isPinned: Bool = false, isShelf: Bool = true) -> [AOMBarAction] {
        now = urls
        var page = FileActionList.Page(open: { [weak self] in self?.ran.append("open \($0.count)") },
                                       quickLook: { [weak self] in self?.ran.append("look \($0.count)") },
                                       share: { [weak self] in self?.ran.append("share \($0.count)") },
                                       opensTools: true, say: { [weak self] text, _ in self?.said.append(text) })
        if isShelf {
            page.airDrop = { [weak self] in self?.ran.append("airdrop") }
            page.makeZip = { [weak self] in self?.ran.append("zip") }
            page.moveTo = { [weak self] in self?.ran.append("move") }
            page.copyTo = { [weak self] in self?.ran.append("copy to") }
            page.pin = (isPinned, { [weak self] in self?.ran.append("pin") })
            page.remove = ("Remove from Shelf", { [weak self] in self?.ran.append("remove") })
        } else {
            page.trash = { [weak self] in self?.ran.append("trash") }
        }
        let actions = FileActionList(urls: urls, exist: exist, folders: folders, page: page, live: { [weak self] in self?.now }).actions
        AOMActionChecks.follow(actions)
        return actions
    }

    func testAFileHasOneListInOneOrder() {
        XCTAssertEqual(list([url("a.txt")]).map(\.verb), [.open, .copy, .share, .airDrop, .makeZip, .forWindows, .quickLook, .downloadSource, .showInFinder, .pin,
                                                          .copyPath, .copyPathAs, .moveTo, .copyTo, .removeFromShelf])
        XCTAssertEqual(list([url("a.txt")], isShelf: false).map(\.verb), [.open, .copy, .share, .forWindows, .quickLook, .downloadSource, .showInFinder,
                                                                          .copyPath, .copyPathAs, .moveToTrash])
        XCTAssertEqual(list([url("a.txt")], isPinned: true).first { $0.verb == .pin }?.title, "Unpin")
        XCTAssertEqual(list([url("a.txt"), url("b.txt")]).first { $0.verb == .copyPath }?.title, "Copy Paths")
    }

    /// Of a file that is gone there is its path, and a place it can be taken off.
    func testAMissingFileOffersOnlyWhatCanBeDone() {
        XCTAssertEqual(list([url("gone.txt")], exist: false).map(\.verb), [.pin, .copyPath, .copyPathAs, .removeFromShelf])
    }

    func testTheToolsComeWithTheFilesTheyAreFor() {
        func title(_ verb: AOMVerb, _ urls: [URL], folders: Set<URL> = []) -> String? {
            list(urls, folders: folders).first { $0.verb == verb }?.title
        }
        let folder = url("Work"), other = url("Home")
        XCTAssertEqual(title(.compare, [url("a.pdf"), url("b.pdf")]), "Compare the Two PDFs")
        XCTAssertEqual(title(.compare, [folder, other], folders: [folder, other]), "Compare the Two Folders")
        XCTAssertEqual(title(.compare, [url("a.txt"), url("b.txt")]), "Compare the Two Files")
        XCTAssertNil(title(.compare, [url("a.txt"), folder], folders: [folder]))
        XCTAssertNil(title(.compare, [url("a.txt"), url("b.pdf")]))
        XCTAssertNil(title(.compare, [url("a.txt")]))
        XCTAssertNotNil(title(.downloadSource, [url("a.txt")]))
        XCTAssertNil(title(.downloadSource, [url("a.txt"), url("b.txt")]))
        XCTAssertNil(title(.downloadSource, [folder], folders: [folder]))
        XCTAssertNotNil(title(.convert, [url("clip.mov")]))
        XCTAssertNotNil(title(.asMarkdown, [url("plan.hwp"), url("notes.HWPX")]))
        XCTAssertNil(title(.asMarkdown, [url("plan.hwp"), url("a.txt")]))
        XCTAssertNil(title(.convert, [url("a.txt")]))
        XCTAssertNotNil(title(.extractFiles, [url("a.zip")]))
        XCTAssertNotNil(title(.extractFiles, [url("a.tar.xz"), url("a.txt")]))
        XCTAssertNil(title(.extractFiles, [url("a.zip"), url("b.zip")]), "which one?")
    }

    func testNothingIsDoneToAListThatChanged() {
        let actions = list([url("a.txt")])
        now = nil
        for action in actions where action.choices.isEmpty { action.run() }
        XCTAssertEqual(ran, [])
        XCTAssertEqual(Set(said), ["The files changed. Choose them again."])
        now = [url("a.txt")]
        for verb in [AOMVerb.open, .share, .airDrop, .makeZip, .quickLook, .pin, .moveTo, .copyTo, .removeFromShelf] {
            actions.first { $0.verb == verb }?.run()
        }
        XCTAssertEqual(ran, ["open 1", "share 1", "airdrop", "zip", "look 1", "pin", "move", "copy to", "remove"])
    }

    func testTheKeysAreTheOnesOfEveryList() {
        let actions = list([url("a.txt")], isShelf: false)
        XCTAssertEqual(AOMActionChecks.verb("c", .command, in: actions), .copy)
        XCTAssertEqual(AOMActionChecks.verb("y", .command, in: actions), .quickLook)
        XCTAssertEqual(AOMActionChecks.verb(.delete, .command, in: actions), .moveToTrash)
    }
}

/// docs/AOM-9.3-Actions.md says what `AOMVerb` says, in its order.
final class AOM93ActionTableTests: XCTestCase {
    func testTheTableIsTheListOfActions() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let text = try String(contentsOf: root.appendingPathComponent("docs/AOM-9.3-Actions.md"), encoding: .utf8)
        let rows = text.split(separator: "\n").filter { $0.hasPrefix("| ") }.dropFirst(2)
            .map { $0.split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) } }
        XCTAssertEqual(rows.map { $0[1] }, AOMVerb.allCases.map(\.title))
        for (row, verb) in zip(rows, AOMVerb.allCases) {
            let action = AOMBarAction(verb) {}
            XCTAssertEqual(row[2], action.keysText ?? "", verb.title)
            XCTAssertFalse(row[4].isEmpty, "\(verb.title) can be done nowhere")
        }
    }
}
