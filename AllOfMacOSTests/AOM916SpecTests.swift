import AppKit
import XCTest
@testable import AllOfMacOS
@testable import AOMCore

/// 9.16, the UI/UX spec of January 1: what each part has to hold.
@MainActor
final class AOM916SpecTests: XCTestCase {
    private var made: [URL] = []

    override func tearDown() async throws {
        for url in made { try? FileManager.default.removeItem(at: url) }
        made = []
    }

    private func folder(_ files: [String] = []) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("aom916-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        made.append(url)
        for name in files {
            let file = url.appendingPathComponent(name)
            try Data(name.utf8).write(to: file)
            try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-3_600)], ofItemAtPath: file.path)
        }
        return url
    }

    private func wait(_ what: String, _ isDone: () -> Bool) async throws {
        let end = Date().addingTimeInterval(15)
        while !isDone(), Date() < end { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertTrue(isDone(), what)
    }

    private func names(_ folder: URL) -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted() }

    // MARK: 2. Sound

    private func app(_ id: String, _ processing: AppAudioState.Processing, playing: Bool = true, error: String? = nil) -> AppAudioState {
        AppAudioState(pid: 7, name: id, bundleID: id, gain: 1, muted: false, tapped: true, isPlaying: playing, error: error, processing: processing)
    }

    func testAnEffectSaysWhatBecomesOfTheSoundThatPlays() {
        var sound = AudioEffectReach.Sound(apps: [app("music", .applied("pod"))], airPlay: ["pod"], names: ["pod": "Kitchen", "mac": "MacBook Speakers"],
                                           current: "pod")
        func state(_ effect: AudioEffectReach.Effect, _ on: Bool = true) -> AOMWorkState { AudioEffectReach.state(effect, isOn: on, sound: sound) }
        // A HomePod's own stream has the output's equalizer and not its boost.
        XCTAssertEqual(state(.magicBoost).kind, .unsupported)
        XCTAssertTrue(state(.magicBoost).reason.contains("Kitchen"))
        XCTAssertEqual(state(.audioUnit).kind, .unsupported)
        XCTAssertEqual(state(.equalizer), .init(.working, "On Kitchen."))
        XCTAssertEqual(state(.magicBoost, false).kind, .off)
        // The output changes: the same switch, another answer.
        sound.apps = [app("music", .applied("mac"))]
        sound.current = "mac"
        XCTAssertEqual(state(.magicBoost), .init(.working, "On MacBook Speakers."))
        sound.apps.append(app("tv", .overloaded("pod")))
        XCTAssertEqual(state(.magicBoost), .init(.working, "On MacBook Speakers, not on Kitchen."))
        sound.apps = [app("music", .reconnecting("pod"))]
        XCTAssertEqual(state(.magicBoost).kind, .waiting)
        sound.apps = [app("music", .error, error: "The output went away.")]
        XCTAssertEqual(state(.equalizer), .init(.failed, "The output went away."))
        // What the engine doesn't say isn't guessed.
        sound.apps = [app("music", .native)]
        XCTAssertEqual(state(.equalizer).kind, .unknown)
        sound.current = "pod"
        sound.airPlayEffects = false
        XCTAssertEqual(state(.equalizer).kind, .unsupported)
        sound.apps = []
        XCTAssertEqual(state(.equalizer).kind, .waiting)
        sound.mixing = false
        XCTAssertEqual(state(.equalizer).kind, .waiting)
        sound.supported = false
        XCTAssertEqual(state(.equalizer).kind, .unsupported)
    }

    func testACrackleWithoutAMeasuredCauseSaysSo() {
        XCTAssertTrue(AudioEffectReach.overload([]).contains("isn’t known"))
        XCTAssertTrue(AudioEffectReach.overload([.memory(swappedGB: 5)]).contains("5"))
        XCTAssertEqual(AudioRouteState.overloaded.systemLabel(airPlay: true, muted: false), "System Output · May Crackle")
        XCTAssertNil(AudioEffectReach.balance(output: "Speakers", adjustable: true))
        XCTAssertEqual(AudioEffectReach.balance(output: "Kitchen", adjustable: false)?.kind, .unsupported)
        XCTAssertEqual(AudioEffectReach.balance(output: nil, adjustable: false)?.kind, .unknown)
        XCTAssertTrue(HeadphoneEQCard.appliedStatus(curve: "Harman", output: "AirPods", playing: true, mixing: false).contains("kept"))
    }

    // MARK: 3. Folder rules

    private func engine(_ config: FolderRulesConfig) throws -> FolderRulesEngine {
        let store = FolderRulesStore(directory: try folder())
        try store.save(config)
        let engine = FolderRulesEngine(store: store, environment: .live, publishesStatus: false)
        engine.gateIsOpen = { true }
        return engine
    }

    private func rule(_ name: String, in folder: FolderRuleFolder, _ word: String, to target: URL) -> FolderRule {
        FolderRule(folderID: folder.id, name: name, isEnabled: true, conditions: [.name(.contains, [word])],
                   actions: [.init(kind: .move, folderPath: target.path)])
    }

    func testRunAllRunsWhatItShowed() async throws {
        let inbox = FolderRuleFolder(path: try folder(["invoice a.pdf", "invoice b.pdf", "photo.png", "other.txt"]).path)
        let bills = try folder(["invoice a.pdf"]), pictures = try folder()
        let engine = try engine(FolderRulesConfig(isEnabled: true, folders: [inbox], rules: [
            rule("Bills", in: inbox, "invoice", to: bills), rule("Pictures", in: inbox, "photo", to: pictures)]))
        let model = FolderRulesRunAllModel(engine: engine)
        model.read()
        try await wait("read") { model.phase == .ready }
        let plan = try XCTUnwrap(model.plan)
        XCTAssertEqual(plan.rows.map(\.rule), ["Bills", "Pictures"])
        XCTAssertEqual(plan.rows.map(\.count), [2, 1])
        XCTAssertEqual(plan.total, 3)
        XCTAssertEqual(plan.clashes, 1, "invoice a.pdf is in Bills already")
        // Reading, and closing, changes nothing.
        model.cancel()
        XCTAssertEqual(names(inbox.url), ["invoice a.pdf", "invoice b.pdf", "other.txt", "photo.png"])
        model.run()
        try await wait("finished") { if case .finished = model.phase { true } else { false } }
        guard case .finished(let report) = model.phase else { return XCTFail("no report") }
        XCTAssertEqual(report.done, plan.total)
        XCTAssertTrue(report.failed.isEmpty)
        XCTAssertEqual(names(inbox.url), ["other.txt"])
        XCTAssertEqual(names(bills).count, 3)
        XCTAssertEqual(names(pictures), ["photo.png"])
    }

    func testAListThatChangedIsShownAndNotRun() async throws {
        let inbox = FolderRuleFolder(path: try folder(["invoice a.pdf"]).path)
        let bills = try folder()
        let engine = try engine(FolderRulesConfig(isEnabled: true, folders: [inbox], rules: [rule("Bills", in: inbox, "invoice", to: bills)]))
        let model = FolderRulesRunAllModel(engine: engine)
        model.read()
        try await wait("read") { model.phase == .ready }
        let late = inbox.url.appendingPathComponent("invoice late.pdf")
        try Data("x".utf8).write(to: late)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-3_600)], ofItemAtPath: late.path)
        model.run()
        try await wait("read again") { model.changed }
        XCTAssertEqual(model.phase, .ready)
        XCTAssertEqual(model.plan?.total, 2)
        XCTAssertEqual(names(bills), [])
        XCTAssertEqual(names(inbox.url).count, 2)
    }

    func testAFailureKeepsItsFileAndItsReason() {
        let report = FolderRulesRunReport(finished: Date(), folders: 1, done: 2, failed: [.init(file: "a.pdf", rule: "Bills", folder: "Inbox", reason: "Full")],
                                          skipped: [.init(file: "b.pdf", rule: "Bills", folder: "Inbox", reason: "There already")], waiting: 1)
        XCTAssertEqual(FolderRulesRunAllSheet.result(report), "2 items done, 1 failed, 1 skipped, 1 waits for your OK.")
    }

    // MARK: 4. A switch and what it does

    func testFocusSaysWhyNothingIsHiddenOrQuit() {
        var options = FocusSettings()
        func state(_ rules: [FocusIdleRule], on: Bool = true, module: Bool = true, watching: Bool = true, paused: Bool = false, resting: Bool = false,
                   hears: Bool = true) -> AOMWorkState {
            options.idleAppsEnabled = on
            return FocusIdleAppsSection.workState(rules, options: options, moduleOn: module, isWatching: watching, isPaused: paused, isResting: resting, canHear: hears)
        }
        let notes = FocusIdleRule(bundleID: "com.apple.Notes", name: "Notes", hideAfterMinutes: 10, quitAfterMinutes: nil, quitsUnderMemoryPressure: false)
        XCTAssertEqual(state([]).kind, .noTarget)
        XCTAssertEqual(state([notes]), .init(.working, "Watching 1 app."))
        XCTAssertEqual(state([notes], on: false).kind, .off)
        XCTAssertEqual(state([notes], paused: true).kind, .paused)
        XCTAssertEqual(state([notes], hears: false).kind, .unsupported)
        XCTAssertEqual(state([notes], module: false).kind, .off)
        XCTAssertEqual(state([notes], resting: true).kind, .waiting)
        XCTAssertEqual(state([notes], watching: false).kind, .unknown)
        var idle = notes
        idle.hideAfterMinutes = nil
        XCTAssertEqual(state([idle]).kind, .noTarget)
        // Words tell the states apart, not their colours.
        XCTAssertEqual(Set(AOMWorkState.Kind.allCases.map(\.title)).count, AOMWorkState.Kind.allCases.count)
        XCTAssertEqual(Set(AOMWorkState.Kind.allCases.map(\.symbol)).count, AOMWorkState.Kind.allCases.count)
    }
}

