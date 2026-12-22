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

    func testWhatCanBeAOMsIsAsked() {
        let plan = KeyTapPlan(plainKeys: [10])
        // ⌥Space, ⌃⌥→, ⌘C, fn+E, F5, Esc, and a key bound on its own.
        for key in [down(49, .maskAlternate), down(124, [.maskControl, .maskAlternate, .maskSecondaryFn]), down(8, .maskCommand),
                    down(14, .maskSecondaryFn), down(96), down(53), down(10)] {
            XCTAssertEqual(plan.route(key), .ask, "\(key.keyCode)")
        }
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
        var filter = KeyTapFilter(plan: KeyTapPlan())
        let space = down(49, .maskAlternate)
        XCTAssertEqual(filter.step(space), .ask)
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
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) { slow.finish(true) }
        XCTAssertTrue(slow.wait(0.03 + 0.5))
    }

    func testThePlanFollowsTheTriggers() {
        let triggers = [
            Trigger(name: "Chord", input: .keyboardShortcut(KeyboardShortcut(keyCode: 49, modifiers: .option))),
            Trigger(name: "Alone", input: .keyboardShortcut(KeyboardShortcut(keyCode: 123, modifiers: .function))),
            Trigger(name: "Snippet", input: .typedString(TypedStringSpec(abbreviation: ";aDDr", replacement: "address")))
        ]
        let plan = KeyboardMonitor.tapPlan(for: triggers, builtins: [KeyboardShortcut(keyCode: 105, modifiers: [])])
        XCTAssertEqual(plan, KeyTapPlan(plainKeys: [123, 105], abbreviationEnds: ["r"]))
        let sequence = Trigger(name: "Sequence", input: .keySequence([KeySequenceStroke(keyCode: 0, modifiers: 0)]))
        XCTAssertTrue(KeyboardMonitor.tapPlan(for: [sequence]).followsSequences)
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

    /// Notes when a key comes out behind every other tap.
    private final class Watcher: @unchecked Sendable {
        private let lock = NSLock()
        private var times: [UInt16: [TimeInterval]] = [:]
        private var port: CFMachPort?

        func times(of code: UInt16) -> [TimeInterval] { lock.lock(); defer { lock.unlock() }; return times[code] ?? [] }

        func start() -> Bool {
            let mask: CGEventMask = 1 << CGEventType.keyDown.rawValue
            port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly,
                                     eventsOfInterest: mask, callback: { _, _, event, context in
                if let context {
                    let watcher = Unmanaged<Watcher>.fromOpaque(context).takeUnretainedValue()
                    let code = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
                    watcher.lock.lock()
                    watcher.times[code, default: []].append(ProcessInfo.processInfo.systemUptime)
                    watcher.lock.unlock()
                }
                return .passUnretained(event)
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
            event.post(tap: .cghidEventTap)
        }
        return posted
    }

    func testKeysPassABusyMainThread() throws {
        var asked: [UInt16] = []
        guard let tap = KeyTap(plan: KeyTapPlan(), ignoring: SyntheticInput.selfTag, followsTyping: { false },
                               answer: { key in if key.kind == .down { asked.append(key.keyCode) }; return true }, lost: {}) else {
            throw XCTSkip("macOS gives the tests no keyboard tap here")
        }
        defer { tap.invalidate() }
        let watcher = Watcher()
        guard watcher.start() else { throw XCTSkip("no listening tap here") }
        defer { watcher.stop() }
        Thread.sleep(forTimeInterval: 0.2)
        let letter: UInt16 = 0, chord: UInt16 = 105 // a, and ⌘F13, which nothing uses

        // Main is busy: a letter comes out at once.
        var posted = press(letter)
        Thread.sleep(forTimeInterval: 0.5)
        guard let typed = watcher.times(of: letter).first else { throw XCTSkip("the tests can't press keys here") }
        XCTAssertLessThan(typed - posted, 0.25)

        // A chord waits for main, but not for ever, and nothing acts on it later.
        posted = press(chord, .maskCommand)
        Thread.sleep(forTimeInterval: 1.2)
        let late = try XCTUnwrap(watcher.times(of: chord).first, "the chord went on without an answer")
        XCTAssertGreaterThan(late - posted, 0.4)
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        XCTAssertEqual(asked, [])

        // Main is free: the chord is AOM's, and no app sees it.
        _ = press(chord, .maskCommand)
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        XCTAssertEqual(asked, [chord])
        XCTAssertEqual(watcher.times(of: chord).count, 1)
    }
}
