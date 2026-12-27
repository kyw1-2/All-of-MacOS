import AppKit
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.5.9: a press never ends, replaces, repeats or hides something it doesn't
/// name, and what isn't known is never shown as fine or as 0.
@MainActor
final class AOM959StatesTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func folder() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("aom959-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    // MARK: Focus

    func testStartingThePlanNeverReplacesASession() throws {
        let focus = FocusSession.shared
        focus.stop(announce: false, force: true)
        defer { focus.stop(announce: false, force: true) }
        focus.start(minutes: 50)
        let first = try XCTUnwrap(focus.run)
        for _ in 0..<5 { focus.startPlan() }
        XCTAssertEqual(focus.run, first)
        focus.stop(announce: false, force: true)
        focus.startPlan()
        XCTAssertNotNil(focus.run)
        XCTAssertEqual([AOMNowPage.focusTitle(isRunning: false, awaitsNextRound: false), AOMNowPage.focusTitle(isRunning: true, awaitsNextRound: false),
                        AOMNowPage.focusTitle(isRunning: true, awaitsNextRound: true)], ["Focus", "View Focus", "Next Round"])
    }

    func testTheOpenMinutesEndEarlyAndTheTimerGoesOn() throws {
        let focus = FocusSession.shared
        let plan = FocusSession.plan
        focus.stop(announce: false, force: true)
        defer { focus.stop(announce: false, force: true); FocusSession.plan = plan }
        var open = plan
        open.protection = .snoozable
        FocusSession.plan = open
        focus.startPlan()
        let end = try XCTUnwrap(focus.run).phaseEnd
        focus.pause()
        XCTAssertTrue(try XCTUnwrap(focus.run).isPaused(at: Date()))
        focus.resumeBlocking()
        XCTAssertFalse(try XCTUnwrap(focus.run).isPaused(at: Date()))
        XCTAssertEqual(focus.run?.phaseEnd, end)
    }

    // MARK: Scenes

    func testASceneGetsOneAutomationForEachEvent() throws {
        let scene = SceneProfile(name: "Writing")
        let kinds = SceneAutomation.choices.map(\.kind)
        let made = SceneAutomation.made([kinds[0], kinds[1], kinds[0]], for: scene, beside: [])
        XCTAssertEqual(SceneAutomation.kinds(of: made), [kinds[0], kinds[1]])
        XCTAssertEqual(SceneAutomation.triggers(for: scene, in: made).count, 2)
        XCTAssertTrue(SceneAutomation.made([kinds[0]], for: scene, beside: made).isEmpty, "saved twice it is still one")
    }

    // MARK: Layouts

    func testANewLayoutNeverTakesAnothersPlace() {
        XCTAssertEqual(WindowManager.freeName("Desk", among: ["Other"]), "Desk")
        XCTAssertEqual(WindowManager.freeName("Desk", among: ["Desk", "Desk (2)", "Desk (4)"]), "Desk (3)")
    }

    // MARK: Run to Here

    func testStepsThatWouldRunAgainAreNamed() {
        let id = UUID()
        var steps = [ActionType.openURL, .showHUD, .wait, .showHUD].map { TriggerAction(actionType: $0) }
        var run = AutomationRun(trigger: id, app: nil, outcome: .failed)
        run.steps = [.init(id: steps[0].id, outcome: .ran), .init(id: steps[1].id, outcome: .failed), .init(id: steps[2].id, outcome: .ran)]
        let runs = AutomationRuns(file: nil)
        XCTAssertTrue(runs.stepsToRepeat(before: steps[3].id, in: steps, of: id).isEmpty, "none ran before: a first try asks nothing")
        runs.add(run, steps: steps)
        XCTAssertTrue(runs.stepsToRepeat(before: steps[3].id, in: steps, of: id).isEmpty, "both are left alone")
        steps[0].parameters.url = "https://example.org"
        XCTAssertEqual(runs.stepsToRepeat(before: steps[3].id, in: steps, of: id), [steps[0].id])
        steps[0].isEnabled = false
        XCTAssertTrue(runs.stepsToRepeat(before: steps[3].id, in: steps, of: id).isEmpty)
        XCTAssertEqual(AOMStepReview.detail(again: 2, kept: 1), "2 steps ran the last time and will run again. 1 is left as it was.")
    }

    // MARK: Time

    func testTitlesAreInAFileOnlyWhenAskedFor() {
        let segment = TimeSegment(start: now, end: now.addingTimeInterval(1_800), bundleID: "a", app: "Notes, Inc", title: "Private diary")
        XCTAssertFalse(TimeReport.csv([segment], projects: [], titles: false).contains("diary"))
        XCTAssertTrue(TimeReport.csv([segment], projects: [], titles: true).contains("diary"))
        XCTAssertEqual(TimeReport.csv(TimeReport.Sums([segment], projects: [])), "app,minutes\n\"Notes, Inc\",30.0\n")
        XCTAssertEqual(TimeReport.Export.allCases.map { $0.contents("Today").contains("No window titles") }, [true, true, false])
    }

    // MARK: Usage

    func testWhatIsntKnownIsSaidAsWhatItIs() throws {
        func cell(_ limits: [AgentLimit], asking: Set<CodingAgent> = []) throws -> AOMAgentUsage.Cell {
            try XCTUnwrap(AOMAgentUsage.cells(limits, troubles: [:], present: [.claude], asking: asking, now: now).first)
        }
        func limit(_ minutes: Int, resets: TimeInterval, seen: TimeInterval) -> AgentLimit {
            AgentLimit(agent: .claude, minutes: minutes, used: 61, resets: now.addingTimeInterval(resets), seen: now.addingTimeInterval(seen))
        }
        let old = limit(10_080, resets: 90_000, seen: -50_000), over = limit(300, resets: -60, seen: -9_000), fresh = limit(300, resets: 60, seen: -60)
        XCTAssertEqual(try [cell([]), cell([], asking: [.claude]), cell([old]), cell([over])].map(\.word), ["Not read", "Asking…", "Was 61%", "New period"])
        XCTAssertNil(try cell([fresh]).word)
        XCTAssertEqual([old, over, fresh].map { AOMAgentUsage.figure($0, now: now) }, ["Last 61%", "Previous period · 61%", "61% used"])
        XCTAssertEqual(try cell([old], asking: [.claude]).readings, [old], "the last figure stays while it is asked")
        // Each word fits beside its ring.
        let size = NSFont.preferredFont(forTextStyle: .callout).pointSize
        for word in ["Not read", "Asking…", "Was 100%", "New period"] {
            XCTAssertLessThanOrEqual((word as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: size)]).width, 65, word)
        }
    }

    // MARK: Lists

    func testARepositoryThatCouldntBeReadIsntUpToDate() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "aom959.\(UUID().uuidString)"))
        let model = RepositoriesModel(defaults: defaults)
        model.take([.init(path: "/r/good", status: RepositoryStatus(porcelain: "")), .init(path: "/r/bad", problem: "no access"),
                    .init(path: "/r/changed", status: RepositoryStatus(porcelain: "? x"))])
        XCTAssertEqual([model.waiting, model.unread, model.others].map { $0.map(\.name) }, [["changed"], ["bad"], ["good"]])
        XCTAssertEqual(RepositoriesModel.summary(waiting: 0, unread: 1, all: 3), "None waits for you · 1 couldn’t be checked")
        XCTAssertEqual(RepositoriesModel.summary(waiting: 0, unread: 0, all: 3), "All 3 up to date")
    }

    func testAPinboardSaysWhatItWillPinAndUndoTakesBackOnlyThat() async throws {
        let store = ClipboardStore(directory: folder())
        await store.ready()
        let board = store.createBoard(name: "Invoices").id, other = store.createBoard(name: "Other").id
        let ids = try (0..<4).map { try XCTUnwrap(store.createTextItem("Invoice \($0)")).id }
        store.pin(entryID: ids[0], boardID: board)
        store.pin(entryID: ids[1], boardID: other)
        let rule = SmartPinboardRule(name: "Rule", boardID: board, isEnabled: true, matchAll: true, conditions: [.init(.textContains, "invoice")])
        let plan = await store.smartRulePlan([rule], boardID: board)
        XCTAssertEqual(plan, SmartPinboardPlan(loose: [ids[2], ids[3]], here: 1, elsewhere: 1))
        XCTAssertEqual([plan.button, plan.note], ["Pin 2 Copies", "1 already here · 1 on other pinboards, left there"])
        let pinned = store.pin(plan, boardID: board)
        XCTAssertEqual(pinned, [ids[2], ids[3]])
        func places(_ id: UUID) -> Set<UUID>? { store.entries.first { $0.id == id }?.pinboardIDs }
        XCTAssertEqual(places(ids[1]), [other])
        store.unfile(pinned, boardID: board)
        XCTAssertEqual(ids.map(places), [[board], [other], [], []])
        XCTAssertEqual(SmartPinboardPlan().note, "No copies in History match")
    }

    func testClearingKeepsWhatFailed() {
        var time: TimeInterval = 0
        let list = AOMJobs(now: { time }, wakes: false)
        let good = list.start(.convert, "Convert"), bad = list.start(.server, "Upload")
        time = 10; list.look()
        good.end(AOMJobEnd(.done, "done"))
        bad.end(AOMJobEnd(.failed, "no connection"))
        list.dismissFailed()
        XCTAssertEqual(list.listed.map(\.id), [good.id])
    }

    func testFilesOfOneNameAreToldApart() {
        func item(_ path: String, _ step: String) -> FolderRulePreviewItem {
            .init(id: path, info: FolderRuleFileInfo(url: URL(fileURLWithPath: path)), state: .willRun, steps: [step], conditionResults: [])
        }
        let rows = FolderRulesResultTable.reviewRows([item("/w/a.pdf", "Move to X"), item("/w/sub/a.pdf", "Move to X"), item("/w/b.pdf", "Move to X")],
                                                    in: URL(fileURLWithPath: "/w", isDirectory: true))
        XCTAssertEqual(rows.map(\.name), ["a.pdf", "sub/a.pdf", "b.pdf"])
        XCTAssertEqual(rows.map { $0.steps.contains("gets a number") }, [true, true, false])
    }

    // MARK: Scans

    func testMorePagesComeAfterThoseThatAreHere() throws {
        let model = PhoneScanModel(history: CaptureHistory(directory: folder()))
        func photo(_ width: Int) throws -> NSPasteboard {
            let board = NSPasteboard(name: .init("aom959-\(UUID().uuidString)"))
            addTeardownBlock { board.releaseGlobally() }
            let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: 30, bitsPerSample: 8, samplesPerPixel: 4,
                                                        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            board.clearContents()
            board.setData(try XCTUnwrap(bitmap.representation(using: .png, properties: [:])), forType: .png)
            return board
        }
        XCTAssertTrue(model.take(try photo(40)))
        XCTAssertTrue(model.take(try photo(50), adding: true))
        XCTAssertEqual(model.pages.map(\.width), [40, 50])
        XCTAssertEqual(model.selected, 1, "the new page")
        model.select(7)
        XCTAssertEqual(model.selected, 1)
        XCTAssertTrue(model.take(try photo(60)))
        XCTAssertEqual(model.pages.map(\.width), [60])
        XCTAssertEqual(model.selected, 0)
        XCTAssertEqual(PhoneScanModel.source(2, of: 3), "From 2 of 3 pages; no text on the others")
    }

    // MARK: Ways there

    func testTheKeysGoPastAnOutputThatCantBeChosen() {
        let outputs = [AudioOutputDevice(id: 1, uid: "mac", name: "Mac"), .init(id: 2, uid: "homepod", name: "HomePod"), .init(id: 3, uid: "usb", name: "USB")]
        let directory = AudioWorkspaceDirectory(devices: outputs, currentID: 1, airPlay: ["homepod"])
        var music = AppAudioState(pid: 9, name: "Music", bundleID: "test.Music", gain: 1, muted: false, tapped: false)
        music.isPlaying = true
        let plan = AudioSoundLinesPlan(apps: [music], directory: directory, selected: nil, opensQuiet: false)
        XCTAssertEqual(plan.neighbour(of: music, by: 1) { directory.canTake($0, airPlayEffects: false) }?.uid, "usb")
        XCTAssertEqual(plan.neighbour(of: music, by: 1) { directory.canTake($0, airPlayEffects: true) }?.uid, "homepod")
    }

    func testEveryActivityOfTheIslandCanBeReached() {
        let all = (0..<9).map { AOMLiveActivity(id: "a\($0)", kind: .agentWorking, symbol: "s", leading: "x", since: Date(timeIntervalSince1970: TimeInterval($0))) }
        var seen = Set<String>()
        for page in 0..<3 {
            let open = AOMIslandModel.expanded(all, page: page)
            XCTAssertEqual([open.rows.count, open.more], [4, 5])
            XCTAssertEqual(open.rows.first?.id, "a0")
            seen.formUnion(open.rows.map(\.id))
        }
        XCTAssertEqual(seen.count, 9)
        XCTAssertEqual(AOMIslandModel.expanded(all, page: 3).rows.map(\.id), AOMIslandModel.expanded(all).rows.map(\.id), "round again")
        XCTAssertEqual(AOMIslandModel.expanded(Array(all.prefix(2)), page: 5).rows.count, 2)
    }

    func testChangesAreCountedAsRuns() {
        let lines = TextDiff.diff(["a", "b", "c", "d", "e"], ["a", "x", "y", "d", "e", "f"], deadline: Date().addingTimeInterval(5)) ?? []
        let rows = TextDiff.rows(lines), changes = FileCompareRows.changes(rows)
        XCTAssertEqual(changes.count, 2)
        XCTAssertEqual(changes.first, rows.firstIndex(where: \.changed))
        XCTAssertEqual(FileCompareRows.changes([]), [])
    }

    func testForceStopSaysWhichOne() {
        let server = LocalServer(pid: 93, started: 1, name: "node", ports: [.init(port: 3000, isOpenToNetwork: false)],
                                 folder: "/x/my-app", isSystem: false, isProtected: false)
        let question = LocalServersModel.forceQuestion(server)
        XCTAssertEqual(question.title, "Force node of my-app to Stop?")
        for part in ["port 3000", "/x/my-app", "93"] { XCTAssertTrue(question.message.contains(part), part) }
    }

    func testTheLaunchersLanguageIsASetting() {
        XCTAssertTrue(SettingsCatalog.items(sheet: .constant(nil)).contains { $0.id == "launcherInput" && $0.keywords.contains("한영") })
    }
}
