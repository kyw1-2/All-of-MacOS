@testable import AOMCore
import XCTest
@testable import AllOfMacOS

/// 9.4 (Save What's Open): what was open comes back, once, and to its place.
final class AOM94ScenesTests: XCTestCase {
    private func window(_ app: String, _ title: String, x: CGFloat = 0, id: String = "", display: String = "1") -> SavedWindowPlacement {
        .init(bundleID: app, title: title, identifier: id, displayID: display, normalizedFrame: CGRect(x: x, y: 0, width: 0.5, height: 1))
    }

    // MARK: Windows

    func testAWindowIsFoundByItsNameThenByWhatStaysOfIt() {
        let saved = [window("t", "my-app — -zsh — 80×24"), window("t", "server — node — 80×24"), window("n", "Notes")]
        let now = [window("n", "Notes"), window("t", "server — -zsh — 120×40"), window("t", "my-app — vim — 80×24")]
        let plan = SceneWindowPlan.make(saved, candidates: now)
        XCTAssertEqual(plan.missing, [])
        XCTAssertEqual(plan.matches.sorted { $0.saved < $1.saved }.map(\.candidate), [2, 1, 0])
        XCTAssertFalse(plan.matches.contains(where: \.isByOrder))
    }

    func testAnotherNameGoesByTheOrderOfItsAppsWindows() {
        let saved = [window("e", "Draft 1"), window("e", "Budget"), window("e", "Draft 2"), window("x", "Gone")]
        let now = [window("e", "Letter"), window("e", "Budget"), window("e", "Plan"), window("other", "Gone")]
        let plan = SceneWindowPlan.make(saved, candidates: now)
        XCTAssertEqual(plan.matches.sorted { $0.saved < $1.saved }, [.init(saved: 0, candidate: 0, isByOrder: true), .init(saved: 1, candidate: 1, isByOrder: false),
                                                                    .init(saved: 2, candidate: 2, isByOrder: true)])
        XCTAssertEqual(plan.missing, [3])
        XCTAssertEqual(SceneOpener.outcome(total: 4, byOrder: 2, missing: 1, failed: 0, noDisplay: 0),
                       .failed("2 had another name and were placed by their order; 1 isn't open"))
        XCTAssertEqual(SceneOpener.outcome(total: 4, byOrder: 1, missing: 0, failed: 0, noDisplay: 0),
                       .done("1 had another name and was placed by its order"))
        XCTAssertEqual(SceneOpener.outcome(total: 4, byOrder: 0, missing: 0, failed: 0, noDisplay: 0), .done(nil))
    }

    func testAWindowGoesBackToWhereItWas() {
        let frame = SceneWindowPlan.frame(of: window("e", "", x: 0.5, id: "main"), displayIDs: ["2", "1"],
                                          visibleFrames: [CGRect(x: 2000, y: 0, width: 100, height: 100), CGRect(x: 0, y: 30, width: 1000, height: 800)])
        XCTAssertEqual(frame, CGRect(x: 500, y: 30, width: 500, height: 800))
        XCTAssertNil(SceneWindowPlan.frame(of: window("e", "a", display: "9"), displayIDs: ["1"], visibleFrames: [.init(x: 0, y: 0, width: 9, height: 9)]))
    }

    // MARK: Pages, folders, files

    func testOnlyWhatIsntOpenIsOpened() {
        XCTAssertEqual(SceneContents.missing(["a", "a", "b", "c"], present: ["a", "c", "x"]), ["a", "b"])
        let tabs = ["https://a.com/", "https://b.com/x", "https://a.com"].enumerated().map { SceneContents.Tab(title: $0.element, url: $0.element, window: $0.offset) }
        XCTAssertEqual(SceneOpener.missing(tabs, open: ["https://a.com"]).map(\.window), [1, 2])
        XCTAssertEqual(SceneOpener.missing(tabs, open: tabs.map { SceneContents.key($0.url) }), [])
    }

    func testOnlyPagesOfTheWebAreKeptAndNothingPrivate() {
        let chrome = PaletteBrowserTabs.browsers[1], safari = PaletteBrowserTabs.browsers[0]
        let json = #"{"windows":[{"index":1,"id":"1","titles":["A","New Tab"],"urls":["https://a.com/","chrome://newtab/"],"ids":["1","2"],"mode":"normal"},"#
            + #"{"index":2,"id":"2","titles":["Secret"],"urls":["https://secret.com/"],"ids":["3"],"mode":"incognito"}]}"#
        let read = PaletteBrowserTabs.parse(json, browser: chrome)
        XCTAssertEqual(read.tabs.map(\.isPrivate), [false, false, true])
        let browsers = SceneReader.browsers([.init(browser: safari, window: 1, index: 1, title: "S", url: "https://s.com")] + read.tabs)
        XCTAssertEqual(browsers.map(\.name), ["Safari", "Chrome"])
        XCTAssertEqual(browsers.flatMap(\.tabs).map(\.title), ["S", "A"])
        for url in ["javascript:alert(1)", "file:///etc/passwd", "favorites://", "https://", ""] { XCTAssertFalse(SceneContents.isPage(url), url) }
    }

