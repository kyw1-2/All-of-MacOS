import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 8.15: Smart Rules for pinboards, Launcher Quick Look, menu bar context
/// scenes and the Workspace greeting.
@MainActor
final class AOM815Tests: XCTestCase {
    // MARK: Smart Rules (C02)

    private func clip(_ text: String?, kind: ClipboardEntry.Kind = .text, app: String? = nil,
                      bundle: String? = nil, secret: Bool = false) -> SmartPinboardCandidate {
        SmartPinboardCandidate(kind: kind, text: text, sourceName: app, sourceBundleID: bundle, isSecret: secret)
    }

    private func rule(_ conditions: [SmartPinboardCondition], all: Bool = true, on: Bool = true,
                      board: UUID = UUID()) -> SmartPinboardRule {
        SmartPinboardRule(name: "Rule", boardID: board, isEnabled: on, matchAll: all, conditions: conditions)
    }

    func testKindAppAndTextConditions() {
        XCTAssertEqual(SmartPinboardEngine.verdict(rule([.init(.kind, "link")]), clip("https://a.com", kind: .link)), .matched)
        XCTAssertEqual(SmartPinboardEngine.verdict(rule([.init(.kind, "link")]), clip("hi")), .noMatch)
        let fromFigma = rule([.init(.app, "Safari, figma")])
        XCTAssertEqual(SmartPinboardEngine.verdict(fromFigma, clip("x", app: "Figma")), .matched)
        XCTAssertEqual(SmartPinboardEngine.verdict(rule([.init(.app, "com.apple.Safari")]),
                                                   clip("x", app: "Safari", bundle: "com.apple.Safari")), .matched)
        XCTAssertEqual(SmartPinboardEngine.verdict(rule([.init(.textContains, "INVOICE")]), clip("Your invoice #42")), .matched)
    }

    func testAllAndAny() {
        let conditions: [SmartPinboardCondition] = [.init(.kind, "text"), .init(.minLength, "10")]
        XCTAssertEqual(SmartPinboardEngine.verdict(rule(conditions, all: true), clip("short")), .noMatch)
        XCTAssertEqual(SmartPinboardEngine.verdict(rule(conditions, all: false), clip("short")), .matched)
        XCTAssertEqual(SmartPinboardEngine.verdict(rule([.init(.maxLength, "3")]), clip("four")), .noMatch)
        // Re-review 04-29: counted only as far as it takes, by characters.
        XCTAssertEqual(SmartPinboardEngine.verdict(rule([.init(.maxLength, "4")]), clip("four")), .matched)
        XCTAssertEqual(SmartPinboardEngine.verdict(rule([.init(.maxLength, "\(Int.max)")]), clip("four")), .matched)
        XCTAssertEqual(SmartPinboardEngine.verdict(rule([.init(.minLength, "4")]), clip("four")), .matched)
        XCTAssertEqual(SmartPinboardEngine.verdict(rule([.init(.minLength, "5")]), clip("four")), .noMatch)
        XCTAssertEqual(SmartPinboardEngine.verdict(rule([.init(.minLength, "2")]), clip("👩‍👩‍👧")), .noMatch, "one character")
    }

