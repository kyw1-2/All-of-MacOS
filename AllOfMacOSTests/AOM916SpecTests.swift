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