// MARK: - Part 6: captures without a file

final class CaptureKeepingTests: XCTestCase {
    func testTheRuleIsTheSettings() {
        XCTAssertEqual(CaptureKeeping(unsaved: 3, days: 30, capacity: 40, folder: "Downloads").rule,
                       "AOM keeps the newest 40 for 30 days. One you keep always stays.")
        XCTAssertEqual(CaptureKeeping(unsaved: 3, days: 0, capacity: 100, folder: nil).rule,
                       "AOM keeps the newest 100 until you remove them. One you keep always stays.")
        XCTAssertEqual(CaptureKeeping(unsaved: 1, days: 1, capacity: 0, folder: nil).rule,
                       "History is off, so only the ones you keep stay.")
    }

    func testWhatSaveWillDoIsSaidBeforeIt() {
        let keeping = CaptureKeeping(unsaved: 5, days: 30, capacity: 40, folder: "Downloads")
        XCTAssertEqual(keeping.target(chosen: 0, unsaved: 0).title, "Choose the captures to save")
        XCTAssertEqual(keeping.target(chosen: 1, unsaved: 1).detail, "Saves to Downloads. It stays here too.")
        XCTAssertEqual(keeping.target(chosen: 4, unsaved: 2).detail, "2 of them have no file. Saves to Downloads. They stay here too.")
        XCTAssertEqual(keeping.target(chosen: 2, unsaved: 0).detail, "Each of them has its file already.")
        XCTAssertEqual(CaptureKeeping(unsaved: 2, days: 30, capacity: 40, folder: nil).target(chosen: 2, unsaved: 2).detail,
                       "Asks for the folder first. They stay here too.")
    }
}

