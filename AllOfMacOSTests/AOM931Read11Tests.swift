import AppKit
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.3.1 (line reading, part 11): gestures, keys and the pointer.
@MainActor
final class AOM931Read11Tests: XCTestCase {
    // MARK: When an automation last ran

    /// A gesture made where its automation doesn't apply is no run of it.
    func testAGestureThatOnlyWasSeenIsNoRun() {
        let ran = Date(timeIntervalSince1970: 1_800_000_000), seen = ran.addingTimeInterval(600)
        let stats = GestureStatistics(testEvents: [GestureEvent(gesture: "4 Finger Tap", timestamp: ran, fired: true),
                                                   GestureEvent(gesture: "4 Finger Tap", timestamp: seen, fired: false)])
        XCTAssertEqual(stats.lastFired("4 Finger Tap"), ran)
        XCTAssertEqual(stats.lastRun(of: UUID(), input: "4 Finger Tap", sharedInput: false), ran)
    }

    /// Files from before the run times had one of their own.
    func testOldEntriesGetTheRunTheLogKnows() throws {
        let old = #"{"gesture":"Tap","totalCount":9,"firedCount":2,"lastDetected":600}"#
        let entry = try JSONDecoder().decode(GestureStatEntry.self, from: Data(old.utf8))
        XCTAssertNil(entry.lastFired)
        let ran = Date(timeIntervalSinceReferenceDate: 60)
        let known = GestureStatistics.datingRuns(["Tap": entry], by: [
            GestureEvent(gesture: "Tap", timestamp: ran.addingTimeInterval(-30), fired: true),
            GestureEvent(gesture: "Tap", timestamp: ran, fired: true),
            GestureEvent(gesture: "Tap", timestamp: ran.addingTimeInterval(30), fired: false)])
        XCTAssertEqual(known["Tap"]?.lastFired, ran)
        XCTAssertEqual(GestureStatistics.datingRuns(["Tap": entry], by: [])["Tap"]?.lastFired, entry.lastDetected, "as it was shown")
        var never = entry
        never.firedCount = 0
        XCTAssertNil(GestureStatistics.datingRuns(["Tap": never], by: [])["Tap"]?.lastFired)
    }

    // MARK: Drawing

    /// What is drawn on the editor's pad is what is drawn on the screen later.
    func testAShapeDrawnOnTheWidePadKeepsItsShape() throws {
        let pad = CGSize(width: 660, height: 195)
        // A circle of 60 points on the pad, from its top, as the pad counts places.
        let circle = (0..<49).map { index -> DrawingPoint in
            let angle = -Double.pi / 2 + Double(index) * Double.pi * 2 / 48
            return DrawingPoint(x: (300 + 60 * cos(angle)) / Double(pad.width - 28), y: (80 + 60 * sin(angle)) / Double(pad.height - 28))
        }
        let template = try XCTUnwrap(DrawingPatternLibrary.templates.first { $0.name == "Circle" }).samples
        let kept = try XCTUnwrap(DrawingRecognizer.distance(DrawingStrokePad.drawn(circle, in: pad), template))
        XCTAssertLessThan(kept, 0.02)
        XCTAssertGreaterThan(try XCTUnwrap(DrawingRecognizer.distance(circle, template)), 0.21, "as it was kept before: no match")
    }

    // MARK: The automation editor

    /// A step that lacks what it looks for is kept, and can't be run.
    func testRunWaitsForAnUnfinishedStep() {
        var trigger = Trigger(name: "Draft", input: .namedTrigger("draft"))
        trigger.actions = [TriggerAction(actionType: .playPause)]
        XCTAssertTrue(trigger.canRunEditorSteps)
        let unfinished = TriggerAction(actionType: .pressAccessibilityElement, parameters: ActionType.pressAccessibilityElement.defaultParameters)
        trigger.actions.append(unfinished)
        XCTAssertFalse(trigger.canRunEditorSteps)
        XCTAssertEqual(trigger.stepsProblem, ActionTree.missing([unfinished]))
        XCTAssertNil(ModernGesturesWorkspace.runnableStep(unfinished, for: trigger, current: trigger))
        trigger.actions[1].isEnabled = false
        XCTAssertTrue(trigger.canRunEditorSteps, "a step that is off stops nothing")
    }

    func testWhereAStepSitsNamesTheListOfItsContainer() {
        func path(_ type: ActionType, alternate: Bool) -> String {
            var container = TriggerAction(actionType: type)
            let step = TriggerAction(actionType: .playPause)
            if alternate { container.parameters.elseChildren = [step] } else { container.parameters.children = [step] }
            return ModernGesturesWorkspace.stepPath(ActionTree.rows([container]), at: 1)
        }
        XCTAssertEqual(path(.toggleOnOff, alternate: false), "\(ActionType.toggleOnOff.rawValue) › On")
        XCTAssertEqual(path(.toggleOnOff, alternate: true), "\(ActionType.toggleOnOff.rawValue) › Off")
        XCTAssertEqual(path(.ifElse, alternate: false), "\(ActionType.ifElse.rawValue) › Then")
        XCTAssertEqual(path(.ifElse, alternate: true), "\(ActionType.ifElse.rawValue) › Else")
    }

    // MARK: Remapped keys

