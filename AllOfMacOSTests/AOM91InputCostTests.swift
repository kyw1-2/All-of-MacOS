import XCTest
import AppKit
@testable import AOMCore
@testable import AllOfMacOS

/// 9.1: what a trackpad's frames, clicks and keys cost while nothing needs
/// them (survey 07-1, 07-3, 06-1 and 04-1).
final class AOM91InputCostTests: XCTestCase {
    // MARK: Trackpad frames

    /// One finger in a frame, as the pad reports it.
    private struct Finger {
        var id = 1
        var x: Float = 0.5
        var y: Float = 0.5
        var pressure: Float = 0.1
        /// 4 touches; 5 to 7 are the frames after the lift.
        var state: Int32 = 4
    }

    private func bytes(_ fingers: [Finger]) -> [UInt8] {
        var record = [UInt8](repeating: 0, count: fingers.count * TouchFrameDecoder.stride)
        record.withUnsafeMutableBytes { raw in
            for (index, finger) in fingers.enumerated() {
                let offset = index * TouchFrameDecoder.stride
                raw.storeBytes(of: Int32(finger.id), toByteOffset: offset + 16, as: Int32.self)
                raw.storeBytes(of: finger.state, toByteOffset: offset + 20, as: Int32.self)
                raw.storeBytes(of: finger.x, toByteOffset: offset + 32, as: Float.self)
                raw.storeBytes(of: finger.y, toByteOffset: offset + 36, as: Float.self)
                raw.storeBytes(of: 8, toByteOffset: offset + 60, as: Float.self)
                raw.storeBytes(of: finger.pressure, toByteOffset: offset + 64, as: Float.self)
            }
        }
        return record
    }

    /// Everything the relay hands on for `frames`, 10 ms apart.
    private func handedOn(_ frames: [[Finger]], by relay: inout TouchFrameRelay, pad: UInt = 1,
                          from start: Double = 0) -> [TouchFrameRelay.Delivery] {
        var result: [TouchFrameRelay.Delivery] = []
        for (index, frame) in frames.enumerated() {
            let record = bytes(frame)
            let step = record.withUnsafeBytes {
                relay.take(pad: pad, bytes: $0, count: frame.count, time: start + Double(index) * 0.01)
            }
            result += [step.before, step.now].compactMap { $0 }
        }
        return result
    }

    private func move(_ count: Int, from x: Float = 0.2, by step: Float = 0.005) -> [[Finger]] {
        (0..<count).map { [Finger(x: x + Float($0) * step)] }
    }

    func testMovingThePointerStaysOffTheMainQueue() throws {
        var relay = TouchFrameRelay()
        relay.followsOneFinger = false
        let sent = handedOn(move(100) + [[], [], []], by: &relay)
        // The landing, the place it got to and the lift: 3 frames of 103.
        XCTAssertEqual(sent.map { $0.touch?.contacts.count }, [1, 1, 0])
        XCTAssertEqual(try XCTUnwrap(sent[0].touch?.contacts.first?.x), 0.2, accuracy: 1e-5)
        XCTAssertEqual(try XCTUnwrap(sent[1].touch?.contacts.first?.x), 0.695, accuracy: 1e-5)
        XCTAssertEqual(sent.map(\.time), [0, 0.99, 1.0])
    }

    func testATriggerOrTheTouchDisplayGetsEveryFrame() {
        var relay = TouchFrameRelay()
        XCTAssertTrue(relay.followsOneFinger, "until told otherwise, nothing is held back")
        XCTAssertEqual(handedOn(move(100) + [[], []], by: &relay).count, 101)
    }

    func testAPressIsToldAndFollowed() {
        var relay = TouchFrameRelay()
        relay.followsOneFinger = false
        var frames = move(30)
        for index in 10..<20 { frames[index][0].pressure = 1 }
        let sent = handedOn(frames + [[]], by: &relay)
        // Landing; place before the press; ten pressed; the release; place; lift.
        XCTAssertEqual(sent.count, 1 + 1 + 10 + 1 + 1 + 1)
        XCTAssertEqual(sent.filter { ($0.touch?.contacts.first?.pressure ?? 0) >= TouchFrameDecoder.pressPressure }.count, 10)
    }

