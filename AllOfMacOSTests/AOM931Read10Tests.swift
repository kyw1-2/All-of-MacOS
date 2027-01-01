import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.3.1 (line reading, part 10): the actions of an automation, what a run
/// holds down, and the input source an app is held to.
@MainActor
final class AOM931Read10Tests: XCTestCase {
    // MARK: A step is added first and filled in after

    func testEveryActionCanBeAddedAsItComes() {
        for type in ActionType.allCases {
            let step = TriggerAction(actionType: type, parameters: type.defaultParameters)
            XCTAssertNil(ActionTree.problem([step]), type.rawValue)
        }
    }

    func testAnUnfinishedStepStopsTheRunAndNotTheSaving() throws {
        for type in [ActionType.matchScreenImage, .pressAccessibilityElement, .setAccessibilityValue] {
            let step = TriggerAction(actionType: type, parameters: type.defaultParameters)
            XCTAssertNotNil(ActionTree.missing([step]), type.rawValue)
            var group = TriggerAction(actionType: .actionGroup)
            group.parameters.children = [TriggerAction(actionType: .playPause), step]
            XCTAssertNotNil(ActionTree.missing([group]), type.rawValue)
            group.isEnabled = false
            XCTAssertNil(ActionTree.missing([group]), "a step that is off stops nothing")

            var preset = Preset(name: "Kept")
            var draft = Trigger(name: "Draft", input: .namedTrigger("draft"))
            draft.actions = [step]
            preset.addTrigger(draft)
            let read = try PresetCodec.decode(PresetCodec.encode(preset))
            XCTAssertEqual(read.triggers.first?.actions.first?.actionType, type)
        }
        var named = TriggerAction(actionType: .pressAccessibilityElement)
        named.parameters.uiElementTitle = "OK"
        XCTAssertNil(ActionTree.missing([named]))
        var image = TriggerAction(actionType: .matchScreenImage)
        image.parameters.imageTemplatePath = "button.png"
        XCTAssertNotNil(ActionTree.problem([image]), "a path that leads nowhere is still refused")
    }

    // MARK: A run

    func testTheStepsAfterAnAnswerFromAnotherThreadRunOnTheMainThread() {
        let ended = expectation(description: "the run ended")
        var onMain: [Bool] = []
        let runner = ActionSequenceRunner(perform: { _, done in
            onMain.append(Thread.isMainThread)
            DispatchQueue.global().async { done(true) }
        })
        runner.run([TriggerAction(actionType: .toggleApplication), TriggerAction(actionType: .playPause)]) { ok in
            XCTAssertTrue(ok)
            onMain.append(Thread.isMainThread)
            ended.fulfill()
        }
        wait(for: [ended], timeout: 5)
        XCTAssertEqual(onMain, [true, true, true])
        withExtendedLifetime(runner) {}
    }

    func testACycleHasNoTurnForAStepThatIsOff() {
        var off = TriggerAction(actionType: .nextTrack)
        off.isEnabled = false
        var cycle = TriggerAction(actionType: .cycleActions)
        cycle.parameters.children = [TriggerAction(actionType: .playPause), off, TriggerAction(actionType: .previousTrack)]
        var ran: [ActionType] = []
        for _ in 0..<3 {
            let runner = ActionSequenceRunner(perform: { action, done in ran.append(action.actionType); done(true) })
            runner.run([cycle]) { XCTAssertTrue($0) }
        }
        XCTAssertEqual(ran, [.playPause, .previousTrack, .playPause])
    }

    func testARunKnowsWhatItStillHoldsDown() {
        func step(_ type: ActionType, _ key: String? = nil) -> TriggerAction {
            var action = TriggerAction(actionType: type)
            action.parameters.modifierKey = key
            return action
        }
        var held = HeldInputs()
        XCTAssertEqual(held, HeldInputs())
        held.note(step(.modifierKeyDown))
        held.note(step(.modifierKeyDown, "option"))
        held.note(step(.startDrag))
        held.note(step(.playPause))
        XCTAssertEqual(held.modifiers, ["command", "option"], "⌘ is what a step without a key means")
        XCTAssertTrue(held.isDragging)
        held.note(step(.modifierKeyUp, "command"))
        held.note(step(.stopDrag))
        XCTAssertEqual(held.modifiers, ["option"])
        XCTAssertFalse(held.isDragging)
        held.note(step(.allModifiersUp))
        XCTAssertEqual(held, HeldInputs(), "nothing is left to let go")
    }