    /// Re-review 04-30: File Matching Copies goes through the whole history and pins once.
    func testRulesFileTheWholeHistory() async {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("aom815-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = ClipboardStore(directory: folder)
        await store.ready() // the read of the empty folder counts as a change too, whenever it ends
        let board = store.createBoard(name: "Invoices").id
        for number in 0..<230 { store.createTextItem(number < 5 ? "Invoice \(number)" : "Something else \(number)") }
        let count = store.entries.count
        let found = await store.smartRuleMatches([rule([.init(.textContains, "invoice")], board: board)])
        XCTAssertEqual(found.count, 5, "also the oldest of \(count)")
        let before = store.revision
        XCTAssertEqual(store.pin(entryIDs: found, boardID: board), 5)
        XCTAssertEqual(store.revision, before &+ 1, "told once")
        XCTAssertEqual(store.pin(entryIDs: found, boardID: board), 0)
        XCTAssertEqual(store.entries.filter { $0.pinboardIDs.contains(board) }.count, 5)
        let left = await store.smartRuleMatches([rule([.init(.textContains, "invoice")], board: board)])
        XCTAssertTrue(left.isEmpty)
    }

    func testLinkHostsCompareWholeLabels() {
        let github = rule([.init(.linkHost, "github.com", option: true)])
        XCTAssertEqual(SmartPinboardEngine.verdict(github, clip("see https://www.github.com/a")), .matched)
        XCTAssertEqual(SmartPinboardEngine.verdict(github, clip("https://docs.github.com/x")), .matched)
        XCTAssertEqual(SmartPinboardEngine.verdict(github, clip("https://evilgithub.com/x")), .noMatch)
        let exact = rule([.init(.linkHost, "github.com", option: false)])
        XCTAssertEqual(SmartPinboardEngine.verdict(exact, clip("https://docs.github.com/x")), .noMatch)
        XCTAssertEqual(SmartPinboardEngine.verdict(github, clip("github.com without a scheme")), .noMatch)
    }

    func testPatternsFailClosedAndBounded() {
        XCTAssertEqual(SmartPinboardEngine.verdict(rule([.init(.pattern, "[unclosed")]), clip("x")), .invalidPattern)
        // 9.2 (re-review 04-6): a pattern that could hang the copy it checks.
        XCTAssertEqual(SmartPinboardEngine.verdict(rule([.init(.pattern, "(a+)+$")]), clip("aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaab")), .riskyPattern)
        XCTAssertEqual(SmartPinboardEngine.problem(in: rule([.init(.pattern, "(a+)+$")])), SmartPinboardVerdict.riskyPattern.reason)
        XCTAssertNil(SmartPinboardEngine.problem(in: rule([.init(.pattern, "^INV-[0-9]+$")])))
        XCTAssertEqual(SmartPinboardEngine.verdict(rule([.init(.pattern, String(repeating: "a", count: 300))]), clip("a")),
                       .invalidPattern)
        let email = rule([.init(.pattern, "[A-Z0-9._%+-]+@[A-Z0-9.-]+\\.[A-Z]{2,}", option: true)])
        XCTAssertEqual(SmartPinboardEngine.verdict(email, clip("write to kim@example.org")), .matched)
        let huge = String(repeating: "x", count: SmartPinboardEngine.maximumPatternTextBytes + 1)
        XCTAssertEqual(SmartPinboardEngine.verdict(email, clip(huge)), .tooLarge)
        XCTAssertNotNil(SmartPinboardEngine.problem(in: rule([])))
        XCTAssertNotNil(SmartPinboardEngine.problem(in: rule([.init(.pattern, "(")])))
        XCTAssertNil(SmartPinboardEngine.problem(in: email))
    }

    func testSecretsAndOffRulesNeverFile() {
        let any = rule([.init(.kind, "text")])
        XCTAssertEqual(SmartPinboardEngine.verdict(any, clip("sk-123", secret: true)), .secret)
        XCTAssertEqual(SmartPinboardEngine.boards(for: clip("sk-123", secret: true), rules: [any], firstMatchOnly: false), [])
        XCTAssertEqual(SmartPinboardEngine.verdict(rule([.init(.kind, "text")], on: false), clip("x")), .off)
    }

    func testOnePinboardPerItemTakesTheFirstMatch() {
        let a = UUID(), b = UUID()
        let rules = [rule([.init(.kind, "text")], board: a), rule([.init(.textContains, "x")], board: b)]
        XCTAssertEqual(SmartPinboardEngine.boards(for: clip("x"), rules: rules, firstMatchOnly: true), [a])
        XCTAssertEqual(SmartPinboardEngine.boards(for: clip("x"), rules: rules, firstMatchOnly: false), [a, b])
    }

    func testRuleStoreKeepsEachBoardsRulesAndDropsDeletedBoards() {
        let suite = "AOM815Rules.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let keep = ClipboardPinboard(name: "Keep"), gone = ClipboardPinboard(name: "Gone")
        let store = SmartPinboardRuleStore(defaults: defaults)
        store.setRules([rule([.init(.kind, "link")])], for: keep.id)
        store.setRules([rule([.init(.kind, "image")])], for: gone.id)
        XCTAssertEqual(SmartPinboardRuleStore(defaults: defaults).rules.count, 2)
        store.prune(keeping: [keep])
        let reloaded = SmartPinboardRuleStore(defaults: defaults)
        XCTAssertEqual(reloaded.rules.map(\.boardID), [keep.id])
        XCTAssertEqual(PreferenceResetRegistry.preservedKeys[SmartPinboardRuleStore.defaultsKey] != nil, true)
    }

    // MARK: Launcher Quick Look (E17)

    func testQuickLookKeys() {
        typealias Look = LauncherQuickLook
        // ⌘Y toggles wherever the keys are, when the row has a file.
        XCTAssertEqual(Look.key(code: 16, command: true, otherModifiers: false, fieldFocused: true,
                                showing: false, hasPreview: true), .toggle)
        XCTAssertNil(Look.key(code: 16, command: true, otherModifiers: false, fieldFocused: true,
                              showing: false, hasPreview: false))
        // Space types into the search field; from the list it opens the preview.
        XCTAssertNil(Look.key(code: 49, command: false, otherModifiers: false, fieldFocused: true,
                              showing: false, hasPreview: true))
        XCTAssertEqual(Look.key(code: 49, command: false, otherModifiers: false, fieldFocused: false,
                                showing: false, hasPreview: true), .toggle)
        // An open preview closes on Space or Escape before anything else.
        XCTAssertEqual(Look.key(code: 49, command: false, otherModifiers: false, fieldFocused: true,
                                showing: true, hasPreview: true), .close)
        XCTAssertEqual(Look.key(code: 53, command: false, otherModifiers: false, fieldFocused: true,
                                showing: true, hasPreview: false), .close)
        XCTAssertNil(Look.key(code: 53, command: false, otherModifiers: false, fieldFocused: true,
                              showing: false, hasPreview: true))
        XCTAssertNil(Look.key(code: 49, command: false, otherModifiers: true, fieldFocused: false,
                              showing: false, hasPreview: true))
    }

    // MARK: Menu bar context scenes (E18)

    private func context(battery: Bool? = false, percent: Int? = 80, displays: Int = 0, app: String? = nil,
                         weekday: Int = 2, minute: Int = 600) -> MenuBarSceneContext {
        MenuBarSceneContext(onBattery: battery, batteryPercent: percent, externalDisplays: displays,
                            frontBundleID: app, weekday: weekday, minute: minute)
    }

    func testScenePowerDisplayAndAppTriggers() {
        typealias E = MenuBarSceneEngine
        XCTAssertTrue(E.matches(.onBattery, context(battery: true)))
        XCTAssertFalse(E.matches(.onBattery, context(battery: nil)))
        XCTAssertTrue(E.matches(.onPowerAdapter, context(battery: false)))
        XCTAssertTrue(E.matches(.batteryAtMost(20), context(battery: true, percent: 15)))
        XCTAssertFalse(E.matches(.batteryAtMost(20), context(battery: false, percent: 15)))
        XCTAssertTrue(E.matches(.externalDisplay, context(displays: 1)))
        XCTAssertTrue(E.matches(.app(bundleID: "com.apple.dt.Xcode", name: "Xcode"), context(app: "com.apple.dt.xcode")))
    }

    func testSceneSchedulesIncludingPastMidnight() {
        typealias E = MenuBarSceneEngine
        let work = MenuBarScene.Trigger.schedule(days: [2, 3, 4, 5, 6], start: 540, end: 1080)
        XCTAssertTrue(E.matches(work, context(weekday: 2, minute: 540)))
        XCTAssertFalse(E.matches(work, context(weekday: 2, minute: 1080)))
        XCTAssertFalse(E.matches(work, context(weekday: 7, minute: 600)))
        // Friday 22:00 to 02:00 belongs to Friday: Saturday 01:00 matches, Sunday 01:00 does not.
        let night = MenuBarScene.Trigger.schedule(days: [6], start: 1320, end: 120)
        XCTAssertTrue(E.matches(night, context(weekday: 6, minute: 1400)))
        XCTAssertTrue(E.matches(night, context(weekday: 7, minute: 60)))
        XCTAssertFalse(E.matches(night, context(weekday: 1, minute: 60)))
        XCTAssertTrue(E.matches(.schedule(days: [], start: 0, end: 0), context(weekday: 4, minute: 5)))
        XCTAssertEqual(E.dayList([2, 3, 4, 5, 6]), "Weekdays")
    }

    func testFirstMatchingSceneWithALivePresetWins() {
        let battery = MenuBarScene(presetName: "Travel", trigger: .onBattery)
        let display = MenuBarScene(presetName: "Desk", trigger: .externalDisplay)
        let ghost = MenuBarScene(presetName: "Deleted", trigger: .externalDisplay)
        var off = MenuBarScene(presetName: "Desk", trigger: .onBattery); off.isEnabled = false
        let both = context(battery: true, displays: 1)
        XCTAssertEqual(MenuBarSceneEngine.winner([off, battery, display], context: both, presets: ["Travel", "Desk"])?.id, battery.id)
        XCTAssertEqual(MenuBarSceneEngine.winner([ghost, display], context: both, presets: ["Desk"])?.id, display.id)
        XCTAssertNil(MenuBarSceneEngine.winner([battery], context: context(battery: false), presets: ["Travel"]))
    }
}
