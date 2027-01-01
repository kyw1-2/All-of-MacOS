import AOMCore
import CoreBluetooth
import XCTest
@testable import AllOfMacOS

@MainActor
final class AOM916ServiceRecoveryTests: XCTestCase {
    func testLateFocusNoteBelongsToTheRoundThatAsked() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let notes = FocusNotes(directory: folder)
        let now = Date()
        notes.recordRound(ended: now, minutes: 25, asksForNote: true)
        notes.recordRound(ended: now.addingTimeInterval(300), minutes: 5, asksForNote: false)
        notes.note("first")
        XCTAssertEqual(notes.rounds.first(where: { $0.minutes == 25 })?.text, "first")
        XCTAssertEqual(notes.rounds.first(where: { $0.minutes == 5 })?.text, "")
    }

    func testReturningDeviceNeedsANewSourceOnANewBus() {
        var bus: AppAudioRenderBus? = AppAudioRenderBus()
        let token = SharedOutputRenderer.SourceToken(id: UUID(), uid: "desk", deviceID: 1, bus: bus!)
        XCTAssertTrue(token.belongs(to: bus))
        XCTAssertFalse(token.belongs(to: AppAudioRenderBus()))
        bus = nil
        XCTAssertFalse(token.belongs(to: nil))
    }

    func testWorkspaceReturnNeedsEvidenceOfLeavingTheCorner() {
        let parked = CGRect(x: 1439, y: 899, width: 800, height: 500)
        XCTAssertTrue(Workspaces.stillParked(nil, at: parked))
        XCTAssertTrue(Workspaces.stillParked(parked.offsetBy(dx: -3, dy: -1), at: parked))
        XCTAssertFalse(Workspaces.stillParked(parked.offsetBy(dx: -900, dy: -800), at: parked))
    }

    func testWindowReturnNeverPicksTheFirstOfOverlappingSiblings() {
        let frame = CGRect(x: 40, y: 0, width: 900, height: 700)
        XCTAssertEqual(WindowReturn.matches(pid: 17, frame: frame, among: [(17, frame), (17, frame)]), [0, 1])
        XCTAssertEqual(WindowReturn.matches(pid: 17, frame: frame, among: [(3, frame), (17, frame)]), [1])
        XCTAssertEqual(WindowReturn.matches(pid: 17, frame: frame, among: [(17, frame.offsetBy(dx: 90, dy: 0))]), [])
        func place(_ window: UInt32, _ x: CGFloat) -> WindowReturnPlan.Place {
            .init(window: window, pid: 17, display: "monitor", part: CGRect(x: x, y: 0, width: 0.5, height: 1))
        }
        XCTAssertTrue(WindowReturn.goTogether([1, 2], with: place(1, 0), moves: [place(1, 0), place(2, 0)]), "two full windows go back to one place")
        XCTAssertFalse(WindowReturn.goTogether([1, 2], with: place(1, 0), moves: [place(1, 0), place(2, 0.5)]), "which is which isn't known")
        XCTAssertFalse(WindowReturn.goTogether([1, 2], with: place(1, 0), moves: [place(1, 0)]), "one of them stays")
    }

    func testBluetoothDenialStopsMonitoringButNotInitialAuthorization() {
        XCTAssertTrue(BluetoothBatteries.mayMonitor(.notDetermined))
        XCTAssertFalse(BluetoothBatteries.mayMonitor(.restricted))
        XCTAssertFalse(BluetoothBatteries.mayMonitor(.denied))
        XCTAssertTrue(BluetoothBatteries.mayMonitor(.allowedAlways))
    }

    func testPinPermissionWaitOverridesInteractivePolling() {
        XCTAssertEqual(WindowPinningService.pace(isWorkedIn: true, appsTell: false, waitingForPermission: true), 2)
        XCTAssertEqual(WindowPinningService.pace(isWorkedIn: true, appsTell: false), 0.15)
    }

    func testScriptNumbersStayFiniteAfterUnitConversion() {
        XCTAssertNil(MenuBarScripts.interval("1e308d"))
        XCTAssertEqual(MenuBarScripts.interval("500ms"), 1)
        XCTAssertNil(MenuBarScripts.fontSize("nan"))
        XCTAssertNil(MenuBarScripts.fontSize("inf"))
        XCTAssertEqual(MenuBarScripts.fontSize("13.5"), 13.5)
    }

    func testUnreadableMenuListsAreNotEmptyDrafts() throws {
        let suite = "menu.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let key = MenuBarSceneMonitor.defaultsKey
        let invalid = Data("[{".utf8)
        let scene = MenuBarScene(presetName: "Work", trigger: .externalDisplay)
        defaults.set(invalid, forKey: key)
        defaults.set("Work", forKey: MenuBarSceneMonitor.appliedKey)
        let monitor = MenuBarSceneMonitor(defaults: defaults)
        monitor.start()
        monitor.setScenes([scene])
        XCTAssertEqual(defaults.data(forKey: key), invalid)
        XCTAssertEqual(defaults.string(forKey: MenuBarSceneMonitor.appliedKey), "Work")
        XCTAssertTrue(monitor.scenes.isEmpty)
        defaults.removeObject(forKey: key)
        monitor.setScenes([scene])
        let stale = MenuBarSceneMonitor(defaults: defaults)
        XCTAssertEqual(stale.scenes, [scene])
        monitor.setScenes([])
        stale.setScenes([scene])
        XCTAssertTrue(MenuBarSceneMonitor(defaults: defaults).scenes.isEmpty)

        let preset = MenuBarPresets.Preset(name: "Work", sections: [:])
        defaults.set(invalid, forKey: MenuBarPresets.listKey)
        XCTAssertFalse(MenuBarPresets.update(in: defaults) { $0 + [preset] })
        XCTAssertEqual(defaults.data(forKey: MenuBarPresets.listKey), invalid)
        defaults.removeObject(forKey: MenuBarPresets.listKey)
        XCTAssertTrue(MenuBarPresets.update(in: defaults) { $0 + [preset] })
        XCTAssertEqual(MenuBarPresets.read(defaults), [preset])
    }
}
