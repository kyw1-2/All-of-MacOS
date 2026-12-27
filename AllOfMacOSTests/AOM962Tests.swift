@testable import AllOfMacOS
@testable import AOMCore
import AppKit
import XCTest

/// 9.6.2: the audit of 9.6.0. Made-up files and names; nothing of a Mac is touched.
@MainActor
final class AOM962Tests: XCTestCase {
    private func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("AOM962-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    // MARK: Files

    func testAFileThatCameMeanwhileStays() throws {
        let folder = try folder(), place = folder.appendingPathComponent("a.txt"), slot = AOMFileSlot(place), staged = slot.staged()
        try Data("new".utf8).write(to: staged)
        try Data("somebody else's".utf8).write(to: place)
        XCTAssertThrowsError(try slot.publish(staged)) { XCTAssertEqual($0 as? AOMFileSlot.Failure, .changed("a.txt")) }
        XCTAssertEqual(try String(contentsOf: place, encoding: .utf8), "somebody else's")
        // Chosen anew, the one that is there now may be replaced.
        try AOMFileSlot(place).publish(staged)
        XCTAssertEqual(try String(contentsOf: place, encoding: .utf8), "new")
        XCTAssertThrowsError(try AOMFileSlot.nameNew(place.path, place.path))
    }

    func testASaveThatWaitsForTheDiskSaysWhatWentWrong() throws {
        let folder = try folder(), file = folder.appendingPathComponent("scenes/list.json")
        try FilesAtomicWriter.writeNow(Data("[]".utf8), to: file)
        XCTAssertEqual(try Data(contentsOf: file), Data("[]".utf8))
        XCTAssertThrowsError(try FilesAtomicWriter.writeNow(Data(), to: file.appendingPathComponent("below-a-file")))
    }

    // MARK: Private text

    func testAPrivateKeyIsCoveredWhole() {
        let body = ["MIIEvQIBADANBgkqhkiG9w0BAQEFAASC", "BKcwggSjAgEAAoIBAQC7VJTUt9Us8cKj"]
        let whole = ["Notes", "-----BEGIN PRIVATE KEY-----"] + body + ["-----END PRIVATE KEY-----", "Lunch at noon"]
        XCTAssertEqual(SensitiveTextScanner.privateLines(whole).map(\.index), [1, 2, 3, 4])
        // An edge of the picture took one end away.
        XCTAssertEqual(SensitiveTextScanner.keyLines(["-----BEGIN RSA PRIVATE KEY-----"] + body + ["Lunch at noon"]), [0, 1, 2])
        XCTAssertEqual(SensitiveTextScanner.keyLines(["Lunch at noon"] + body + ["-----END PRIVATE KEY-----"]), [1, 2, 3])
        XCTAssertEqual(SensitiveTextScanner.keyLines(["Public key", "Lunch"]), [])
    }

    func testOnlyKeysForWhatIsRecordedAreShown() {
        let area = CGRect(x: 0, y: 0, width: 800, height: 600)
        XCTAssertTrue(ScreenRecordingService.isTyped(in: CGRect(x: 700, y: 100, width: 400, height: 300), recording: area))
        XCTAssertFalse(ScreenRecordingService.isTyped(in: CGRect(x: 1_920, y: 100, width: 400, height: 300), recording: area))
        XCTAssertTrue(ScreenRecordingService.isTyped(in: nil, recording: area))
    }

    func testAWordUnderAnotherWindowIsNotMarked() {
        let window = CGRect(x: 100, y: 100, width: 400, height: 200), size = CGSize(width: 800, height: 400)
        let left = CGRect(x: 0, y: 0, width: 80, height: 40), right = CGRect(x: 700, y: 0, width: 80, height: 40)
        let cover = [CGRect(x: 400, y: 0, width: 300, height: 300)]
        XCTAssertTrue(ScreenFind.shows(left, of: size, over: window, under: cover))
        XCTAssertFalse(ScreenFind.shows(right, of: size, over: window, under: cover))
    }

    func testAPageTakenOutStaysOutAfterReadingAgain() {
        var found = SceneReader.sample
        guard let at = found.contents.browsers.firstIndex(where: { !$0.tabs.isEmpty }) else { return XCTFail("a browser") }
        let bundleID = found.contents.browsers[at].bundleID, secret = found.contents.browsers[at].tabs[0]
        let model = SaveOpenModel(found)
        guard let item = model.items.first(where: { $0.kind == .page(bundleID) && $0.title == secret.title }) else { return XCTFail("its line") }
        model.toggle(item)
        // Another page comes before it.
        var other = secret
        other.title = "Other"
        other.url = "https://other.example/"
        found.contents.browsers[at].tabs.insert(other, at: 0)
        model.take(found)
        let kept = model.scene?.contents
        XCTAssertEqual(kept?.browsers.first { $0.bundleID == bundleID }?.tabs.contains { $0.url == secret.url }, false)
        XCTAssertEqual(kept?.browsers.first { $0.bundleID == bundleID }?.tabs.contains { $0.url == other.url }, true)
        XCTAssertFalse(kept?.windows.contains { $0.bundleID == bundleID && !secret.title.isEmpty && $0.title.contains(secret.title) } ?? true)
        XCTAssertEqual(SaveOpenModel.ids(["a", "b", "a"], "page"), ["page.a", "page.b", "page.a#1"])
    }

    // MARK: Automations

    private func step(_ type: ActionType, _ change: (inout ActionParameters) -> Void = { _ in }) -> TriggerAction {
        var action = TriggerAction(actionType: type)
        change(&action.parameters)
        return action
    }

    func testOnlyTheStepThatFailedIsTriedAgain() async {
        let first = step(.playPause), second = step(.nextTrack), third = step(.previousTrack)
        let group = step(.actionGroup) { $0.children = [first, second, third]; $0.retriesOnFailure = true }
        var ran: [UUID] = []
        let runner = ActionSequenceRunner(perform: { action, done in
            ran.append(action.id)
            done(action.id != second.id || ran.filter { $0 == second.id }.count > 1)
        })
        let ok = await withCheckedContinuation { next in runner.run([group]) { next.resume(returning: $0) } }
        XCTAssertTrue(ok)
        XCTAssertEqual(ran, [first.id, second.id, second.id, third.id])
    }

    func testARepeatGoesOnWhereItFailed() async {
        let often = step(.playPause) { $0.repeatCount = 3; $0.retriesOnFailure = true }
        var turns = 0
        let runner = ActionSequenceRunner(perform: { _, done in turns += 1; done(turns != 3) })
        let ok = await withCheckedContinuation { next in runner.run([often]) { next.resume(returning: $0) } }
        XCTAssertTrue(ok)
        XCTAssertEqual(turns, 4, "two that ran, the one that failed, and that one again")
    }

    func testASlowDragIsNoClickAsWell() {
        let from = CGPoint(x: 0.1, y: 0.1), to = CGPoint(x: 0.6, y: 0.6)
        func events(_ held: TimeInterval) -> [MacroRecordedEvent] {
            [.init(time: 0, kind: .click(button: 0, count: 1, normalized: from, modifiers: 0, target: ClickTarget())),
             .init(time: held, kind: .drag(from: from, start: ClickTarget(), to: to, end: ClickTarget(), modifiers: 0))]
        }
        let quick = MacroRecording.steps(events(0.3)).map(\.actionType)
        XCTAssertFalse(quick.contains(.leftClick))
        XCTAssertEqual(MacroRecording.steps(events(4)).map(\.actionType), quick)
    }

    func testRunsAreReadBeforeTheyAreAskedFor() throws {
        let runs = AutomationRuns(file: nil)
        XCTAssertFalse(runs.isReady)
        var told = 0
        runs.whenReady { told += 1 }
        XCTAssertEqual(told, 1)
        XCTAssertTrue(runs.isReady)
    }

    // MARK: Windows and rows

    func testAWindowOfAOMsCoversWhatIsUnderIt() {
        let point = CGPoint(x: 50, y: 50), place = CGRect(x: 0, y: 0, width: 100, height: 100)
        let other = OnScreenWindow(pid: 7, layer: 0, bounds: place, alpha: 1)
        XCTAssertNil(OnScreenWindow.owner(at: point, in: [.init(pid: 1, layer: 0, bounds: place, alpha: 1), other], excluding: 1))
        XCTAssertEqual(OnScreenWindow.owner(at: point, in: [.init(pid: 1, layer: 25, bounds: place, alpha: 1), other], excluding: 1), 7)
    }

    func testNewsOfRowsThatAreGoneChoosesNothing() {
        var chosen = AOMListSelection(Set(["a", "b"]), cursor: "a")
        chosen.adopt(["b", "c"], in: [])
        XCTAssertNil(chosen.cursor)
        XCTAssertEqual(chosen.chosen, [])
        chosen = AOMListSelection("a")
        chosen.adopt(["x"], in: ["b"])
        XCTAssertNil(chosen.cursor)
        XCTAssertEqual(chosen.chosen, [])
    }

    // MARK: Devices

    func testTheOtherOptionKeyDoesntHoldTheMicrophoneOpen() {
        var tracker = PushToTalkTracker(key: .rightOption)
        XCTAssertEqual(tracker.handle(keyCode: 61, flags: 0x40), .pressed)
        XCTAssertNil(tracker.poll(flags: .option))
        XCTAssertNil(tracker.poll(flags: .option, keyIsDown: true))
        XCTAssertEqual(tracker.poll(flags: .option, keyIsDown: false), .released)
    }

    func testAScreenIsLitOnceItIsSeenLit() {
        XCTAssertTrue(BuiltInDisplayOff.isLit(0.5, taken: false, isLast: false))
        XCTAssertFalse(BuiltInDisplayOff.isLit(0, taken: true, isLast: true))
        XCTAssertFalse(BuiltInDisplayOff.isLit(nil, taken: true, isLast: false))
        XCTAssertTrue(BuiltInDisplayOff.isLit(nil, taken: true, isLast: true))
    }

    func testAResetKeepsWhatTimeTrackingWasTold() {
        for key in [TimeTracker.Key.projects, TimeTracker.Key.categories, TimeTracker.Key.excluded, TimeTracker.Key.titles, WindowManager.unreadLayoutsKey] {
            XCTAssertFalse(PreferenceResetRegistry.resets(key), key)
        }
        XCTAssertTrue(PreferenceResetRegistry.resets(TimeTracker.Key.idleMinutes))
    }
}