    /// The scripts are ones AppleScript takes, for the browsers this Mac has.
    func testTheScriptsAreWellFormed() async throws {
        let pages = [SceneContents.Tab(title: "a", url: "https://a.com/?q=\"x\"\\", window: 1), .init(title: "b", url: "https://b.com", window: 1),
                     .init(title: "c", url: "https://c.com", window: 2), .init(title: "no", url: "javascript:1", window: 2)]
        XCTAssertNil(SceneContents.openScript([pages[3]], in: "com.apple.Safari"))
        for browser in PaletteBrowserTabs.browsers {
            let script = try XCTUnwrap(SceneContents.openScript(pages, in: browser.bundleID))
            XCTAssertFalse(script.contains("javascript"))
            // The last window first, so that the first is in front again.
            XCTAssertLessThan(try XCTUnwrap(script.range(of: "c.com")).lowerBound, try XCTUnwrap(script.range(of: "a.com")).lowerBound)
            guard NSWorkspace.shared.urlForApplication(withBundleIdentifier: browser.bundleID) != nil else { continue }
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("aom-\(UUID().uuidString).scpt")
            defer { try? FileManager.default.removeItem(at: file) }
            let result = await AOMProcessRunner.run("/usr/bin/osacompile", ["-o", file.path, "-e", script], timeout: 30)
            print("PROBE compiled for \(browser.name): \(result.status) \(result.stderrText)")
            XCTAssertTrue(result.succeeded, "\(browser.name): \(result.stderrText)\n\(script)")
        }
    }

    func testATabsShellIsTheFirstOneUnderItsTerminal() {
        let processes: [pid_t: (parent: pid_t, name: String)] = [
            10: (1, "Terminal"), 11: (10, "login"), 12: (11, "-zsh"), 13: (12, "node"), 14: (13, "zsh"),
            15: (10, "zsh"), 20: (1, "Other"), 21: (20, "zsh")]
        XCTAssertEqual(SceneReader.firstShells(under: [10], processes: processes), [12, 15])
    }

    // MARK: The scene

    func testAnAppIsOpenedOnceWithWhatItHad() {
        var scene = SceneProfile(name: "s")
        scene.launchApps = [.init(bundleID: "com.apple.Safari", name: "Safari"), .init(bundleID: "com.apple.Notes", name: "Notes")]
        var contents = SceneContents()
        contents.browsers = [.init(bundleID: "com.apple.Safari", name: "Safari", tabs: [.init(title: "a", url: "https://a.com", window: 1)])]
        contents.folders = ["/nowhere/a"]
        contents.windows = [window("com.apple.Notes", "Notes")]
        scene.contents = contents
        scene.layoutName = "Two up"
        let steps = ScenePlanner.steps(scene)
        XCTAssertEqual(steps.map(\.id), ["launch.com.apple.Notes", "pages.com.apple.Safari", "folders", "windows", "layout.Two up"])
        XCTAssertEqual(ScenePlanner.groups(steps).map(\.count), [1, 2, 1, 1])
        let state = SceneState(runningBundleIDs: [], layoutNames: [], outputs: [], currentOutputUID: nil, isDark: false, keepAwakeActive: false)
        XCTAssertEqual(ScenePlanner.preview(scene, state: state)[2].outcome, .skipped("it isn't there any more"))
    }

    func testAnOlderSceneStillOpens() throws {
        let old = Data(#"[{"id":"6B0B1D4E-0E0A-4F6B-8F52-0F6C6E1B2A11","name":"Old","launchApps":[],"quitApps":[],"layoutName":"L"}]"#.utf8)
        let scene = try XCTUnwrap(JSONDecoder().decode([SceneProfile].self, from: old).first)
        XCTAssertNil(scene.contents)
        var new = scene
        new.contents = SceneContents()
        new.contents?.folders = ["/a"]
        XCTAssertEqual(try JSONDecoder().decode(SceneProfile.self, from: JSONEncoder().encode(new)), new)
        var empty = SceneProfile(name: "x")
        empty.contents = SceneContents()
        XCTAssertEqual(empty.problems, ["Add at least one step"])
        empty.contents?.folders = ["/a"]
        XCTAssertEqual(empty.problems, [])
    }

    @MainActor func testWhatIsTakenOutStaysOut() {
        let found = SceneReader.sample
        let items = SaveOpenModel.items(found)
        XCTAssertEqual(Set(items.map(\.id)).count, items.count)
        XCTAssertEqual(SaveOpenModel.name(found), "my-app")
        let all = SaveOpenModel.scene(found, name: " w ", left: [])
        XCTAssertEqual(all.name, "w")
        XCTAssertEqual(all.contents, found.contents)
        let some = SaveOpenModel.scene(found, name: "w", left: Set(["app.com.apple.Safari"]).union(items.filter {
            switch $0.kind {
            case .folder, .file("com.apple.Preview"): true
            case .terminal("com.apple.Terminal"): $0.title != "server"
            default: false
            }
        }.map(\.id)))
        XCTAssertEqual(some.contents?.browsers, [])
        XCTAssertEqual(some.contents?.terminals.first?.paths, ["/Users/me/dev/server"])
        XCTAssertEqual(some.contents?.documents, [])
        XCTAssertEqual(some.contents?.folders, [])
        XCTAssertFalse(some.launchApps.contains { $0.bundleID == "com.apple.Safari" })
        XCTAssertFalse(some.contents?.windows.contains { $0.bundleID == "com.apple.Safari" } ?? true)
        XCTAssertTrue(some.launchApps.contains { $0.bundleID == "com.apple.Preview" })
    }
}
