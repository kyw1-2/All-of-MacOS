import AOMCore
@testable import AllOfMacOS
import AppKit
import XCTest

/// 9.5: copies that are dealt with by themselves.
@MainActor
final class AOM95CopyRuleTests: XCTestCase {
    private var folder: URL!
    private var defaults: UserDefaults!
    private var ran: [[(name: String, value: String)]] = []
    private var finish: ((Bool) -> Void)?
    private var starts = true

    override func setUp() {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("copies-\(UUID().uuidString)")
        defaults = UserDefaults(suiteName: "AOM95CopyRuleTests")
        defaults.removePersistentDomain(forName: "AOM95CopyRuleTests")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
        defaults.removePersistentDomain(forName: "AOM95CopyRuleTests")
    }

    private func store(_ rules: [CopyRule]) async -> (ClipboardStore, NSPasteboard) {
        let board = NSPasteboard(name: .init("AOM95.\(UUID().uuidString)"))
        let store = ClipboardStore(directory: folder, pasteboard: board)
        store.copyRules = CopyRuleStore(defaults: defaults, recipe: { PasteRecipeLibrary().recipe($0) }, run: { [unowned self] _, variables, finished in
            guard starts else { return false }
            ran.append(variables)
            finish = finished
            return true
        })
        store.copyRules.save(rules)
        await store.ready()
        return (store, board)
    }

    private func copy(_ text: String, into store: ClipboardStore, _ board: NSPasteboard) async {
        board.clearContents()
        board.setString(text, forType: .string)
        store.poll(sourceName: "Safari", sourceBundleID: "com.apple.Safari")
        await store.flush()
    }

    private let links = CopyRule(name: "Links", conditions: [.init(.kind, "link")], recipeID: PasteRecipe.builtInID(.cleanLink))

    func testALinkLosesItsTrackingOnTheClipboardAndStaysInTheHistory() async {
        let (store, board) = await store([links])
        var told: [UUID] = []
        store.onCapture = { told.append($0) }
        await copy("https://example.com/a?id=7&utm_source=news", into: store, board)
        XCTAssertEqual(board.string(forType: .string), "https://example.com/a?id=7")
        XCTAssertEqual(store.entries.map(\.text), ["https://example.com/a?id=7", "https://example.com/a?id=7&utm_source=news"])
        XCTAssertEqual(told, [store.entries[0].id], "one copy, and it is the one on the clipboard")
        let count = board.changeCount
        store.poll()
        await store.flush()
        XCTAssertEqual(board.changeCount, count, "AOM's own copy isn't dealt with again")
        XCTAssertEqual(store.entries.count, 2)
    }

    func testWhatARuleIsNotForStaysAsItIs() async {
        let (store, board) = await store([links])
        await copy("lunch at noon?utm_source=news", into: store, board)
        XCTAssertEqual(board.string(forType: .string), "lunch at noon?utm_source=news")
        await copy("https://example.com/a", into: store, board)
        XCTAssertEqual(store.entries.count, 2, "nothing to rewrite")
    }

    func testAnAutomationGetsTheCopyAndItsOwnCopiesPass() async {
        var rule = links
        rule.automationID = UUID()
        let (store, board) = await store([rule])
        await copy("https://example.com/?utm_source=a", into: store, board)
        XCTAssertEqual(ran.count, 1)
        XCTAssertEqual(ran.first?.map(\.name), ["CopiedText", "CopiedFrom"])
        XCTAssertEqual(ran.first?.map(\.value), ["https://example.com/", "Safari"])
        // The automation copies a link itself.
        await copy("https://example.com/b?utm_source=b", into: store, board)
        XCTAssertEqual(ran.count, 1)
        XCTAssertEqual(board.string(forType: .string), "https://example.com/b?utm_source=b")
        finish?(true)
        await copy("https://example.com/c", into: store, board)
        XCTAssertEqual(ran.count, 2, "the next copy is one again")
    }

    func testAnAutomationThatIsGoneHoldsUpNothing() async {
        starts = false
        var rule = links
        rule.automationID = UUID()
        let (store, board) = await store([rule])
        for number in 1...2 {
            await copy("https://example.com/\(number)?utm_source=a", into: store, board)
            XCTAssertEqual(board.string(forType: .string), "https://example.com/\(number)")
        }
    }

