import XCTest
@testable import AOMCore
@testable import AllOfMacOS

@MainActor
final class WorkspaceEntryTests: XCTestCase {
    func testSearchFocusRoutesOnlyAVisibleSelectionOrExactTitle() {
        XCTAssertEqual(WorkspaceLookup.destination("cl", selected: .clipboard, visible: [.clipboard]), .clipboard)
        XCTAssertNil(WorkspaceLookup.destination("창 배치", selected: .clipboard, visible: [.snapping]))
        XCTAssertEqual(WorkspaceLookup.destination("창 배치", selected: .snapping, visible: [.snapping]), .snapping)
        XCTAssertEqual(WorkspaceLookup.destination("Audio", selected: .capture, visible: [.audio]), .audio)
        XCTAssertNil(WorkspaceLookup.destination("capture a selected area", selected: nil, visible: [.capture]))
        XCTAssertNil(WorkspaceLookup.destination("", selected: nil, visible: []))
    }

    func testAudioLinkSelectsMixerEvenIfDevicesWasLastOpen() throws {
        let name = "WorkspaceEntryTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(true, forKey: "AOMAudioDevicesShown")
        defaults.set(true, forKey: "AOMAudioChannels")
        let app = AppState(navigation: AOMNavigation(history: nil, persistsLastPage: false))
        let enabled = app.globalEnabled
        WorkspaceEntryPolicy.audioMixer(in: app, defaults: defaults)
        XCTAssertEqual(app.selectedMainTab, .audio)
        XCTAssertFalse(defaults.bool(forKey: "AOMAudioDevicesShown"))
        XCTAssertTrue(defaults.bool(forKey: "AOMAudioChannels"))
        XCTAssertEqual(app.globalEnabled, enabled)
    }

    func testSetupAndSuggestionsNeverClaimARestoredOrDeletedHistoryIsNew() {
        for hasTriggers in [false, true] {
            for hasFired in [false, true] {
                for hasRuns in [false, true] {
                    let offer = WorkspaceEntryPolicy.needsFirstAutomation(hasTriggers: hasTriggers,
                                                                         hasFired: hasFired, hasRuns: hasRuns)
                    XCTAssertEqual(offer, !(hasTriggers || hasFired || hasRuns))
                }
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

    func testTodayLinksOpenTheirRealCollections() {
        XCTAssertEqual(WorkspaceDay.Kind.actions.destination, .insights)
        XCTAssertEqual(WorkspaceDay.Kind.captures.destination, .capture)
        XCTAssertEqual(WorkspaceDay.Kind.copies.destination, .clipboard)
        XCTAssertEqual(WorkspaceHeroState.enabledLabel(0), "0 automations enabled")
        XCTAssertEqual(WorkspaceHeroState.enabledLabel(1), "1 automation enabled")
        XCTAssertEqual(WorkspaceHeroState.enabledLabel(50), "50 automations enabled")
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