    func testATouchThatHadTwoFingersIsFollowedToItsEnd() {
        var relay = TouchFrameRelay()
        relay.followsOneFinger = false
        let one = move(20)
        let two: [[Finger]] = (0..<20).map { [Finger(id: 1, x: 0.3), Finger(id: 2, x: 0.5 + Float($0) * 0.001)] }
        let sent = handedOn(one + two + move(20) + [[]], by: &relay)
        // Landing and last place, then all forty and the lift.
        XCTAssertEqual(sent.count, 2 + 20 + 20 + 1)
        // Once every finger is up, the next touch is a pointer move again.
        XCTAssertEqual(handedOn(move(50), by: &relay, from: 10).count, 1)
    }

    func testAPadThatKeepsSendingAfterTheLiftIsHeardOnce() {
        var relay = TouchFrameRelay()
        relay.followsOneFinger = false
        // The lift goes 4, 5, 6, 7, then empty frames.
        let lift = [[Finger(state: 5)], [Finger(state: 6)], [Finger(state: 7)], [], [], []]
        XCTAssertEqual(handedOn([[Finger()]] + lift, by: &relay).map { $0.touch?.contacts.count }, [1, 0])
    }

    func testPadsAreFollowedApartAndAFreshStartForgets() {
        var relay = TouchFrameRelay()
        relay.followsOneFinger = false
        XCTAssertEqual(handedOn(move(10), by: &relay, pad: 1).count, 1)
        XCTAssertEqual(handedOn(move(10), by: &relay, pad: 2).count, 1)
        relay.reset()
        XCTAssertEqual(handedOn(move(10), by: &relay, pad: 1, from: 1).count, 1)
    }

    func testAFrameTheDecoderRefusesIsStillCounted() {
        var relay = TouchFrameRelay()
        relay.followsOneFinger = false
        let sent = handedOn([[Finger(state: 9)]], by: &relay)
        XCTAssertEqual(sent.count, 1)
        XCTAssertNil(sent[0].touch)
    }

    /// The gestures of two and more fingers come out the same whether the
    /// frames of the finger that landed first were held back or not.
    func testGesturesOfMoreFingersAreTheSame() {
        let enabled: Set<TrackpadGesture> = [.twoFingerTap, .threeFingerTap, .twoFingerSwipeRight, .twoFingerPinchOut,
                                             .twoFingerLongTouch, .releaseLastFingerAfter1, .twoFingerTouchStart]
        func gestures(_ sent: [TouchFrameRelay.Delivery]) -> [TrackpadGesture] {
            var session = ContactGestureSession()
            return sent.flatMap { frame -> [TrackpadGesture] in
                session.update(frame.touch?.contacts ?? [], timestamp: frame.time, pressed: false, enabled: enabled,
                               restTime: 0.12, minVelocity: { _ in 0 })
            }
        }
        func pair(_ dx: Float = 0) -> [Finger] { [Finger(id: 1, x: 0.3 + dx), Finger(id: 2, x: 0.5 + dx)] }
        func held(_ frame: [Finger], _ count: Int) -> [[Finger]] { Array(repeating: frame, count: count) }
        let up: [[Finger]] = [[]]
        let one: [[Finger]] = [[Finger(id: 1, x: 0.3)]]
        let three: [Finger] = pair() + [Finger(id: 3, x: 0.7)]
        let slide: [[Finger]] = (0..<20).map { pair(Float($0) * 0.012) }
        var streams: [String: [[Finger]]] = [:]
        streams["tap after a move"] = move(40) + held(pair(), 8) + one + up
        streams["swipe"] = move(5) + slide + up
        streams["hold"] = held(pair(), 70) + up
        streams["three"] = move(12) + held(three, 6) + held(pair(), 1) + up
        streams["pointer only"] = move(60) + up
        for (name, frames) in streams {
            var all = TouchFrameRelay(), few = TouchFrameRelay()
            few.followsOneFinger = false
            XCTAssertEqual(gestures(handedOn(frames, by: &few)), gestures(handedOn(frames, by: &all)), name)
        }
        var relay = TouchFrameRelay()
        XCTAssertEqual(gestures(handedOn(streams["tap after a move"] ?? [], by: &relay)), [.twoFingerTouchStart, .twoFingerTap])
    }

    /// A new gesture of a single finger has to be named in `followsOneFinger`,
    /// or it never sees the finger move.
    func testEveryOneFingerGestureFollowsTheFinger() {
        let single = ["1 Finger", "TipTap", "Circle", "Draw", "Left Edge", "Right Edge", "Corner", "Middle Click", "Single Finger"]
        for gesture in TrackpadGesture.allCases {
            XCTAssertEqual(gesture.followsOneFinger, single.contains { gesture.rawValue.hasPrefix($0) }, gesture.rawValue)
        }
    }