    func testTheFirstRuleThatDoesSomethingIsUsed() {
        let copy = SmartPinboardCandidate(kind: .text, text: "invoice", sourceName: "Mail", sourceBundleID: "com.apple.mail")
        let idle = CopyRule(name: "Nothing", conditions: [.init(.kind, "text")])
        var off = CopyRule(name: "Off", conditions: [.init(.kind, "text")], recipeID: UUID())
        off.isEnabled = false
        let mail = CopyRule(name: "Mail", conditions: [.init(.app, "Mail")], recipeID: UUID())
        let words = CopyRule(name: "Words", conditions: [.init(.textContains, "invoice")], recipeID: UUID())
        XCTAssertEqual(CopyRuleEngine.rule(for: copy, in: [idle, off, mail, words])?.name, "Mail")
        XCTAssertNil(CopyRuleEngine.rule(for: copy, in: [idle, off]))
    }

    func testARuleSaysWhatIsMissing() {
        func problem(_ rule: CopyRule) -> String? { CopyRuleEngine.problem(in: rule, recipes: PasteRecipe.builtIns, automations: []) }
        XCTAssertNil(problem(links))
        XCTAssertEqual(problem(CopyRule(name: "", conditions: [.init(.kind, "text")])), "Choose a recipe or an automation")
        XCTAssertEqual(problem(CopyRule(name: "", conditions: [.init(.app, "")], recipeID: UUID())), "“Copied From” is empty")
        XCTAssertEqual(problem(CopyRule(name: "", conditions: [.init(.kind, "text")], recipeID: UUID())), "Its recipe was deleted")
        XCTAssertEqual(problem(CopyRule(name: "", conditions: [.init(.kind, "text")], automationID: UUID(), automationName: "File it")), "“File it” was deleted")
    }

    func testTheRulesAreKeptAndBackedUp() {
        let store = CopyRuleStore(defaults: defaults)
        store.save([links])
        XCTAssertEqual(CopyRuleStore(defaults: defaults).rules, [links])
        store.save([])
        XCTAssertNil(defaults.data(forKey: CopyRuleStore.defaultsKey))
        XCTAssertTrue(PresetManager.isBackedUpSetting(CopyRuleStore.defaultsKey))
        XCTAssertNotNil(PreferenceResetRegistry.preservationReason(for: CopyRuleStore.defaultsKey))
        for template in CopyRulesSheet.templates { XCTAssertFalse(template.made().conditions.isEmpty, template.name) }
    }
}