    func testAPointerMovedWithTheButtonDownDrags() {
        XCTAssertEqual(ClickPlan.move(isLeftDown: true), .leftMouseDragged)
        XCTAssertEqual(ClickPlan.move(isLeftDown: false), .mouseMoved)
    }

    func testAShortPressOfARepeatingShortcutRunsOnce() {
        var trigger = Trigger(name: "Short", input: .keyboardShortcut(KeyboardShortcut(keyCode: 105, modifiers: .command)))
        trigger.repeatWhileHeld = true
        trigger.actions = [TriggerAction(actionType: .playPause)]
        var ran = 0
        ActionExecutor.onActionExecuted = { _ in ran += 1 }
        ActionExecutor.registerTriggers([trigger])
        defer {
            ActionExecutor.registerTriggers([])
            ActionExecutor.onActionExecuted = nil
        }
        ActionExecutor.fire(triggerID: trigger.id, fallbackActions: trigger.actions, isHeld: { false })
        XCTAssertEqual(ran, 1, "the key is up again by the time AOM gets to it")
    }

    func testAValueTakesTheValuesOfTheStepsBeforeIt() {
        let source = "read10_a", target = "read10_b"
        defer {
            ActionExecutor.onActionExecuted = nil
            AskForInput.provider = nil
            [source, target].forEach(WorkflowVariables.remove)
        }
        XCTAssertTrue(WorkflowVariables.set(source, value: "seoul"))
        var set = TriggerAction(actionType: .setVariable)
        set.parameters.variableName = target
        set.parameters.variableValue = "from {{var:read10_a}}"
        ActionExecutor.onActionExecuted = { _ in }
        ActionExecutor.executeActions([set])
        XCTAssertEqual(WorkflowVariables.value(target), "from seoul")

        var ask = TriggerAction(actionType: .askForInput)
        ask.parameters.variableName = target
        ask.parameters.variableValue = "{{var:read10_a}}"
        var offered: String?
        AskForInput.provider = { _, initial, answer in offered = initial; answer(nil) }
        ControlFlowActions.perform(ask, testing: false, isCancelled: { false }) { XCTAssertFalse($0) }
        XCTAssertEqual(offered, "seoul")
    }

    // MARK: The steps in the editor

    func testAStepOfAToggleSaysOnAndOff() {
        let on = TriggerAction(actionType: .playPause), off = TriggerAction(actionType: .nextTrack)
        for (type, names) in [(ActionType.toggleOnOff, ["On", "Off", "Toggle"]), (ActionType.ifElse, ["Then", "Else", "If"])] {
            var container = TriggerAction(actionType: type)
            container.parameters.children = [on]
            container.parameters.elseChildren = [off]
            for step in [on, off] {
                let words = ActionTree.listNames(around: step.id, in: [container])
                XCTAssertEqual([words.then, words.otherwise, words.container], names)
            }
        }
    }

    func testARowSaysWhatAStepDoesInWords() {
        var wait = TriggerAction(actionType: .waitFor)
        wait.parameters.waitCondition = "appQuit"
        wait.parameters.waitTarget = "com.apple.Safari"
        XCTAssertEqual(ActionSummary.detail(wait), "An app quits · com.apple.Safari")
        wait.parameters.waitCondition = "clipboardChange"
        XCTAssertEqual(ActionSummary.detail(wait), "The clipboard changes", "no target, though one was typed before")
        XCTAssertEqual(Set(WaitFor.choices.map(\.id)), Set(ActionParameterValidation.waitConditions), "each has its words")

        var script = TriggerAction(actionType: .runSwiftScript)
        script.parameters.scriptContent = "1"
        script.parameters.scriptTimeoutSeconds = 0.5
        XCTAssertEqual(ActionSummary.detail(script), "1 byte · timeout 0.5 s")
        script.parameters.scriptTimeoutSeconds = 1e300
        XCTAssertNotNil(ActionSummary.detail(script), "a number no Int holds is only a wrong number")
        var loop = TriggerAction(actionType: .repeatLoop)
        loop.parameters.children = [wait]
        XCTAssertEqual(ActionSummary.detail(loop), "2× · 1 step")
    }