    func testAKeyWithTwoRowsIsNamedOnce() {
        XCTAssertEqual(KeyRemapRow.repeated([KeyRemap(from: 0x39, to: 0x29), KeyRemap(from: 0xE0, to: 0x39)]), [])
        let rows = [KeyRemap(from: 0x39, to: 0x29), KeyRemap(from: 0xE0, to: 0x39), KeyRemap(from: 0x39, to: 0x2A), KeyRemap(from: 0x39, to: 0x2B)]
        XCTAssertEqual(KeyRemapRow.repeated(rows), [0x39])
        XCTAssertEqual(HIDKeyMapping.desired(remaps: rows, hyperSource: nil).first, HIDKeyMapping.pair(0x39, 0x2B), "the last one counts")
    }

    func testWhyTheKeysWerentTakenIsKnownUntilTheyAre() {
        let works = AOMLocked(false), owned = AOMLocked<[HIDMappingPair]>([])
        let service = InputRemapService(hidutil: { arguments in arguments[1] == "--get" ? "" : works.value ? "ok" : nil },
                                        loadOwned: { owned.value }, saveOwned: { owned.value = $0 },
                                        loadDisplaced: { [] }, saveDisplaced: { _ in })
        func error(after pairs: [HIDMappingPair]) -> String? {
            let done = expectation(description: "queue")
            var error: String?
            service.hand(pairs)
            service.outcome { error = $0; done.fulfill() }
            wait(for: [done], timeout: 5)
            return error
        }
        let caps = [HIDKeyMapping.pair(0x39, 0x29)]
        XCTAssertNotNil(error(after: caps))
        XCTAssertNil(error(after: []), "no row is left to be wrong")
        XCTAssertNotNil(error(after: caps))
        works.value = true
        XCTAssertNil(error(after: caps))
    }

    // MARK: The picture of a gesture

    func testATapOnASideIsDrawnOnThatSide() {
        XCTAssertEqual(GesturePreviewKind.of(.oneFingerTapLeftSideMiddle), .position(.middleLeft))
        XCTAssertEqual(GesturePreviewKind.of(.oneFingerTapRightSideMiddle), .position(.middleRight))
    }

    // MARK: The key tap

    /// A shortcut that changes the bindings ends the tap that took it.
    func testTheRestOfAPressStaysAOMsAcrossTwoTaps() {
        func key(_ kind: KeyTapKey.Kind, isRepeat: Bool = false) -> KeyTapKey {
            KeyTapKey(kind: kind, keyCode: 40, flags: kind == .down ? [.maskControl, .maskAlternate] : [], isRepeat: isRepeat)
        }
        var first = KeyTapFilter(plan: KeyTapPlan(bound: [KeyTapChord(key(.down))]))
        XCTAssertEqual(first.step(key(.down)), .judge)
        first.answered(key(.down), mine: true)
        var next = KeyTapFilter(plan: KeyTapPlan())
        next.adopt(first.taken)
        XCTAssertEqual(next.step(key(.down, isRepeat: true)), .keep)
        XCTAssertEqual(next.step(key(.up)), .keep)
        XCTAssertEqual(next.step(key(.down)), .pass, "the next press is judged by its own bindings")
    }

    // MARK: Fingers on the pad

    /// What isn't looked for is left out of the measuring, and nothing else.
    func testAGestureIsFoundWhateverElseIsLookedFor() {
        func pair(_ spread: Float, _ dx: Float = 0) -> [TouchPoint] {
            [TouchPoint(id: 1, x: 0.5 - spread + dx, y: 0.5, size: 0.5), TouchPoint(id: 2, x: 0.5 + spread + dx, y: 0.5, size: 0.5)]
        }
        func gestures(_ frames: [[TouchPoint]], _ enabled: (Int) -> Set<TrackpadGesture>) -> [TrackpadGesture] {
            var session = ContactGestureSession()
            return frames.enumerated().flatMap { index, points in
                session.update(points, timestamp: Double(index) * 0.01, pressed: false, enabled: enabled(index), restTime: 0.12,
                               minVelocity: { _ in 0 })
            }
        }
        let spread: [[TouchPoint]] = (0..<30).map { pair(0.1 + Float($0) * 0.004) } + [[]]
        let slide: [[TouchPoint]] = (0..<30).map { pair(0.1, Float($0) * 0.012) } + [[]]
        XCTAssertEqual(gestures(spread) { _ in [.twoFingerPinchOut] }, [.twoFingerPinchOut])
        XCTAssertEqual(gestures(spread) { _ in [.twoFingerPinchOut, .threeFingerSwipeUp, .twoFingerSwipeRight] }, [.twoFingerPinchOut])
        XCTAssertEqual(gestures(spread) { _ in [.threeFingerPinchOut, .threeFingerSwipeUp] }, [])
        XCTAssertEqual(gestures(slide) { _ in [.twoFingerSwipeRight] }, [.twoFingerSwipeRight])
        XCTAssertEqual(gestures(slide) { _ in [.threeFingerSwipeRight, .twoFingerPinchIn] }, [])
        // Another app comes forward under the fingers, with gestures of its own.
        XCTAssertEqual(gestures(slide) { $0 < 5 ? [.threeFingerTap] : [.twoFingerSwipeRight] }, [.twoFingerSwipeRight])
        XCTAssertEqual(gestures(spread) { $0 < 5 ? [.threeFingerTap] : [.twoFingerPinchOut] }, [.twoFingerPinchOut])
    }
}
