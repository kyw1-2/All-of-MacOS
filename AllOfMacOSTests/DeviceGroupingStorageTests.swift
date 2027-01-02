import AppKit
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

@MainActor
final class DeviceGroupingStorageTests: XCTestCase {
    func testDeviceGroupsPreserveIndividualBindings() {
        let input = TriggerInput.keyboardShortcut(KeyboardShortcut(keyCode: 17, modifiers: .option))
        let deck = Trigger(name: "Ulanzi · Mission Control", input: input)
        let mouse = Trigger(name: "UGREEN Rear ×2 · Mission Control", input: input)
        var custom = Trigger(name: "Custom Mapping", input: input)
        custom.folder = "Ulanzi Deck"
        XCTAssertEqual(ModernGesturesWorkspace.deviceGroup(for: deck), "Ulanzi Deck")
        XCTAssertEqual(ModernGesturesWorkspace.deviceGroup(for: mouse), "UGREEN Mouse")
        XCTAssertEqual(ModernGesturesWorkspace.deviceGroup(for: custom), "Ulanzi Deck")
        XCTAssertNil(ModernGesturesWorkspace.deviceGroup(for: Trigger(name: "Regular Shortcut", input: input)))
        XCTAssertNil(ModernGesturesWorkspace.deviceGroup(for: Trigger(name: "Not Ulanzi", input: input)))
        XCTAssertEqual(deck.input, input)
        XCTAssertEqual(mouse.input, input)
    }

    /// 9.26: the D200's dials stand with the other Ulanzi automations.
    func testD200DialsBelongToUlanziDeck() {
        let input = TriggerInput.keyboardShortcut(KeyboardShortcut(keyCode: 17, modifiers: .option))
        func group(_ name: String, folder: String? = nil) -> String? {
            var trigger = Trigger(name: name, input: input)
            trigger.folder = folder
            return ModernGesturesWorkspace.deviceGroup(for: trigger)
        }
        XCTAssertEqual(group("D200 Dial 1 · Volume Up"), "Ulanzi Deck")
        XCTAssertEqual(group(" d200"), "Ulanzi Deck")
        XCTAssertEqual(group("Zoom In", folder: "D200"), "Ulanzi Deck")
        XCTAssertNil(group("D2000 Render"))
        XCTAssertNil(group("Open D200 Manual"))
    }

    func testStorageShortcutsUseExistingActionsAndConfirmation() {
        let triggers = AppState.storageShortcutTemplates()
        XCTAssertEqual(triggers.map { $0.input.displayName }, ["⌥T", "⌥Y"])
        XCTAssertEqual(triggers[0].actions.first?.actionType, .emptyTrash)
        XCTAssertEqual(triggers[0].actions.first?.parameters.requiresConfirmation, true)
        XCTAssertEqual(triggers[1].actions.first?.actionType, .openURL)
        XCTAssertEqual(triggers[1].actions.first?.parameters.url, "aom://open-free-up-space")
    }

    func testEditableWebRolesAndNavigationScope() {
        XCTAssertTrue(ShortcutMenuPress.isTypingRole("AXTextField", editable: false, hasSelectionRange: false))
        XCTAssertTrue(ShortcutMenuPress.isTypingRole("AXWebArea", editable: true, hasSelectionRange: false))
        XCTAssertTrue(ShortcutMenuPress.isTypingRole("AXGroup", editable: false, hasSelectionRange: true))
        XCTAssertFalse(ShortcutMenuPress.isTypingRole("AXWebArea", editable: false, hasSelectionRange: false))
        XCTAssertTrue(ShortcutMenuPress.isNavigationShortcut(33, .command))
        XCTAssertFalse(ShortcutMenuPress.isNavigationShortcut(33, [.command, .shift]))
        XCTAssertFalse(ShortcutMenuPress.isNavigationShortcut(13, .command))
    }

    func testDetectionCountExcludesSeparateFireEvent() {
        let stats = GestureStatistics(defaults: nil)
        stats.recordDetection("Back")
        stats.recordFire("Back")
        XCTAssertEqual(stats.sortedEntries.first?.totalCount, 1)
        XCTAssertEqual(stats.sortedEntries.first?.firedCount, 1)
        XCTAssertEqual(stats.totalGestures, 1)
        XCTAssertEqual(stats.totalFired, 1)
    }

    func testStorageLinkOnlyOpensReviewAndRejectsParameters() {
        XCTAssertEqual(AOMCaptureDeepLink.parse(URL(string: "aom://open-free-up-space")!), .openFreeUpSpace)
        XCTAssertNil(AOMCaptureDeepLink.parse(URL(string: "aom://open-free-up-space?force=1")!))
        XCTAssertNil(AOMCaptureDeepLink.parse(URL(string: "aom://open-free-up-space/delete")!))
        let requests = SystemToolsRequests()
        XCTAssertFalse(requests.takeFreeUpSpace())
        requests.requestFreeUpSpace()
        XCTAssertTrue(requests.takeFreeUpSpace())
        XCTAssertFalse(requests.takeFreeUpSpace())
    }
}
