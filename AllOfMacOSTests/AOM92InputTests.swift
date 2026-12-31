import AppKit
import Carbon
import CoreMIDI
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.2 (re-review 07, 08): what drawings, mouse buttons and scrolling did
/// that their settings didn't say.
@MainActor
final class AOM92InputTests: XCTestCase {
    func testEveryStarterShapeIsRecognizedWhenItIsDrawnOnTheScreen() {
        let triggers = DrawingPatternLibrary.templates.map { template in
            var trigger = Trigger(name: template.name, input: .drawingPattern(template.name))
            trigger.drawingSamples = [template.samples]
            return trigger
        }
        for template in DrawingPatternLibrary.templates {
            // As the pointer draws it: the screen's y grows upwards.
            let stroke = template.samples.map { DrawingGestureMonitor.sample(at: CGPoint(x: 300 + $0.x * 240, y: 900 - $0.y * 240)) }
            XCTAssertEqual(DrawingRecognizer.bestMatch(stroke, among: triggers)?.name, template.name)
        }
    }

    /// 9.16: a certainty under 70% was offered, but 70% was always asked for.
    func testALowerCertaintyTakesALooserDrawing() {
        func line(to y: Double) -> [DrawingPoint] { (0...20).map { DrawingPoint(x: 1 - Double($0) / 20, y: y * Double($0) / 20) } }
        var trigger = Trigger(name: "Left", input: .drawingPattern("Left"))
        trigger.drawingSamples = [line(to: 0)]
        let slanted = line(to: 0.56) // about 60% certain
        XCTAssertNil(DrawingRecognizer.bestMatch(slanted, among: [trigger]))
        trigger.drawingCertainty = 0.5
        XCTAssertEqual(DrawingRecognizer.bestMatch(slanted, among: [trigger])?.name, "Left")
    }

    func testMouseTimingCountsFromTheNextPress() throws {
        let suite = "AOM92Input-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let monitor = MouseButtonMonitor()
        monitor.timingDefaults = defaults
        monitor.globalEnabled = { true }
        monitor.frontmostBundleID = { nil }
        var fired = 0
        monitor.onFire = { _ in fired += 1 }
        defaults.set(200, forKey: TriggerTimingSettings.mouseDragThresholdKey)
        monitor.registerEntries([Trigger(name: "Drag", input: .mouse(MouseTriggerSpec(button: 3, kind: .dragLeft)))])
        func drag(_ distance: Double, at time: TimeInterval) {
            monitor.handle(MouseInputEvent(kind: .down, button: 3, x: 500, y: 100, time: time))
            monitor.handle(MouseInputEvent(kind: .dragged, button: 3, x: 500 - distance, y: 100, time: time + 0.1))
            monitor.handle(MouseInputEvent(kind: .up, button: 3, x: 500 - distance, y: 100, time: time + 0.2))
        }
        drag(100, at: 1)
        XCTAssertEqual(fired, 0)
        defaults.set(60, forKey: TriggerTimingSettings.mouseDragThresholdKey)
        drag(100, at: 5)
        XCTAssertEqual(fired, 1)
    }

    /// With no gesture to look for, a touch still ends as the tap it was, and
    /// one that begins to matter halfway is recognized from there.
    func testATouchWithNothingBoundIsOnlyCounted() {
        func fingers(_ count: Int, dx: Float = 0) -> [TouchPoint] {
            (0..<count).map { TouchPoint(id: $0, x: 0.3 + Float($0) * 0.1 + dx, y: 0.5, size: 0.5) }
        }
        func gestures(_ frames: [[TouchPoint]], pressed: Bool = false, enabled: (Int) -> Set<TrackpadGesture> = { _ in [] }) -> [TrackpadGesture] {
            var session = ContactGestureSession()
            return frames.enumerated().flatMap { index, points in
                session.update(points, timestamp: Double(index) * 0.01, pressed: pressed, enabled: enabled(index), restTime: 0.12,
                               minVelocity: { _ in 0 })
            }
        }
        let taps: [TrackpadGesture] = [.oneFingerTap, .twoFingerTap, .threeFingerTap, .fourFingerTap, .fiveFingerTap]
        for (index, tap) in taps.enumerated() {
            let touch = Array(repeating: fingers(index + 1), count: 8) + [[]]
            XCTAssertEqual(gestures(touch), [tap])
            XCTAssertEqual(gestures(touch, pressed: true), [], "a click isn't a tap")
        }
        XCTAssertEqual(gestures(Array(repeating: fingers(2), count: 60) + [[]]), [], "held too long")
        let slide = (0..<30).map { fingers(2, dx: Float($0) * 0.012) }
        XCTAssertEqual(gestures(slide + [[]]), [])
        XCTAssertEqual(gestures(slide + [[]]) { $0 < 5 ? [] : [.twoFingerSwipeRight] }, [.twoFingerSwipeRight])
        let rest = Array(repeating: fingers(2), count: 80) + [[]]
        XCTAssertEqual(gestures(rest) { $0 < 20 ? [] : [.twoFingerLongTouch] }, [.twoFingerLongTouch])
    }