    func testAChangedStepKeepsTheStepsInsideIt() {
        var group = TriggerAction(actionType: .actionGroup)
        group.isEnabled = false
        group.parameters.children = [TriggerAction(actionType: .playPause), TriggerAction(actionType: .nextTrack)]
        let loop = group.changed(to: .repeatLoop)
        XCTAssertEqual(loop.id, group.id)
        XCTAssertFalse(loop.isEnabled)
        XCTAssertEqual(loop.parameters.children, group.parameters.children)
        XCTAssertEqual(loop.parameters.loopCount, 2, "with the new action's own options")
        XCTAssertNil(ActionTree.problem([loop]))
        XCTAssertNil(ActionTree.problem([group.changed(to: .playPause)]), "one that holds no steps has none")

        var choice = group.changed(to: .ifElse)
        choice.parameters.elseChildren = [TriggerAction(actionType: .previousTrack)]
        XCTAssertEqual(choice.changed(to: .toggleOnOff).parameters.elseChildren, choice.parameters.elseChildren)
        XCTAssertNil(ActionTree.problem([choice.changed(to: .actionGroup)]))
    }

    func testTheArrowsGoThroughTheActionsWhileSearching() {
        let list: [ActionType] = [.playPause, .nextTrack, .previousTrack]
        func go(_ type: ActionType?, _ offset: Int) -> ActionType? { BrowseActionsSheet.neighbour(of: type, in: list, by: offset) }
        XCTAssertEqual(go(.playPause, 1), .nextTrack)
        XCTAssertEqual(go(.previousTrack, 1), .previousTrack, "stops at the end")
        XCTAssertEqual(go(.playPause, -1), .playPause)
        XCTAssertEqual(go(.wait, 1), .playPause, "one that is no longer in the list")
        XCTAssertNil(BrowseActionsSheet.neighbour(of: nil, in: [], by: 1))
    }

    /// 9.16: every action is found by its Korean name too, spaces or not.
    func testActionsAreFoundInKorean() {
        for (query, action): (String, ActionType) in [("창 왼쪽 절반", .snapWindowLeft), ("창왼쪽절반", .snapWindowLeft), ("휴지통", .emptyTrash),
                                                      ("다크 모드", .toggleDarkMode), ("한영 전환", .switchInputSource), ("화면 녹화", .recordScreen), ("음소거", .muteVolume),
                                                      ("empty trash", .emptyTrash)] {
            XCTAssertEqual(ActionSearch.results(for: query).first, action, query)
        }
        XCTAssertFalse(ActionType.allCases.contains { $0.koreanName.isEmpty })
        XCTAssertFalse(ActionType.emptyTrash.isCalled("trash"), "an English word is the action's own name")
    }

    /// 9.16: gestures by their words in any order, in Korean too.
    func testGesturesAreFoundByTheirWords() {
        func found(_ query: String) -> [String] { TrackpadGesture.found(query).map(\.rawValue) }
        XCTAssertEqual(found("세 손가락 왼쪽 쓸기"), ["3 Finger Swipe Left"])
        XCTAssertEqual(found("3손가락 위로"), ["3 Finger Swipe Up"])
        XCTAssertEqual(found("세손가락 쓸기 위로"), ["3 Finger Swipe Up"])
        XCTAssertEqual(found("tpthsrkfkr Tmfrl dnlfh"), ["3 Finger Swipe Up"])
        XCTAssertEqual(found("swipe left 4"), ["4 Finger Swipe Left"])
        XCTAssertEqual(found("두 손가락 더블 탭"), ["2 Finger Double Tap"])
        XCTAssertEqual(found("반시계"), ["Circle Counter-Clockwise"])
        XCTAssertEqual(found("").count, TrackpadGesture.allCases.count)
        XCTAssertEqual(found("zzz"), [])
    }

    func testScrollingGoesTheWayTheStepSays() {
        func sum(_ direction: String) -> [Int32] {
            let steps = ScrollPlan.steps(direction: direction, amount: 10, durationMs: 100) ?? []
            return [steps.reduce(0) { $0 + $1.vertical }, steps.reduce(0) { $0 + $1.horizontal }]
        }
        XCTAssertEqual(sum("up"), [10, 0])
        XCTAssertEqual(sum("down"), [-10, 0])
        XCTAssertEqual(sum("left"), [0, 10], "macOS counts up and left as positive")
        XCTAssertEqual(sum("right"), [0, -10])
    }
}
