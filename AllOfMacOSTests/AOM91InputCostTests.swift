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
}