/// 9.5: a time that passed while the Mac slept is made up for, once.
final class AOM95LateScheduleTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()
    /// A Friday, 08:00.
    private let friday = Date(timeIntervalSince1970: 1_800_000_000)
    private func at(_ day: Int, _ hour: Int, _ minute: Int, _ second: Int = 0) -> Date {
        friday.addingTimeInterval(Double(day * 86_400 + (hour - 8) * 3_600 + minute * 60 + second))
    }

    func testAMissedTimeIsToldOfOnce() {
        let id = UUID(), nine = SystemTriggerKind.daily(hour: 9, minute: 0)
        var memory = ScheduleMemory()
        func missed(_ date: Date) -> Date? { memory.missed(id, nine, now: date, calendar: calendar) }
        memory.follow(late: [id: nine], now: friday)
        XCTAssertNil(missed(at(0, 8, 59)))
        XCTAssertNil(missed(at(0, 9, 0, 30)), "that minute is on time")
        XCTAssertEqual(missed(at(3, 10, 0)), at(0, 9, 0), "asleep over a weekend: once")
        XCTAssertNil(missed(at(3, 10, 1)))
        memory.ran(id, now: at(4, 9, 0))
        XCTAssertNil(missed(at(4, 12, 0)), "it ran")
        XCTAssertNotNil(missed(at(5, 9, 1)))
    }

    func testANewOrChangedOneCountsFromNow() {
        let id = UUID()
        var memory = ScheduleMemory()
        memory.follow(late: [id: .daily(hour: 7, minute: 0)], now: friday)
        XCTAssertNil(memory.missed(id, .daily(hour: 7, minute: 0), now: at(0, 8, 5), calendar: calendar), "made an hour after it")
        let kept = memory.seen
        memory.follow(late: [id: .daily(hour: 7, minute: 0)], now: at(0, 12, 0))
        XCTAssertEqual(memory.seen, kept, "registered again as it was")
        memory.follow(late: [id: .weekly(days: [6, 2], hour: 9, minute: 0)], now: at(0, 12, 0))
        XCTAssertNil(memory.missed(id, .weekly(days: [2, 6], hour: 9, minute: 0), now: at(0, 13, 0), calendar: calendar))
        memory.follow(late: [id: .weekly(days: [2, 6], hour: 9, minute: 0)], now: at(1, 0, 0))
        XCTAssertEqual(memory.missed(id, .weekly(days: [2, 6], hour: 9, minute: 0), now: at(4, 8, 0), calendar: calendar), at(3, 9, 0), "Monday’s")
        memory.follow(late: [:], now: at(5, 0, 0))
        XCTAssertTrue(memory.seen.isEmpty)
        XCTAssertNil(memory.missed(id, .daily(hour: 9, minute: 0), now: at(9, 0, 0), calendar: calendar), "one that doesn't run late")
    }

    func testTheOptionIsKeptAndOffInOlderPresets() throws {
        var trigger = Trigger(name: "Backup", input: .systemEvent(.daily(hour: 9, minute: 0)))
        XCTAssertFalse(trigger.runsWhenMissed)
        trigger.runsWhenMissed = true
        let data = try JSONEncoder().encode(trigger)
        XCTAssertTrue(try JSONDecoder().decode(Trigger.self, from: data).runsWhenMissed)
        var older = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        older["runsWhenMissed"] = nil
        XCTAssertFalse(try JSONDecoder().decode(Trigger.self, from: JSONSerialization.data(withJSONObject: older)).runsWhenMissed)
        XCTAssertTrue(SystemTriggerKind.weekly(days: [1], hour: 1, minute: 1).isAtATime)
        XCTAssertFalse(SystemTriggerKind.everyMinutes(5).isAtATime)
    }

    func testTheMonitorWaitsAMomentAfterWaking() throws {
        let suite = "AOM95LateScheduleTests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let now = Date(), today = Calendar.current.dateComponents([.hour, .minute], from: now.addingTimeInterval(-3_600))
        let time = SystemTriggerKind.daily(hour: today.hour!, minute: today.minute!)
        var late = Trigger(name: "Late", input: .systemEvent(time)), skips = Trigger(name: "Skips", input: .systemEvent(time))
        late.runsWhenMissed = true
        skips.runsWhenMissed = false
        // As if AOM had been closed since yesterday.
        let seen = [late.id: ScheduleMemory.Seen(time: "\(today.hour!):\(today.minute!)", since: now.addingTimeInterval(-20 * 3_600))]
        defaults.set(try JSONEncoder().encode(seen), forKey: SystemTriggerMonitor.seenKey)
        var waits: [TimeInterval] = []
        let monitor = SystemTriggerMonitor(provider: Quiet(), defaults: defaults, scheduler: { delay, _ in waits.append(delay) })
        monitor.registerTriggers([late, skips])
        defer { monitor.unregisterAll() }
        XCTAssertEqual(waits, [SystemTriggerMonitor.lateDelay])
        monitor.registerTriggers([late, skips])
        monitor.tick()
        XCTAssertEqual(waits.count, 1, "once")
        let kept = try JSONDecoder().decode([UUID: ScheduleMemory.Seen].self, from: XCTUnwrap(defaults.data(forKey: SystemTriggerMonitor.seenKey)))
        XCTAssertEqual(Set(kept.keys), [late.id])
        XCTAssertGreaterThan(try XCTUnwrap(kept[late.id]?.since), now.addingTimeInterval(-60))
    }

    private final class Quiet: SystemSignalProvider {
        func start(_ needs: Set<SignalSource>, emit: @escaping (SystemSignal) -> Void) {}
        func stop() {}
    }
}