// MARK: - Part 7: Hide Contents

@MainActor
final class ClipboardVeilTests: XCTestCase {
    private func defaults() throws -> UserDefaults {
        let name = "AOM916Veil.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        return defaults
    }

    func testItIsOffUntilSomeoneTurnsItOnAndStaysAsItWas() throws {
        let defaults = try defaults()
        let preferences = ClipboardPreferences(defaults: defaults), id = UUID()
        XCTAssertFalse(preferences.hides(id))
        preferences.hidesContents = true
        XCTAssertTrue(preferences.hides(id))
        XCTAssertTrue(ClipboardPreferences(defaults: defaults).hidesContents)
    }

    func testOneIsShownAtATimeAndTheSwitchCoversItAgain() throws {
        let preferences = ClipboardPreferences(defaults: try defaults()), first = UUID(), second = UUID()
        preferences.hidesContents = true
        preferences.show(first)
        XCTAssertFalse(preferences.hides(first))
        XCTAssertTrue(preferences.hides(second))
        preferences.show(second)
        XCTAssertTrue(preferences.hides(first))
        preferences.hidesContents = false
        preferences.hidesContents = true
        XCTAssertTrue(preferences.hides(second))
    }

    func testAHiddenNameSaysTheKindAndNothingOfTheWords() {
        let shared = ClipboardPreferences.shared, before = shared.hidesContents
        defer { shared.hidesContents = before }
        let entry = ClipboardEntry(title: "secret words", items: [[NSPasteboard.PasteboardType.string.rawValue: Data("secret words".utf8)]])
        shared.hidesContents = false
        XCTAssertEqual(ClipboardVeil.name(entry), "secret words")
        shared.hidesContents = true
        for shown in [ClipboardVeil.name(entry), ClipboardCardTitle.reader(entry), ClipboardCardTitle.header(entry),
                      String(ClipboardCardTitle.list(entry, matching: ["secret"]).characters), ClipSelectionSnapshot([entry])?.title ?? ""] {
            XCTAssertFalse(shown.localizedCaseInsensitiveContains("secret"), shown)
        }
        XCTAssertEqual(ClipboardVeil.name(entry), "Hidden Text")
    }
}

