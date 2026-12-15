import XCTest
@testable import AllOfMacOS

final class GestureHUDSignalTests: XCTestCase {
    func testVisibleWindowAndDesktopEffectsNeverEmitAGenericAcknowledgement() {
        let visible: [ActionType] = [
            .snapWindowLeft, .moveResizeWindow, .moveWindowNextMonitor, .minimizeWindow,
            .restoreWindowLayout, .showWindowSwitcher, .togglePinFrontWindow, .switchSpaceRight,
            .moveWindowToDesktop, .missionControl, .appExpose, .showDesktop, .activateApplication,
            .brightnessUp, .volumeDown
        ]
        for type in visible {
            XCTAssertNil(GestureHUDSignal.detail(for: [TriggerAction(actionType: type)]), type.rawValue)
        }
    }

    func testOnlyUnknownFeedbackStepsAreDescribedInAMixedGesture() {
        let actions = [TriggerAction(actionType: .missionControl), .init(actionType: .setVariable),
                       .init(actionType: .sendKeyStroke)]
        XCTAssertEqual(GestureHUDSignal.detail(for: actions), "Set Variable → Send Keyboard Shortcut")
    }

    func testDisabledChildrenAndEmptyGesturesStayQuiet() {
        var group = TriggerAction(actionType: .actionGroup)
        group.isEnabled = false
        group.parameters.children = [.init(actionType: .setVariable)]
        XCTAssertNil(GestureHUDSignal.detail(for: []))
        XCTAssertNil(GestureHUDSignal.detail(for: [group, .init(actionType: .wait)]))
        group.isEnabled = true
        XCTAssertEqual(GestureHUDSignal.detail(for: [group]), "Set Variable")
    }

    func testExplicitHUDIsNotOverwrittenByAGenericGesture() {
        var group = TriggerAction(actionType: .ifElse)
        group.parameters.children = [.init(actionType: .missionControl)]
        group.parameters.elseChildren = [.init(actionType: .showHUD)]
        XCTAssertNil(GestureHUDSignal.detail(for: [group, .init(actionType: .setVariable)]))
    }
}
