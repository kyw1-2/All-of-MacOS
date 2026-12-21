import XCTest
@testable import AOMCore
@testable import AllOfMacOS

@MainActor
final class WorkspaceEntryTests: XCTestCase {
    func testSetupAndSuggestionsNeverClaimARestoredOrDeletedHistoryIsNew() {
        for hasTriggers in [false, true] {
            for hasFired in [false, true] {
                XCTAssertEqual(WorkspaceEntryPolicy.needsFirstAutomation(hasTriggers: hasTriggers, hasFired: hasFired),
                               !(hasTriggers || hasFired))
            }
        }
    }

    func testTilingSuggestionSeparatesPausedSetupAndReadyLayouts() {
        let valid = CustomSnapZone.Layout.leftHalf.zone()
        var off = valid
        off.isEnabled = false
        var invalid = valid
        invalid.targetWidth = 0
        for engine in [true, false] {
            for drag in [true, false] {
                for swipe in [true, false] {
                    let available = engine && !drag && !swipe
                    func offer(_ zones: [CustomSnapZone]) -> WorkspaceEntryPolicy.TilingOffer? {
                        WorkspaceEntryPolicy.tilingOffer(engine: engine, drag: drag, swipe: swipe, zones: zones)
                    }
                    XCTAssertEqual(offer([]), available ? .configure : nil)
                    XCTAssertEqual(offer([off, invalid]), available ? .configure : nil)
                    XCTAssertEqual(offer([valid]), available ? .enable : nil)
                }
            }
        }
    }

    func testDelayedActionRejectsSameIDEditsDeletionUnpinAndAmbiguousIds() {
        var reviewed = Trigger(name: "Tidy", input: .namedTrigger("tidy"))
        reviewed.isFavorite = true
        reviewed.actions = [TriggerAction(actionType: .moveWindowLeft)]
        XCTAssertTrue(WorkspaceEntryPolicy.stillCurrent(reviewed, in: [reviewed]))
        XCTAssertFalse(WorkspaceEntryPolicy.stillCurrent(reviewed, in: []))
        XCTAssertFalse(WorkspaceEntryPolicy.stillCurrent(reviewed, in: [reviewed, reviewed]))
        var edited = reviewed
        edited.isFavorite = false
        XCTAssertFalse(WorkspaceEntryPolicy.stillCurrent(reviewed, in: [edited]))
        edited = reviewed
        edited.actions = [TriggerAction(actionType: .maximizeWindow)]
        XCTAssertFalse(WorkspaceEntryPolicy.stillCurrent(reviewed, in: [edited]))
    }
}