// MARK: - Part 8: a new automation read whole before it is added

@MainActor
final class NewAutomationNoteTests: XCTestCase {
    private func shortcut(_ name: String, app: String? = nil, actions: [ActionType] = [.maximizeWindow]) -> Trigger {
        var trigger = Trigger(name: name, input: .keyboardShortcut(KeyboardShortcut(keyCode: 3, modifiers: .command)), appBundleID: app)
        trigger.actions = actions.map { TriggerAction(actionType: $0) }
        return trigger
    }
    private func notes(_ draft: Trigger, _ others: [Trigger], asks: Bool = true) -> [NewAutomationNote] {
        NewAutomationNote.notes(draft, among: others, asks: asks) { $0 == "com.apple.Safari" ? "Safari" : $0 }
    }

    func testTheSameInputInTheSamePlaceIsSaidWithWhatAPressDoes() {
        let other = shortcut("Tidy")
        XCTAssertEqual(notes(shortcut("New"), [other]).map(\.text), ["“Tidy” uses this input here too. A press asks which one to run."])
        XCTAssertEqual(notes(shortcut("New"), [other], asks: false).map(\.text), ["“Tidy” uses this input here too. Both run."])
        var off = other
        off.isEnabled = false
        XCTAssertEqual(notes(shortcut("New"), [off]), [])
    }

    func testAnAppGoesBeforeEveryApp() {
        XCTAssertEqual(notes(shortcut("New", app: "com.apple.Safari"), [shortcut("Tidy")]).map(\.text),
                       ["In Safari this runs in place of “Tidy”, which is for every app."])
        XCTAssertEqual(notes(shortcut("New"), [shortcut("Tidy", app: "com.apple.Safari")]).map(\.text),
                       ["In Safari “Tidy” runs in place of this one."])
    }

    func testOneWithoutAnActionSaysThatNothingHappens() {
        XCTAssertEqual(notes(shortcut("New", actions: []), []).map(\.kind), [.empty])
        XCTAssertEqual(notes(shortcut("New", actions: [.pressAccessibilityElement]), []).map(\.kind), [.lacks])
        var typed = shortcut("New", actions: [])
        typed.input = .typedString(TypedStringSpec(abbreviation: ";addr", replacement: "Seoul"))
        XCTAssertEqual(notes(typed, []), [])
    }

    func testTheStepsGoOneByOne() {
        XCTAssertEqual(NewAutomationStage.input.next, .action)
        XCTAssertEqual(NewAutomationStage.action.next, .review)
        XCTAssertNil(NewAutomationStage.review.next)
        XCTAssertNil(NewAutomationStage.input.previous)
    }

    func testTheListSaysHowTheLastRunWent() {
        let now = Date(timeIntervalSince1970: 2_000_000), then = now.addingTimeInterval(-10)
        XCTAssertEqual(AOMAutomationRun.text(then, outcome: .ran, now: now), "Ran just now")
        XCTAssertEqual(AOMAutomationRun.text(then, outcome: .failed, now: now), "Failed, just now")
        XCTAssertNil(AOMAutomationRun.text(nil, outcome: .failed, now: now))
    }
}

// MARK: - Part 9: the windows by name

@MainActor
final class DeskWindowListTests: XCTestCase {
    private func window(_ id: Int, _ app: String, _ title: String, x: CGFloat) -> AOMDesk.Window {
        AOMDesk.Window(id: id, target: WindowManager.Target(window: AXUIElementCreateSystemWide(), pid: 0), bundleID: "app.\(app)", app: app,
                       title: title, frame: CGRect(x: x, y: 0, width: 400, height: 300), windowID: nil)
    }
    private func groups(_ windows: [AOMDesk.Window], _ query: String = "") -> [AOMDeskWindowList.Group] {
        AOMDeskWindowList.groups(windows, displays: [(1, "Built-in"), (2, "Desk")], query: query,
                                 home: { $0.frame.minX < 1000 ? 1 : 2 }, place: { _ in nil })
    }