    func testOnlyTheEventsATriggerNeedsAreAskedFor() {
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp]
        XCTAssertEqual(TrackpadMonitor.monitoredEvents(for: [], rawStream: true), [])
        XCTAssertEqual(TrackpadMonitor.monitoredEvents(for: [], rawStream: false), [])
        XCTAssertEqual(TrackpadMonitor.monitoredEvents(for: [.threeFingerSwipeUp], rawStream: true), clicks)
        XCTAssertEqual(TrackpadMonitor.monitoredEvents(for: [.scrollUp], rawStream: true), clicks.union(.scrollWheel))
        XCTAssertEqual(TrackpadMonitor.monitoredEvents(for: [.twoFingerPressDragLeft], rawStream: true),
                       clicks.union([.leftMouseDragged, .rightMouseDragged]))
        // Without the raw stream the system's own events stand in for it.
        XCTAssertEqual(TrackpadMonitor.monitoredEvents(for: [.threeFingerSwipeUp], rawStream: false),
                       clicks.union([.scrollWheel, .magnify, .rotate]))
    }

    // MARK: Text Actions' look at a click

    /// An app's elements by name, and how often each was asked.
    private final class App {
        var parents: [String: String] = [:]
        var roles: [String: String] = [:]
        var texts: [String: String] = [:]
        /// Elements that don't answer the first time.
        var slow: Set<String> = []
        private(set) var asked: [String] = []
        private(set) var askedForText: [String] = []

        func memo() -> TextSelectionMemo<String> {
            TextSelectionMemo(context: { [self] node in
                asked.append(node)
                var attributes = TextSelectionAttributes()
                attributes.role = roles[node]
                if slow.remove(node) != nil { attributes.role = nil }
                attributes.isBlocked = attributes.role == nil
                if roles[node] == "AXSecureTextField" { attributes.subrole = kAXSecureTextFieldSubrole as String }
                return (attributes, parents[node])
            }, selection: { [self] node, attributes in
                askedForText.append(node)
                var attributes = attributes
                attributes.selectedText = texts[node]
                return (attributes, true)
            })
        }

        func look(from node: String, _ memo: TextSelectionMemo<String>) -> (attributes: TextSelectionAttributes, node: String) {
            TextSelectionReader.probe(start: node, metadata: memo.metadata, selection: memo.selection, parent: memo.parent)
        }
    }

    private func editor() -> App {
        let app = App()
        app.parents = ["text": "scroll", "scroll": "split", "split": "window", "label": "header", "header": "split"]
        app.roles = ["text": "AXTextArea", "scroll": "AXScrollArea", "split": "AXSplitGroup", "window": "AXWindow",
                     "label": "AXStaticText", "header": "AXGroup"]
        app.texts = ["text": "picked"]
        return app
    }

    func testAClickOnTheFocusedTextAsksEveryElementOnce() {
        let app = editor()
        let memo = app.memo()
        let focused = app.look(from: "text", memo), pointed = app.look(from: "text", memo)
        XCTAssertEqual(app.asked, ["text", "scroll", "split", "window"])
        XCTAssertEqual(app.askedForText, ["text"])
        XCTAssertEqual(focused.attributes.selectedText, "picked")
        XCTAssertEqual(pointed.attributes, focused.attributes)
    }

    func testAClickElsewhereAsksOnlyWhatIsNew() {
        let app = editor()
        let memo = app.memo()
        _ = app.look(from: "text", memo)
        let pointed = app.look(from: "label", memo)
        XCTAssertEqual(app.asked, ["text", "scroll", "split", "window", "label", "header"])
        XCTAssertEqual(pointed.attributes.role, "AXStaticText")
        XCTAssertTrue(pointed.attributes.isVerifiedContext)
    }

    func testAnElementThatDidNotAnswerIsAskedAgain() {
        let app = editor()
        app.slow = ["scroll"]
        let memo = app.memo()
        XCTAssertTrue(app.look(from: "text", memo).attributes.isBlocked)
        XCTAssertFalse(app.look(from: "text", memo).attributes.isBlocked)
        XCTAssertEqual(app.asked, ["text", "scroll", "scroll", "split", "window"])
    }

    func testAPasswordFieldIsNeverAskedForItsText() {
        let app = editor()
        app.roles["text"] = "AXSecureTextField"
        XCTAssertTrue(app.look(from: "text", app.memo()).attributes.isBlocked)
        XCTAssertEqual(app.askedForText, [])
        XCTAssertEqual(app.asked, ["text"])
    }

    // MARK: Keys

    private func down(_ code: UInt16, _ flags: CGEventFlags = [], text: String? = nil, isRepeat: Bool = false) -> KeyTapKey {
        KeyTapKey(kind: .down, keyCode: code, flags: flags, isRepeat: isRepeat, text: text)
    }

    func testTypingNeverWaitsForTheMainThread() {
        let plan = KeyTapPlan()
        // a, Return, Space, Delete, ⇧a, an arrow (macOS marks it with fn).
        for key in [down(0), down(36), down(49), down(51), down(0, .maskShift), down(123, [.maskSecondaryFn, .maskNumericPad])] {
            XCTAssertEqual(plan.route(key), .pass)
        }
        XCTAssertEqual(plan.route(KeyTapKey(kind: .up, keyCode: 0)), .pass)
        XCTAssertEqual(plan.route(KeyTapKey(kind: .modifiers, keyCode: 55, flags: .maskCommand)), .pass)
    }

    /// 9.2: a bound chord is judged on the tap's thread; one nothing is bound
    /// to goes on, and only a copy is told of.
    func testOnlyWhatIsBoundIsJudged() {
        let plan = KeyTapPlan(bound: [KeyTapChord(keyCode: 49, modifiers: CGEventFlags.maskAlternate.rawValue),
                                      KeyTapChord(keyCode: 96, modifiers: 0), KeyTapChord(keyCode: 10, modifiers: 0)])
        // ⌥Space, F5 (macOS marks it with fn), a key bound on its own, and Esc.
        for key in [down(49, .maskAlternate), down(96, .maskSecondaryFn), down(10), down(53)] {
            XCTAssertEqual(plan.route(key), .judge, "\(key.keyCode)")
        }
        // ⌥⇧Space, ⌃→, ⌘A, fn+E, F6: nothing in AOM wants them.
        for key in [down(49, [.maskAlternate, .maskShift]), down(124, [.maskControl, .maskSecondaryFn]), down(0, .maskCommand),
                    down(14, .maskSecondaryFn), down(97, .maskSecondaryFn)] {
            XCTAssertEqual(plan.route(key), .pass, "\(key.keyCode)")
        }
        XCTAssertEqual(plan.route(down(8, .maskCommand)), .tell, "⌘C: the clipboard history looks right after")
        XCTAssertEqual(plan.route(down(7, [.maskCommand, .maskShift])), .tell)
        XCTAssertEqual(plan.route(down(8, [.maskCommand, .maskAlternate])), .pass)
        XCTAssertEqual(plan.route(down(49, .maskAlternate, isRepeat: true)), .pass, "the repeat of a press that went on")
        // Mission Control's W and the window switcher's arrows.
        XCTAssertEqual(KeyTapPlan().route(down(13), takesEveryKey: true), .ask)
    }

    func testOnlyAnAbbreviationsLastLetterIsAsked() {
        let plan = KeyTapPlan(abbreviationEnds: ["r"])
        XCTAssertEqual(plan.route(down(0, text: "a")), .tell)
        XCTAssertEqual(plan.route(down(15, .maskShift, text: "R")), .ask)
        XCTAssertEqual(KeyTapPlan().route(down(0, text: "a"), followsTyping: true), .tell)
        let sequences = KeyTapPlan(followsSequences: true)
        XCTAssertEqual(sequences.route(down(0)), .tell)
        XCTAssertEqual(sequences.route(KeyTapKey(kind: .up, keyCode: 0)), .tell)
        XCTAssertEqual(sequences.route(KeyTapKey(kind: .modifiers, keyCode: 55)), .tell)
    }

    func testTheRestOfATakenPressReachesNoApp() {
        let space = down(49, .maskAlternate)
        var filter = KeyTapFilter(plan: KeyTapPlan(bound: [KeyTapChord(space)]))
        XCTAssertEqual(filter.step(space), .judge)
        filter.answered(space, mine: true)
        XCTAssertEqual(filter.step(down(49, isRepeat: true)), .keep)
        // ⌥ was let go first: the up is still AOM's.
        XCTAssertEqual(filter.step(KeyTapKey(kind: .up, keyCode: 49)), .keep)
        XCTAssertEqual(filter.step(down(49)), .pass)
        // Not AOM's: its up goes on.
        filter.answered(down(8, .maskCommand), mine: false)
        XCTAssertEqual(filter.step(KeyTapKey(kind: .up, keyCode: 8)), .pass)
    }

    func testAPressAfterALostReleaseIsAskedAgain() {
        var filter = KeyTapFilter(plan: KeyTapPlan())
        filter.answered(down(0, .maskCommand), mine: true)
        XCTAssertEqual(filter.step(down(0)), .ask, "main still holds the old press")
        filter.answered(down(0), mine: false)
        XCTAssertEqual(filter.step(KeyTapKey(kind: .up, keyCode: 0)), .pass)
    }

    func testAQuestionMainNeverBeganIsDropped() {
        let late = KeyTapQuestion()
        XCTAssertFalse(late.wait(0.01))
        XCTAssertFalse(late.begin(), "the key went on, so nothing acts on it")

        let answered = KeyTapQuestion()
        XCTAssertTrue(answered.begin())
        answered.finish(true)
        XCTAssertTrue(answered.wait(0.01))

        // Begun in time and finished a little late: the answer counts.
        let slow = KeyTapQuestion()
        XCTAssertTrue(slow.begin())
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) { slow.finish(false) }
        XCTAssertFalse(slow.wait(0.5))
    }

    /// 9.2: main began and is still at it: it is acting on the key, so the
    /// app must not get it as well.
    func testAKeyMainIsActingOnGoesToNoApp() {
        let stuck = KeyTapQuestion()
        XCTAssertTrue(stuck.begin())
        XCTAssertTrue(stuck.wait(0.01))
    }

    private func trigger(_ name: String, _ code: UInt16, _ modifiers: NSEvent.ModifierFlags, app: String? = nil,
                         group: UUID? = nil) -> Trigger {
        var trigger = Trigger(name: name, input: .keyboardShortcut(KeyboardShortcut(keyCode: code, modifiers: modifiers)))
        trigger.appBundleID = app
        trigger.activationGroupID = group
        return trigger
    }

    func testThePlanFollowsTheTriggers() {
        let triggers = [trigger("Chord", 49, .option), trigger("Alone", 123, .function),
                        Trigger(name: "Snippet", input: .typedString(TypedStringSpec(abbreviation: ";aDDr", replacement: "address")))]
        let f13 = KeyboardShortcut(keyCode: 105, modifiers: .function), pause = KeyboardShortcut(keyCode: 35, modifiers: [.command, .option])
        let page = KeyboardMonitor.page(for: triggers, builtins: [f13], asks: [pause])
        let plan = KeyboardMonitor.tapPlan(for: triggers, page: page)
        XCTAssertEqual(plan.bound, Set([KeyboardShortcut(keyCode: 49, modifiers: .option), KeyboardShortcut(keyCode: 123, modifiers: .function),
                                        f13, pause].map(KeyTapChord.init)))
        XCTAssertEqual(plan.abbreviationEnds, ["r"])
        let sequence = Trigger(name: "Sequence", input: .keySequence([KeySequenceStroke(keyCode: 0, modifiers: 0)]))
        XCTAssertTrue(KeyboardMonitor.tapPlan(for: [sequence], page: KeyboardMonitor.page(for: [sequence])).followsSequences)
    }

    // MARK: Whose a chord is

    /// A book whose moment the test decides.
    private func book(_ page: KeyChordBook.Page, front: String? = "com.apple.Safari", isOn: Bool = true, allowed: Bool = true,
                      recording: Bool = false, escape: Bool = false) -> KeyChordBook {
        let book = KeyChordBook(now: .init(recordsShortcut: { recording }, isOn: { isOn }, allowsTriggers: { allowed },
                                           front: { front }, escapeCloses: { escape }))
        book.write { $0 = page }
        return book
    }

    func testABoundChordIsAOMsWithoutTheMainThread() {
        let page = KeyboardMonitor.page(for: [trigger("Everywhere", 49, .option), trigger("Safari", 17, .command, app: "com.apple.Safari")],
                                        builtins: [KeyboardShortcut(keyCode: 9, modifiers: [.command, .shift])])
        XCTAssertEqual(book(page).judge(down(49, .maskAlternate)), .mine(app: "com.apple.Safari"))
        XCTAssertEqual(book(page).judge(down(17, .maskCommand)), .mine(app: "com.apple.Safari"))
        XCTAssertEqual(book(page, front: "com.apple.Terminal").judge(down(17, .maskCommand)), .theirs, "bound in Safari only")
        XCTAssertEqual(book(page).judge(down(9, [.maskCommand, .maskShift])), .mine(app: "com.apple.Safari"))
        XCTAssertEqual(book(page, isOn: false).judge(down(9, [.maskCommand, .maskShift])), .theirs, "AOM is off")
        XCTAssertEqual(book(page, recording: true).judge(down(49, .maskAlternate)), .theirs, "a shortcut is being recorded")
        // A paused keyboard runs none of the person's bindings; AOM's own stay.
        XCTAssertEqual(book(page, allowed: false).judge(down(49, .maskAlternate)), .theirs)
        XCTAssertEqual(book(page, allowed: false).judge(down(9, [.maskCommand, .maskShift])), .mine(app: "com.apple.Safari"))
    }

    func testMainIsAskedOnlyWhatOnlyMainKnows() {
        var group = ActivationGroup(name: "At my desk")
        group.appliesToAllApps = true
        let grouped = [trigger("Grouped", 49, .option, group: group.id)]
        XCTAssertEqual(book(KeyboardMonitor.page(for: grouped, groups: [group])).judge(down(49, .maskAlternate)),
                       .mine(app: "com.apple.Safari"), "a plain group is only a list of apps")
        group.conditions = ActivationConditions(minimumDisplayCount: 2)
        XCTAssertEqual(book(KeyboardMonitor.page(for: grouped, groups: [group])).judge(down(49, .maskAlternate)), .ask, "its condition counts displays")

        let pause = KeyboardShortcut(keyCode: 35, modifiers: [.command, .option])
        XCTAssertEqual(book(KeyboardMonitor.page(for: [], asks: [pause])).judge(down(35, [.maskCommand, .maskAlternate])), .ask)
        var secure = KeyboardMonitor.page(for: [trigger("Everywhere", 49, .option)])
        secure.secureInput = true
        XCTAssertEqual(book(secure).judge(down(49, .maskAlternate)), .ask, "a hot key may stand in for it")
    }

    func testEscGoesOnUnlessSomethingClosesWithIt() {
        let page = KeyboardMonitor.page(for: [])
        XCTAssertEqual(book(page).judge(down(53)), .theirs)
        XCTAssertEqual(book(page, escape: true).judge(down(53)), .ask)
        XCTAssertFalse(KeyTap.escapeCloses)
        KeyTap.set(.clipboardPanel, takesKeys: true)
        XCTAssertTrue(KeyTap.escapeCloses)
        KeyTap.set(.clipboardPanel, takesKeys: false)
    }

    func testEverySnapHotkeyIsAsked() {
        let possible = Set(SwishSnap.possibleHotkeys.map(KeyTapChord.init))
        for scheme in SwishSnap.HotkeyScheme.allCases {
            guard let keys = scheme.keyCodes else { continue }
            for code in [keys.left, keys.right, keys.up, keys.down] {
                XCTAssertTrue(possible.contains(KeyTapChord(down(code, [.maskControl, .maskAlternate]))))
                XCTAssertTrue(possible.contains(KeyTapChord(down(code, [.maskControl, .maskAlternate, .maskCommand, .maskSecondaryFn]))))
            }
        }
        XCTAssertFalse(possible.contains(KeyTapChord(down(0, .maskCommand))))
    }

    /// A key that went on is looked at and never acted on, whatever a change
    /// of app or binding would make of it by then.
    func testAKeyAnAppGotRunsNothing() {
        let monitor = KeyboardMonitor(systemMonitoringEnabled: false, builtinHandler: { _, _ in XCTFail("told only"); return true })
        var fired = 0
        monitor.onFire = { _ in fired += 1 }
        monitor.registeredTriggers = [trigger("Everywhere", 49, .option)]
        XCTAssertFalse(monitor.handleInput(keyCode: 49, modifiers: .option, isDown: true, standing: .told))
        XCTAssertFalse(monitor.handleInput(keyCode: 49, modifiers: .option, isDown: false, standing: .told))
        XCTAssertEqual(fired, 0)
        XCTAssertTrue(monitor.handleInput(keyCode: 49, modifiers: .option, isDown: true, standing: .taken, app: "com.apple.Safari"))
        XCTAssertEqual(fired, 1)
    }

    func testABuiltInShortcutOnAFunctionKeyMatches() {
        var seen: [NSEvent.ModifierFlags] = []
        let monitor = KeyboardMonitor(systemMonitoringEnabled: false, builtinHandler: { _, modifiers in seen.append(modifiers); return true })
        XCTAssertTrue(monitor.handleInput(keyCode: 96, modifiers: [.function, .shift], isDown: true))
        XCTAssertEqual(seen, [.shift], "macOS marks F5 with fn; the shortcut is ⇧F5")
    }

    // MARK: Drags after a snap

    /// Only a press on a snapped window's title bar listens to the drag.
    func testAPressAwayFromASnappedTitleBarHearsNoDrag() {
        let snapped = CGRect(x: 0, y: 25, width: 800, height: 900)
        let frames = [(original: CGRect(x: 200, y: 200, width: 600, height: 400), snapped: snapped)]
        func presses(_ x: CGFloat, _ y: CGFloat) -> Bool {
            TitleBarWindowSnap.pressesSnappedTitleBar(CGPoint(x: x, y: y), frames: frames)
        }
        XCTAssertTrue(presses(400, 25))
        XCTAssertTrue(presses(400, 25 + SwishSnap.toolbarBand))
        XCTAssertFalse(presses(400, 26 + SwishSnap.toolbarBand), "text in the window")
        XCTAssertFalse(presses(801, 30), "beside it")
        XCTAssertFalse(presses(400, 10), "the menu bar")
        XCTAssertFalse(TitleBarWindowSnap.pressesSnappedTitleBar(CGPoint(x: 400, y: 30), frames: [(snapped, snapped)]),
                       "nothing to go back to")
    }

    // MARK: The tap itself, where macOS lets the tests have one

    /// Notes when a key comes out behind every other tap, and keeps the ones
    /// pressed here. 9.3.1: on a person's Mac an "a" and two chords went to
    /// the app in front.
    private final class Watcher: @unchecked Sendable {
        /// What the keys pressed here carry.
        static let tag: Int64 = 0x414F_4D39_31
        private let lock = NSLock()
        private var times: [UInt16: [TimeInterval]] = [:]
        private var port: CFMachPort?

        func times(of code: UInt16) -> [TimeInterval] { lock.lock(); defer { lock.unlock() }; return times[code] ?? [] }

        func start() -> Bool {
            let mask: CGEventMask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue)
            port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .defaultTap,
                                     eventsOfInterest: mask, callback: { _, type, event, context in
                guard type == .keyDown || type == .keyUp, event.getIntegerValueField(.eventSourceUserData) == Watcher.tag else {
                    return .passUnretained(event)
                }
                if type == .keyDown, let context {
                    let watcher = Unmanaged<Watcher>.fromOpaque(context).takeUnretainedValue()
                    let code = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
                    watcher.lock.lock()
                    watcher.times[code, default: []].append(ProcessInfo.processInfo.systemUptime)
                    watcher.lock.unlock()
                }
                return nil
            }, userInfo: Unmanaged.passUnretained(self).toOpaque())
            guard let port, let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0) else { return false }
            let thread = Thread {
                CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
                CGEvent.tapEnable(tap: port, enable: true)
                CFRunLoopRun()
            }
            thread.start()
            return true
        }

        func stop() { if let port { CFMachPortInvalidate(port) } }
    }

    private func press(_ code: UInt16, _ flags: CGEventFlags = []) -> TimeInterval {
        let posted = ProcessInfo.processInfo.systemUptime
        for down in [true, false] {
            guard let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down) else { continue }
            event.flags = flags
            event.setIntegerValueField(.eventSourceUserData, value: Watcher.tag)
            event.post(tap: .cghidEventTap)
        }
        return posted
    }

    func testKeysPassABusyMainThread() throws {
        var heard: [KeyTapKey] = []
        let letter: UInt16 = 0, bound: UInt16 = 105, free: UInt16 = 107, asked: UInt16 = 113 // a, ⌘F13, ⌘F14, ⌘F15
        let command = CGEventFlags.maskCommand.rawValue
        let plan = KeyTapPlan(bound: [KeyTapChord(keyCode: bound, modifiers: command), KeyTapChord(keyCode: asked, modifiers: command)])
        let watcher = Watcher()
        guard watcher.start() else { throw XCTSkip("no second tap here") }
        defer { watcher.stop() }
        Thread.sleep(forTimeInterval: 0.2)
        // Asked before AOM's tap is there: a key the tap held back was taken
        // for a Mac that lets the tests press none (9.3.1).
        let probe: UInt16 = 106 // F16
        let pressed = press(probe)
        while watcher.times(of: probe).isEmpty, ProcessInfo.processInfo.systemUptime - pressed < 0.5 { usleep(5_000) }
        guard !watcher.times(of: probe).isEmpty else { throw XCTSkip("the tests can't press keys here") }
        guard let tap = KeyTap(plan: plan, ignoring: SyntheticInput.selfTag, followsTyping: { false },
                               judge: { $0.keyCode == bound ? .mine(app: "test") : .ask },
                               answer: { key in if key.kind == .down { heard.append(key) }; return true }, lost: {}) else {
            throw XCTSkip("macOS gives the tests no keyboard tap here")
        }
        defer { tap.invalidate() }
        Thread.sleep(forTimeInterval: 0.2)

        // Main is busy: a letter and a chord nothing is bound to come out at once.
        for (code, flags) in [(letter, CGEventFlags()), (free, .maskCommand)] {
            let posted = press(code, flags)
            while watcher.times(of: code).isEmpty, ProcessInfo.processInfo.systemUptime - posted < 0.5 { usleep(5_000) }
            let typed = try XCTUnwrap(watcher.times(of: code).first, "held back while main was busy")
            XCTAssertLessThan(typed - posted, 0.25)
        }

        // A bound chord is AOM's at once: no app gets it, and main runs it
        // once, when it is free.
        _ = press(bound, .maskCommand)
        // One only main can answer for waits, but not for ever, and nothing
        // acts on it later.
        let posted = press(asked, .maskCommand)
        Thread.sleep(forTimeInterval: 1.2)
        let late = try XCTUnwrap(watcher.times(of: asked).first, "the chord went on without an answer")
        XCTAssertGreaterThan(late - posted, 0.4)
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        XCTAssertEqual(heard.map(\.keyCode), [bound])
        XCTAssertEqual(heard.first?.app, "test")
        XCTAssertEqual(watcher.times(of: bound).count, 0)

        // Main is free: the question is answered, and no app sees the chord.
        _ = press(asked, .maskCommand)
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        XCTAssertEqual(heard.map(\.keyCode), [bound, asked])
        XCTAssertEqual(watcher.times(of: asked).count, 1)
    }

    /// 9.2 (08-11): frames that wait for a busy main thread share one trip,
    /// and those between two others of the same touch make room.
    func testFramesThatWaitShareATrip() {
        func pair(_ x: Float, pressure: Float = 0.1) -> [Finger] { [Finger(id: 1, x: x, pressure: pressure), Finger(id: 2, x: x + 0.2)] }
        var relay = TouchFrameRelay(), queue = TouchFrameQueue()
        let scroll: [[Finger]] = (0..<30).map { pair(0.2 + Float($0) * 0.01) }
        let pressed: [[Finger]] = (0..<5).map { pair(0.5 + Float($0) * 0.01, pressure: 0.9) }
        let sent = handedOn(scroll + pressed + [[Finger(id: 1, x: 0.6)], []], by: &relay)
        XCTAssertEqual(sent.count, 37)
        XCTAssertEqual(sent.map { queue.add($0, from: 7) }, [true] + Array(repeating: false, count: 36))
        let handed = queue.takeAll()
        XCTAssertEqual(handed.map { $0.frame.touch?.contacts.count }, [2, 2, 2, 2, 1, 0])
        XCTAssertEqual(handed.map { Int(($0.frame.time * 100).rounded()) }, [0, 29, 30, 34, 35, 36], "where each part began and got to")
        XCTAssertTrue(queue.takeAll().isEmpty)
        XCTAssertTrue(queue.add(sent[0], from: 7), "the next one asks for a trip again")
        XCTAssertFalse(queue.add(sent[1], from: 8))
        XCTAssertFalse(queue.add(sent[2], from: 7))
        XCTAssertFalse(queue.add(sent[3], from: 8))
        XCTAssertEqual(queue.takeAll().count, 4, "two pads don't make room for each other")
        XCTAssertTrue(queue.add(sent[0], from: 7))
        queue.removeAll()
        XCTAssertTrue(queue.takeAll().isEmpty)
    }

    /// A swipe is still one when the main thread was busy during all of it.
    func testASwipeIsKnownFromTheFramesLeft() {
        func pair(_ dx: Float) -> [Finger] { [Finger(id: 1, x: 0.3 + dx), Finger(id: 2, x: 0.5 + dx)] }
        var relay = TouchFrameRelay(), queue = TouchFrameQueue(), session = ContactGestureSession()
        for frame in handedOn((0..<20).map { pair(Float($0) * 0.012) } + [[]], by: &relay) { _ = queue.add(frame, from: 7) }
        let gestures = queue.takeAll().flatMap { item -> [TrackpadGesture] in
            session.update(item.frame.touch?.contacts ?? [], timestamp: item.frame.time, pressed: false,
                           enabled: [.twoFingerSwipeRight, .twoFingerTap], restTime: 0.12, minVelocity: { _ in 0 })
        }
        XCTAssertEqual(gestures, [.twoFingerSwipeRight])
    }
}