    private func wheel(_ lines: Int32) throws -> CGEvent {
        try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: lines, wheel2: 0, wheel3: 0))
    }

    /// The tap's own thread, and its answer.
    private func onInputThread<Value>(_ work: @escaping () -> Value) -> Value? {
        let answer = AOMLocked<Value?>(nil)
        let done = expectation(description: "input thread")
        AOMInputThread.shared.perform { answer.value = work(); done.fulfill() }
        wait(for: [done], timeout: 5)
        return answer.value
    }

    func testAWheelIsTurnedOverUnlessItsAppIsLeftOut() throws {
        let tap = ScrollTap(plan: ScrollTapPlan(reverse: true, policy: ScrollAppPolicy(reverseExceptions: ["com.example.map"])))
        tap.isAllowed = { true }
        tap.post = { _ in XCTFail("nothing is smoothed") }
        let event = try wheel(3)
        let lines = CGEventField.scrollWheelEventDeltaAxis1
        XCTAssertEqual(onInputThread { tap.takes(event) }, false)
        XCTAssertEqual(event.getIntegerValueField(lines), -3)
        tap.observe(.init(pid: 1, bundleID: "com.example.map"))
        XCTAssertEqual(onInputThread { tap.takes(event) }, false)
        XCTAssertEqual(event.getIntegerValueField(lines), -3, "left as it is")
        tap.follow(ScrollTapPlan(reverse: true))
        XCTAssertEqual(onInputThread { tap.takes(event) }, false)
        XCTAssertEqual(event.getIntegerValueField(lines), 3)
    }

    func testASmoothedTickIsSentOnWhole() throws {
        let tap = ScrollTap(plan: ScrollTapPlan(smooth: true))
        tap.isAllowed = { true }
        let sent = AOMLocked<[Int64]>([])
        tap.post = { event in sent.withValue { $0.append(event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1)) } }
        let event = try wheel(4)
        // A new event has the modifier keys that are down on the Mac it is made on.
        event.flags = []
        let points = event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1)
        let whole = points != 0 ? points : 40
        XCTAssertEqual(onInputThread { tap.takes(event) }, false, "no app is known to be in front")
        tap.observe(.init(pid: 1, bundleID: "com.example.editor"))
        XCTAssertEqual(onInputThread { tap.takes(event) }, true)
        let all = expectation(for: NSPredicate { _, _ in sent.value.reduce(0, +) == whole }, evaluatedWith: nil)
        wait(for: [all], timeout: 5)
        XCTAssertGreaterThan(sent.value.count, 1)
        // A tail ends with the app it belongs to.
        sent.value = []
        XCTAssertEqual(onInputThread { tap.takes(event) }, true)
        tap.observe(.init(pid: 2, bundleID: "com.example.player"))
        _ = onInputThread {}
        let count = sent.value.count
        usleep(60_000)
        XCTAssertEqual(sent.value.count, count)
    }

    func testStandardMenuItemsAreKnownInEveryLanguage() {
        let emoji = AppKitMenuTitles.titles(AppKitMenuTitles.emojiAndSymbols)
        XCTAssertTrue(AppKitMenuTitles.matches("Emoji & Symbols", emoji))
        XCTAssertTrue(AppKitMenuTitles.matches("이모티콘 및 기호", emoji), "as it was before macOS 27")
        XCTAssertTrue(AppKitMenuTitles.matches("Start Dictation…", AppKitMenuTitles.titles(AppKitMenuTitles.startDictation)))
        if Bundle(for: NSApplication.self).url(forResource: "InputManager", withExtension: "loctable") != nil {
            XCTAssertGreaterThan(emoji.count, 10)
        }
        XCTAssertFalse(AppKitMenuTitles.matches("Emoji", emoji))
    }

    func testAScheduleRemembersAcrossRegistrations() {
        var memory = ScheduleMemory()
        let morning = UUID(), often = UUID(), start = Date(timeIntervalSince1970: 1_800_000_000)
        memory.adopt([often: 30], now: start)
        XCTAssertTrue(memory.runs(morning, at: 540))
        memory.adopt([often: 30], now: start.addingTimeInterval(20 * 60))
        XCTAssertFalse(memory.runs(morning, at: 540), "the same minute, edited meanwhile")
        XCTAssertTrue(memory.runs(morning, at: 540 + 1_440), "the next day")
        XCTAssertFalse(memory.runs(often, every: 30, now: start.addingTimeInterval(29 * 60)))
        XCTAssertTrue(memory.runs(often, every: 30, now: start.addingTimeInterval(30 * 60)), "counted on through the edit")
        // Another interval counts from the change.
        memory.adopt([often: 10], now: start.addingTimeInterval(35 * 60))
        XCTAssertFalse(memory.runs(often, every: 10, now: start.addingTimeInterval(44 * 60)))
        XCTAssertTrue(memory.runs(often, every: 10, now: start.addingTimeInterval(45 * 60)))
        // Due while AOM was off: from now, not at once.
        memory.adopt([:], now: start.addingTimeInterval(46 * 60))
        memory.adopt([often: 10], now: start.addingTimeInterval(120 * 60))
        XCTAssertFalse(memory.runs(often, every: 10, now: start.addingTimeInterval(121 * 60)))
    }

    func testSavingOneAutomationLeavesTheOtherChosen() {
        let state = AppState()
        defer { state.flushPendingWrites() }
        var left = Trigger(name: "Left", input: .systemEvent(.displayChanged)), chosen = Trigger(name: "Chosen", input: .systemEvent(.displayChanged))
        state.currentPreset.triggers = [left, chosen]
        state.selectedTrigger = chosen
        left.name = "Left, saved late"
        state.updateTrigger(left)
        XCTAssertEqual(state.currentPreset.triggers.first?.name, "Left, saved late")
        XCTAssertEqual(state.selectedTrigger?.id, chosen.id)
        chosen.name = "Renamed"
        state.updateTrigger(chosen)
        XCTAssertEqual(state.selectedTrigger?.name, "Renamed")
    }

    func testAGroupsNameIsNoBusinessOfTheMonitors() {
        var group = ActivationGroup(name: "Work"), trigger = Trigger(name: "A", input: .systemEvent(.displayChanged))
        trigger.activationGroupID = group.id
        let before = MonitorBindings([trigger], groups: [group])
        group.name = "Work 2"
        XCTAssertEqual(MonitorBindings([trigger], groups: [group]), before)
        group.isEnabled = false
        XCTAssertNotEqual(MonitorBindings([trigger], groups: [group]), before)
    }

    func testTheKeyMappingIsHandedOverOnce() {
        let calls = AOMLocked<[String]>([]), owned = AOMLocked<[HIDMappingPair]>([])
        let service = InputRemapService(hidutil: { arguments in
            calls.withValue { $0.append(arguments[1]) }
            return arguments[1] == "--get" ? "" : "ok"
        }, loadOwned: { owned.value }, saveOwned: { owned.value = $0 }, loadDisplaced: { [] }, saveDisplaced: { _ in })
        let caps = [HIDKeyMapping.pair(0x39, 0x6D)], other = [HIDKeyMapping.pair(0x39, 0x29)]
        func calledAfter(_ work: () -> Void) -> Int {
            work()
            XCTAssertTrue(waitUntilIdle(service))
            return calls.value.count
        }
        XCTAssertEqual(calledAfter { service.hand([]) }, 0, "nothing was ever remapped")
        XCTAssertEqual(calledAfter { service.hand(caps) }, 2)
        XCTAssertEqual(calledAfter { service.hand(caps); service.hand(caps) }, 2, "it has them")
        XCTAssertEqual(calledAfter { service.hand(other) }, 4)
        XCTAssertEqual(calledAfter { service.forget(); service.hand(other) }, 6, "after a wake")
        XCTAssertEqual(calledAfter { service.hand([]) }, 8, "given back")
        XCTAssertEqual(owned.value, [])
    }

    private func waitUntilIdle(_ service: InputRemapService) -> Bool {
        let done = expectation(description: "queue")
        service.whenIdle { done.fulfill() }
        return XCTWaiter().wait(for: [done], timeout: 5) == .completed
    }

    /// However long a shape takes, all of it counts, its end too.
    func testASlowStrokeIsRecognizedToItsEnd() {
        var line = DrawingStroke()
        for index in 0..<3_000 { line.add(DrawingPoint(x: Double(index), y: 0)) }
        XCTAssertLessThan(line.points.count, DrawingStroke.limit)
        XCTAssertGreaterThanOrEqual(line.points.count, DrawingStroke.limit / 2)
        XCTAssertEqual(Set(zip(line.points, line.points.dropFirst()).map { $1.x - $0.x }).count, 1, "evenly apart")
        line.end(at: DrawingPoint(x: 3_000, y: 0))
        XCTAssertEqual(line.points.last?.x, 3_000)
        let triggers = DrawingPatternLibrary.templates.map { template in
            var trigger = Trigger(name: template.name, input: .drawingPattern(template.name))
            trigger.drawingSamples = [template.samples]
            return trigger
        }
        for template in DrawingPatternLibrary.templates {
            var stroke = DrawingStroke()
            for (from, to) in zip(template.samples, template.samples.dropFirst()) {
                for step in 0..<40 {
                    let part = Double(step) / 40
                    stroke.add(DrawingPoint(x: from.x + (to.x - from.x) * part, y: from.y + (to.y - from.y) * part))
                }
            }
            if let last = template.samples.last { stroke.end(at: last) }
            XCTAssertEqual(DrawingRecognizer.bestMatch(stroke.points, among: triggers)?.name, template.name)
        }
    }

    func testHintNamesAreReadOnlyForASearch() {
        var read = 0
        func names() -> [String] {
            read += 1
            return ["저장", "Cancel", "Save As…"]
        }
        var hints = ClickHintsInputState(labels: ["f", "j", "d"], searchTexts: names())
        XCTAssertEqual(hints.handle(.character("j"), modifiers: []), .act(target: 1, kind: ClickHintsClickKind(modifiers: [])))
        XCTAssertEqual(hints.handle(.character("/"), modifiers: []), .updated)
        XCTAssertEqual(hints.matches, [0, 1, 2])
        XCTAssertEqual(read, 0)
        for (letter, matches) in [("w", [0]), ("j", [0])] as [(Character, [Int])] {
            XCTAssertEqual(hints.handle(.character(letter), modifiers: []), .updated)
            XCTAssertEqual(hints.matches, matches, "the 2-Set keys of 저장")
        }
        _ = hints.handle(.backspace, modifiers: [])
        _ = hints.handle(.backspace, modifiers: [])
        _ = hints.handle(.character("a"), modifiers: [])
        XCTAssertEqual(hints.matches, [1, 2])
        XCTAssertEqual(read, 1)
    }

    /// The room a hint takes is what its letters take when they are typeset.
    func testAHintIsAsWideAsItsLetters() throws {
        let style = ClickHintsPillStyle.resolve(dark: false, increasedContrast: false, size: .large, accent: .systemBlue)
        for label in ["fj", "wmw", "ili", "10"] {
            let typeset = NSAttributedString(string: label.uppercased(), attributes: [.font: style.font, .kern: ClickHintsPillRenderer.kern])
            let size = ClickHintsPillRenderer.size(for: label, style: style)
            XCTAssertEqual(size.width, max(style.height, typeset.size().width + style.padding * 2), accuracy: 1.5, label)
            for typed in 0...1 {
                let picture = try XCTUnwrap(ClickHintsPillRenderer.image(label: label, typed: typed, highlighted: false, style: style, scale: 2))
                XCTAssertEqual(CGSize(width: picture.width, height: picture.height), CGSize(width: size.width * 2, height: size.height * 2))
            }
        }
        func blue(_ typed: Int, highlighted: Bool = false) throws -> Int {
            let picture = try XCTUnwrap(ClickHintsPillRenderer.image(label: "fj", typed: typed, highlighted: highlighted, style: style, scale: 2))
            let pixels = NSBitmapImageRep(cgImage: picture)
            var count = 0
            for x in 0..<picture.width {
                guard let color = pixels.colorAt(x: x, y: 4)?.usingColorSpace(.sRGB) else { continue }
                if color.alphaComponent > 0.9, color.blueComponent > color.redComponent + 0.3 { count += 1 }
            }
            return count
        }
        XCTAssertEqual(try blue(0), 0)
        XCTAssertGreaterThan(try blue(1), 4, "the letter typed is marked")
        XCTAssertGreaterThan(try blue(0, highlighted: true), try blue(1))
    }

    /// 07-19: what an app typed in last is stored when it changes, not at
    /// each change of app.
    func testGoingBackAndForthRemembersNothingNew() {
        let abc = "com.apple.keylayout.ABC", korean = "com.apple.inputmethod.Korean.2SetKorean"
        typealias Policy = AppInputSourcesPolicy
        var (memory, order) = Policy.remembering(abc, for: "a", in: [:], order: [], rules: [])
        (memory, order) = Policy.remembering(korean, for: "b", in: memory, order: order, rules: [])
        XCTAssertEqual(order, ["a", "b"])
        let again = Policy.remembering(abc, for: "a", in: memory, order: order, rules: [])
        XCTAssertEqual(again.memory, memory)
        XCTAssertEqual(again.order, order)
        let changed = Policy.remembering(korean, for: "a", in: memory, order: order, rules: [])
        XCTAssertEqual(changed.memory, ["a": korean, "b": korean])
        XCTAssertEqual(changed.order, ["b", "a"])
        // Past the limit the one used longest ago goes, not one in use.
        var kept: (memory: [String: String], order: [String]) = ([:], [])
        for name in ["1", "2", "3", "4", "1", "5"] {
            kept = Policy.remembering(abc, for: name, in: kept.memory, order: kept.order, rules: [], limit: 4)
        }
        XCTAssertEqual(Set(kept.order), ["3", "4", "1", "5"])
        XCTAssertEqual(Set(kept.memory.keys), Set(kept.order))
    }

    func testInputSourceRulesAreReadAgainWhenStoredAnew() throws {
        let suite = "com.kyw.allofmacos.tests.inputsources.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppInputSourcesSettings(defaults: defaults), other = AppInputSourcesSettings(defaults: defaults)
        XCTAssertEqual(settings.rules, [])
        let terminal = AppInputSourcesRule(bundleID: "com.apple.Terminal", appName: "Terminal", inputSourceID: "abc")
        settings.rules = [terminal, terminal]
        XCTAssertEqual(other.rules, [terminal])
        XCTAssertEqual(other.rules, [terminal])
        var korean = terminal
        korean.inputSourceID = "korean"
        settings.rules = [korean]
        XCTAssertEqual(other.rules, [korean])
        defaults.removeObject(forKey: AppInputSourcesSettings.rulesKey)
        XCTAssertEqual(other.rules, [])
    }

    /// 07-26: an Electron app's tree goes off after the last hints there, and
    /// only when AOM turned it on.
    func testATreeTurnedOnForHintsIsTurnedOffAfterTheLast() {
        var loans = ClickHintsLoans()
        XCTAssertFalse(loans.renew(7), "it was on before")
        XCTAssertEqual(loans, ClickHintsLoans())
        _ = loans.take(7)
        let first = loans.take(7), other = loans.take(8)
        XCTAssertTrue(loans.renew(7), "hints come up again")
        XCTAssertFalse(loans.giveBack(7, first), "they are on screen")
        let second = loans.take(7)
        XCTAssertTrue(loans.giveBack(7, second))
        XCTAssertFalse(loans.giveBack(7, second), "once")
        XCTAssertTrue(loans.giveBack(8, other))
        XCTAssertFalse(loans.renew(7))
    }

    private final class Signals: SystemSignalProvider {
        var emit: ((SystemSignal) -> Void)?
        func start(_ needs: Set<SignalSource>, emit: @escaping (SystemSignal) -> Void) { self.emit = emit }
        func stop() { emit = nil }
    }

    /// 9.2 (08-14): the pointer that moves on inside a hot corner plans
    /// nothing new, and leaving it ends the wait.
    func testAHotCornerPlansOneWakeForEachVisit() {
        let signals = Signals()
        var now = 100.0, wakes: [(delay: TimeInterval, work: () -> Void)] = []
        let monitor = SystemTriggerMonitor(provider: signals, screenFrames: { [CGRect(x: 0, y: 0, width: 1000, height: 800)] },
                                           clock: { now }, scheduler: { wakes.append((delay: $0, work: $1)) })
        monitor.registerTriggers([Trigger(name: "Corner", input: .systemEvent(.screenCornerHover(corner: .topLeft, dwellMs: 300)))])
        defer { monitor.unregisterAll() }
        func move(_ x: CGFloat, _ y: CGFloat) { signals.emit?(.pointer(CGPoint(x: x, y: y))) }
        for step in 0..<6 {
            now += 0.01
            move(CGFloat(step), 799)
        }
        XCTAssertEqual(wakes.count, 1)
        XCTAssertEqual(wakes[0].delay, 0.305, accuracy: 0.001)
        move(500, 400)
        now += 0.05
        move(2, 799)
        XCTAssertEqual(wakes.count, 2, "another visit waits anew")
        // The first visit's wake comes to nothing; the second's is the last.
        wakes[0].work()
        XCTAssertEqual(wakes.count, 2)
        now += 0.4
        wakes[1].work()
        move(3, 799)
        XCTAssertEqual(wakes.count, 2, "it ran and waits for the pointer to leave")
    }

    func testCornersAndEdgesOfTwoDisplays() {
        typealias Hover = ScreenHoverRecognizer
        let screens = [CGRect(x: 0, y: 0, width: 1000, height: 800), CGRect(x: 1000, y: 0, width: 1000, height: 800)]
        let corners: [(ScreenCorner, CGPoint)] = [(.topLeft, CGPoint(x: 2, y: 797)), (.topRight, CGPoint(x: 997, y: 797)),
                                                  (.bottomLeft, CGPoint(x: 1003, y: 2)), (.bottomRight, CGPoint(x: 1998, y: 2))]
        for (corner, point) in corners {
            for other in ScreenCorner.allCases {
                XCTAssertEqual(Hover.contains(.corner(other, dwellMs: 0), point: point, screens: screens), other == corner, "\(other) at \(point)")
            }
            for edge in ScreenEdge.allCases {
                XCTAssertFalse(Hover.contains(.edge(edge, dwellMs: 0, minDistance: 5), point: point, screens: screens), "a corner is no edge")
            }
        }
        func edge(_ edge: ScreenEdge, _ x: CGFloat, _ y: CGFloat) -> Bool {
            Hover.contains(.edge(edge, dwellMs: 0, minDistance: 5), point: CGPoint(x: x, y: y), screens: screens)
        }
        XCTAssertTrue(edge(.left, 1, 400))
        XCTAssertTrue(edge(.top, 500, 799))
        XCTAssertTrue(edge(.right, 1999, 400))
        XCTAssertFalse(edge(.right, 999, 400), "the border between the two")
        XCTAssertFalse(edge(.bottom, 500, 20))
    }

    /// 9.2 (08-18): one timer, for the next time anything is due.
    func testWhenAScheduleIsDueNext() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        let friday = Date(timeIntervalSince1970: 1_800_000_000) // 08:00
        func at(_ day: Int, _ hour: Int, _ minute: Int) -> Date {
            friday.addingTimeInterval(Double(day * 86_400 + (hour - 8) * 3_600 + minute * 60))
        }
        let id = UUID()
        var memory = ScheduleMemory()
        func next(_ kind: SystemTriggerKind, after date: Date) -> Date? { memory.next(id, kind, after: date, calendar: calendar) }
        XCTAssertEqual(next(.daily(hour: 9, minute: 0), after: at(0, 8, 59)), at(0, 9, 0))
        XCTAssertEqual(next(.daily(hour: 9, minute: 0), after: at(0, 9, 0)), at(1, 9, 0), "it ran")
        XCTAssertEqual(next(.weekly(days: [2, 4], hour: 18, minute: 30), after: friday), at(3, 18, 30), "on Monday")
        XCTAssertNil(next(.weekly(days: [], hour: 18, minute: 30), after: friday))
        XCTAssertNil(next(.screenLocked, after: friday))

        memory.adopt([id: 30], now: friday)
        XCTAssertEqual(next(.everyMinutes(30), after: at(0, 8, 10)), at(0, 8, 30))
        XCTAssertEqual(next(.everyMinutes(30), after: at(0, 8, 31)), at(0, 8, 31), "at once when it is late")
        func often(_ window: TriggerTimeWindow, after date: Date) -> Date? { next(.everyMinutesInWindow(interval: 30, window: window), after: date) }
        var work = TriggerTimeWindow(weekdays: Array(2...6), startMinute: 540, endMinute: 1_020)
        XCTAssertEqual(often(work, after: friday), at(0, 9, 0), "when it opens")
        XCTAssertEqual(often(work, after: at(0, 11, 0)), at(0, 11, 0))
        XCTAssertEqual(often(work, after: at(0, 17, 1)), at(3, 9, 0), "on Monday")
        work.firstDate = at(5, 12, 0)
        XCTAssertEqual(often(work, after: friday), at(5, 9, 0))
        work.firstDate = nil
        work.lastDate = at(0, 12, 0)
        XCTAssertNil(often(work, after: at(0, 17, 1)), "it doesn't open again")
        var night = TriggerTimeWindow(startMinute: 1_320, endMinute: 360)
        XCTAssertEqual(often(night, after: friday), at(0, 22, 0))
        XCTAssertEqual(often(night, after: at(1, 3, 0)), at(1, 3, 0))
        night.firstDate = at(5, 12, 0)
        XCTAssertEqual(often(night, after: friday), at(5, 0, 0), "the part of a night after midnight")
    }

    // MARK: Re-review 11-21

    /// A file's change is told once writing rests, and a new permission isn't one.
    @MainActor func testAFileChangeIsToldOnceWritingRests() async throws {
        XCTAssertEqual(ResilientFileWatcher.wait(first: 10, last: 10, now: 10), 0.5)
        XCTAssertNil(ResilientFileWatcher.wait(first: 10, last: 10, now: 10.5))
        XCTAssertEqual(try XCTUnwrap(ResilientFileWatcher.wait(first: 10, last: 14.875, now: 14.875)), 0.125, accuracy: 0.001)
        XCTAssertNil(ResilientFileWatcher.wait(first: 10, last: 15, now: 15), "a log written to all the time is told of too")

        let file = FileManager.default.temporaryDirectory.appendingPathComponent("AOM92-watched-\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: file) }
        try Data("a".utf8).write(to: file)
        var told = 0
        let watcher = ResilientFileWatcher(path: file.path) { told += 1 }
        watcher.start()
        defer { watcher.stop() }
        func waitForTold(_ count: Int) async throws {
            let end = Date().addingTimeInterval(10)
            while told < count, Date() < end { try await Task.sleep(nanoseconds: 20_000_000) }
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        try await Task.sleep(nanoseconds: 800_000_000)
        XCTAssertEqual(told, 0, "a permission isn't a change")
        let handle = try FileHandle(forWritingTo: file)
        for _ in 0..<20 { handle.seekToEndOfFile(); handle.write(Data("more".utf8)) }
        try handle.close()
        try await waitForTold(1)
        try await Task.sleep(nanoseconds: 800_000_000)
        XCTAssertEqual(told, 1, "many writes, one change")
        try Data("saved anew".utf8).write(to: file, options: .atomic)
        try await waitForTold(2)
        XCTAssertEqual(told, 2, "an editor's save replaces the file")
    }

    /// 15-4: the Hyper key is judged on the input thread, with nothing of main's.
    func testTheHyperKeyHoldsFourModifiersOnTheInputThread() throws {
        let hyper: CGEventFlags = [.maskCommand, .maskAlternate, .maskShift, .maskControl]
        let tap = HyperTap(sendsEscape: true)
        let escapes = AOMLocked(0)
        tap.escape = { escapes.withValue { $0 += 1 } }
        func key(_ code: Int, _ down: Bool, tagged: Bool = false) throws -> CGEvent {
            let event = try XCTUnwrap(CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(code), keyDown: down))
            event.flags = []
            if tagged { event.setIntegerValueField(.eventSourceUserData, value: SyntheticInput.selfTag) }
            return event
        }
        func passes(_ event: CGEvent) -> Bool? {
            onInputThread { tap.receive(event.type, event) != nil }
        }
        let before = try key(kVK_ANSI_A, true)
        XCTAssertEqual(passes(before), true)
        XCTAssertTrue(before.flags.isDisjoint(with: hyper))

        XCTAssertEqual(passes(try key(kVK_F18, true)), false)
        XCTAssertEqual(passes(try key(kVK_F18, true)), false, "held keys repeat")
        let own = try key(kVK_ANSI_A, true, tagged: true)
        XCTAssertEqual(passes(own), true)
        XCTAssertTrue(own.flags.isDisjoint(with: hyper), "AOM's own key")
        let during = try key(kVK_ANSI_A, true)
        XCTAssertEqual(passes(during), true)
        XCTAssertTrue(during.flags.isSuperset(of: hyper))
        XCTAssertEqual(passes(try key(kVK_F18, false)), false)
        XCTAssertEqual(escapes.value, 0, "it was used")

        XCTAssertEqual(passes(try key(kVK_F18, true)), false)
        XCTAssertEqual(passes(try key(kVK_F18, false)), false)
        XCTAssertEqual(escapes.value, 1, "tapped alone")
        tap.follow(sendsEscape: false)
        XCTAssertEqual(passes(try key(kVK_F18, true)), false)
        XCTAssertEqual(passes(try key(kVK_F18, false)), false)
        XCTAssertEqual(escapes.value, 1)
        XCTAssertFalse(tap.isValid, "never opened")
    }

    /// 15-21: a MIDI clock and a sign of life end where they come in.
    func testAMIDIClockIsNothingToHandOver() {
        func handedOver(_ packets: [[UInt8]]) -> [UInt8] {
            let size = 1024
            let raw = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: MemoryLayout<MIDIPacketList>.alignment)
            defer { raw.deallocate() }
            let list = raw.bindMemory(to: MIDIPacketList.self, capacity: 1)
            var packet = MIDIPacketListInit(list)
            for (index, data) in packets.enumerated() {
                packet = MIDIPacketListAdd(list, size, packet, MIDITimeStamp(index + 1), data.count, data)
            }
            return MIDIInputMonitor.packetBytes(list)
        }
        XCTAssertEqual(handedOver([[0xF8], [0xFE], [0xF8]]), [])
        XCTAssertEqual(handedOver([[0xB0, 7, 100], [0xF8], [8, 0xFE, 64]]), [0xB0, 7, 100, 8, 64], "also inside a message")
        var decoder = MIDIMessageDecoder()
        XCTAssertEqual(decoder.consume(handedOver([[0xB0, 7, 100], [0xF8], [8, 0xFE, 64]])),
                       [MIDIInputMessage(status: 0xB0, channel: 1, number: 7, value: 100),
                        MIDIInputMessage(status: 0xB0, channel: 1, number: 8, value: 64)])
    }

    /// 15-22: only the part of a gamepad that moved is looked at.
    func testAStickThatMovesLeavesTheButtonsAlone() {
        final class Element {}
        let button = Element(), stick = Element(), axis = Element(), unknown = Element()
        var held: Set<String> = [], looks: [String] = []
        func control(_ name: String) -> GamepadControls.Control { (name, { looks.append(name); return held.contains(name) }) }
        var controls = GamepadControls([.init(elements: [button], controls: [control("a")]),
                                        .init(elements: [stick, axis], controls: [control("up"), control("down")])])
        XCTAssertTrue(controls.changes(of: stick).isEmpty)
        XCTAssertEqual(looks, ["up", "down"])
        held = ["a", "up"]
        XCTAssertEqual(controls.changes(of: axis).map(\.name), ["up"])
        XCTAssertTrue(controls.changes(of: stick).isEmpty, "told once")
        held = ["a"]
        let changes = controls.changes(of: unknown)
        XCTAssertEqual(changes.map(\.name), ["a", "up"], "a part nobody knows")
        XCTAssertEqual(changes.map(\.pressed), [true, false])
    }

    func testADevicesOwnRepeatsAreNoNews() {
        final class Device {}
        let pedal = Device(), knob = Device()
        var values = HIDValueMemory()
        XCTAssertTrue(values.isNew(0, device: ObjectIdentifier(pedal), element: 3), "the first is news, a zero too")
        XCTAssertFalse(values.isNew(0, device: ObjectIdentifier(pedal), element: 3))
        XCTAssertTrue(values.isNew(0, device: ObjectIdentifier(pedal), element: 4))
        XCTAssertTrue(values.isNew(0, device: ObjectIdentifier(knob), element: 3))
        XCTAssertTrue(values.isNew(1, device: ObjectIdentifier(pedal), element: 3))
        values.forget(device: ObjectIdentifier(pedal))
        XCTAssertTrue(values.isNew(1, device: ObjectIdentifier(pedal), element: 3))
        XCTAssertFalse(values.isNew(0, device: ObjectIdentifier(knob), element: 3))
    }

    // MARK: Letters with another alphabet on

    func testALetterKeyIsTheSameWhateverInputSourceIsOn() {
        XCTAssertEqual(AOMKeyLetter.latin("c") { "x" }, "c")
        XCTAssertEqual(AOMKeyLetter.latin("S") { nil }, "s")
        XCTAssertEqual(AOMKeyLetter.latin("ㅊ") { "c" }, "c")
        XCTAssertEqual(AOMKeyLetter.latin("ㄸ") { "E" }, "e")
        XCTAssertEqual(AOMKeyLetter.latin("ы") { "s" }, "s")
        XCTAssertEqual(AOMKeyLetter.latin("é") { "é" }, "é", "a layout that has no other letter there")
        XCTAssertEqual(AOMKeyLetter.latin("ㅊ") { nil }, "ㅊ")
        // The arrows and F1 are characters of no alphabet.
        XCTAssertEqual(AOMKeyLetter.latin("\u{F702}") { "?" }, "\u{F702}")
        XCTAssertEqual(AOMKeyLetter.latin("\u{1B}") { "?" }, "\u{1B}")
        XCTAssertEqual(AOMKeyLetter.latin(nil) { nil }, "")
    }

    @MainActor
    func testAKeyOfAKoreanKeyboardIsReadAsAMenuReadsIt() throws {
        // As macOS makes it with 2-Set Korean on.
        for (code, korean, letter) in [(UInt16(8), "ㅊ", "c"), (14, "ㄷ", "e"), (17, "ㅅ", "t"), (1, "ㄴ", "s")] {
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: 0,
                                                       context: nil, characters: letter, charactersIgnoringModifiers: korean,
                                                       isARepeat: false, keyCode: code))
            XCTAssertEqual(AOMKeyLetter.of(event), letter)
        }
    }
}