    func testWindowsStandUnderTheirDisplayTheFrontOneFirst() {
        let found = groups([window(1, "Notes", "Plan", x: 0), window(2, "Safari", "Guide", x: 1500), window(3, "Mail", "Inbox", x: 10)])
        XCTAssertEqual(found.map(\.display), ["Built-in", "Desk"])
        XCTAssertEqual(found[0].rows.map(\.id), [3, 1])
    }

    func testTwoOfOneNameAreToldApart() {
        let found = groups([window(1, "Notes", "Plan", x: 0), window(2, "Notes", "Plan", x: 20)])[0].rows
        XCTAssertEqual(found.map(\.detail), ["Notes · 1 of 2 · 400 × 300", "Notes · 2 of 2 · 400 × 300"])
        XCTAssertEqual(groups([window(1, "Notes", "", x: 0)])[0].rows[0].title, "Notes")
    }

    func testTheSearchReadsTitleAppAndDisplay() {
        let all = [window(1, "Notes", "회의 메모", x: 0), window(2, "Safari", "Guide", x: 1500)]
        XCTAssertEqual(groups(all, "메모").flatMap(\.rows).map(\.id), [1])
        XCTAssertEqual(groups(all, "desk saf").flatMap(\.rows).map(\.id), [2])
        XCTAssertTrue(groups(all, "nothing").isEmpty)
    }

    func testAMoveThatFailedSaysOnlyWhatTheWindowSays() {
        XCTAssertEqual(AOMDesk.reason(app: "Notes", isFullScreen: true), "It is in full screen. Leave full screen, then try again.")
        XCTAssertEqual(AOMDesk.reason(app: "Notes", isFixed: true), "Notes doesn’t let this window be moved.")
        XCTAssertEqual(AOMDesk.reason(app: "Notes"), "Notes gave no reason.")
        XCTAssertEqual(AOMDesk.reason(app: "Notes", isAllowed: false, isFullScreen: true), "AOM needs Accessibility to move windows.")
    }
}

// MARK: - Part 10: how the menu bar was read

final class MenuBarReadSummaryTests: XCTestCase {
    private func summary(_ icons: Int, _ unread: Int, complete: Bool = true, reading: Bool = false, read: Bool = true) -> MenuBarReadSummary {
        MenuBarReadSummary(icons: icons, unread: unread, isComplete: complete, isReading: reading, wasRead: read)
    }

    func testAPartialReadAndAWholeOneAreToldApartInWords() {
        XCTAssertEqual(summary(18, 0).text, "All read: 18 icons")
        XCTAssertEqual(summary(18, 2).text, "Partly read: 18 icons, 2 apps not fully checked")
        XCTAssertEqual(summary(1, 1).text, "Partly read: 1 icon, 1 app not fully checked")
        XCTAssertEqual(summary(4, 0, complete: false).text, "Partly read: 4 icons, some may be missing")
        XCTAssertEqual(summary(0, 0, read: false).outcome, .never)
        XCTAssertEqual(summary(18, 2, reading: true).outcome, .reading)
    }
}

// MARK: - Part 11: what a press of a system tool does

final class SystemToolPressTests: XCTestCase {
    func testTheThreeKindsSayWhatAPressDoes() {
        XCTAssertEqual(SystemToolPress(.toggle, picks: false, isOn: true).words, "Turns off")
        XCTAssertEqual(SystemToolPress(.toggle, picks: false, isOn: false).words, "Turns on")
        XCTAssertEqual(SystemToolPress(.command, picks: false, isOn: nil).words, "Runs at once")
        XCTAssertEqual(SystemToolPress(.sheet, picks: false, isOn: nil).words, "Opens a window first")
    }

    func testASwitchWhoseStateIsNotKnownIsNotDrawnAsOne() {
        XCTAssertEqual(SystemToolPress(.toggle, picks: false, isOn: nil), .runs)
        XCTAssertEqual(SystemToolPress(.command, picks: true, isOn: nil), .opens)
    }
}
