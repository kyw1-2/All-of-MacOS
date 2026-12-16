import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 8.8: changes taken from the external reference spec
/// (docs/AOM-UIUX-외부레퍼런스-조사-명세서.md): R-01 sidebar icon colour,
/// R-110 Free Up Space ignore list, R-180 launcher clipboard loading state,
/// R-192 menu bar map note without Screen Recording.
@MainActor
final class AOM88Tests: XCTestCase {
    // MARK: R-01

    func testSidebarIconsAreLeftToTheSystemFromMacOS27() {
        XCTAssertFalse(AOMSidebarRoutes.tintsIcons(onMajorVersion: 15))
        XCTAssertFalse(AOMSidebarRoutes.tintsIcons(onMajorVersion: 26))
        XCTAssertTrue(AOMSidebarRoutes.tintsIcons(onMajorVersion: 27))
        XCTAssertTrue(AOMSidebarRoutes.tintsIcons(onMajorVersion: 28))
        let running = ProcessInfo.processInfo.operatingSystemVersion.majorVersion
        XCTAssertEqual(AOMSidebarRoutes.systemTintsIcons, running >= 27)
    }

    // MARK: R-110

    private func candidate(_ path: String) -> CleanupCandidate {
        CleanupCandidate(url: URL(fileURLWithPath: path), size: 1_024, note: "Test")
    }

    func testIgnoreListNormalisesAndRejectsUnsafePaths() {
        let list = CleanupIgnoreList(paths: ["/Users/a/Library/Caches/X/", "/Users/a/Library/Caches/X",
                                             "relative/path", "/", "/Users/a/./Old"])
        XCTAssertEqual(list.paths, ["/Users/a/Library/Caches/X", "/Users/a/Old"])
    }

    func testIgnoredFolderHidesItsContentsButNotItsNeighbours() {
        let list = CleanupIgnoreList(paths: ["/Users/a/Library/Caches/X"])
        XCTAssertTrue(list.ignores(URL(fileURLWithPath: "/Users/a/Library/Caches/X")))
        XCTAssertTrue(list.ignores(URL(fileURLWithPath: "/Users/a/Library/Caches/X/data.db")))
        XCTAssertFalse(list.ignores(URL(fileURLWithPath: "/Users/a/Library/Caches/XY")))
        XCTAssertFalse(list.ignores(URL(fileURLWithPath: "/Users/a/Library/Caches")))

        let result = list.filter([candidate("/Users/a/Library/Caches/X/1"),
                                  candidate("/Users/a/Library/Caches/XY"),
                                  candidate("/Users/a/Library/Caches/Z")])
        XCTAssertEqual(result.kept.map(\.id), ["/Users/a/Library/Caches/XY", "/Users/a/Library/Caches/Z"])
        XCTAssertEqual(result.hidden, 1)
    }

    func testAddRemoveAndLimit() {
        var list = CleanupIgnoreList()
        XCTAssertTrue(list.add(URL(fileURLWithPath: "/tmp/one")))
        XCTAssertFalse(list.add(URL(fileURLWithPath: "/tmp/one/")))
        XCTAssertTrue(list.remove("/tmp/one/"))
        XCTAssertFalse(list.remove("/tmp/one"))
        XCTAssertTrue(list.paths.isEmpty)

        for index in 0..<(CleanupIgnoreList.limit + 3) { list.add(URL(fileURLWithPath: "/tmp/item-\(index)")) }
        XCTAssertEqual(list.paths.count, CleanupIgnoreList.limit)
        XCTAssertEqual(list.paths.first, "/tmp/item-3")
    }

    func testIgnoreListRoundTripsThroughDefaults() throws {
        let suite = "AOM88Tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        var list = CleanupIgnoreList(defaults: defaults)
        XCTAssertTrue(list.paths.isEmpty)
        list.add(URL(fileURLWithPath: "/Users/a/Downloads/big.dmg"))
        list.save(to: defaults)
        XCTAssertEqual(CleanupIgnoreList(defaults: defaults).paths, ["/Users/a/Downloads/big.dmg"])

        list.removeAll()
        list.save(to: defaults)
        XCTAssertNil(defaults.object(forKey: CleanupIgnoreList.defaultsKey))
    }

    func testRemovingARowFromAReviewCountsIt() {
        let review = CleanupReview(title: "Caches", detail: "",
                                   candidates: [candidate("/tmp/a"), candidate("/tmp/b")],
                                   selected: ["/tmp/a", "/tmp/b"])
        let next = review.removing("/tmp/a")
        XCTAssertEqual(next.candidates.map(\.id), ["/tmp/b"])
        XCTAssertEqual(next.selected, ["/tmp/b"])
        XCTAssertEqual(next.hiddenByIgnoreList, 1)
        XCTAssertEqual(next.id, review.id)
    }

    func testEmptyResultSaysWhenOnlyIgnoredItemsWereFound() {
        XCTAssertEqual(SystemToolsModel.emptyResult("Nothing to clean", hidden: 0), "Nothing to clean")
        XCTAssertEqual(SystemToolsModel.emptyResult("Nothing to clean", hidden: 2),
                       "Only items you chose not to see again were found (2)")
    }

    // MARK: R-180, R-192

    func testLauncherClipboardLoadingIsNotTheEmptyState() {
        XCTAssertFalse(LauncherClipboardLoading.title.isEmpty)
        XCTAssertFalse(LauncherClipboardLoading.detail.isEmpty)
        XCTAssertNotEqual(LauncherClipboardLoading.title, "Clipboard history is empty")
        XCTAssertEqual(LauncherClipboardLoading.symbol, "hourglass")
    }

    func testMenuBarMapNoteNamesScreenRecording() {
        XCTAssertTrue(MenuBarItemImager.withoutPermissionNote.contains("Screen Recording"))
    }
}
