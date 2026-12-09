import AppKit
import Security
import XCTest
@testable import AllOfMacOS

/// 7.34: the review of the Capture studio and the Audio master line, and the
/// clipboard incident of 2026-12-01 (pinboards unloaded for a whole run).
final class AOM734Tests: XCTestCase {
    // MARK: Clipboard: a locked history asks again when someone is back

    func testALockedHistoryAsksAgainWhenSomeoneIsBack() {
        typealias Store = ClipboardStore
        // A dark wake or a locked Keychain: try again on wake, unlock or open.
        XCTAssertTrue(Store.shouldRetryWhenPresent(status: .transientFailure, keychainStatus: errSecInteractionNotAllowed,
                                                   isLoading: false, since: 60))
        XCTAssertTrue(Store.shouldRetryWhenPresent(status: .transientFailure, keychainStatus: errSecInDarkWake,
                                                   isLoading: false, since: 60))
        XCTAssertTrue(Store.shouldRetryWhenPresent(status: .transientFailure, keychainStatus: nil,
                                                   isLoading: false, since: 60))
        // A prompt the person declined waits for Try Again.
        XCTAssertFalse(Store.shouldRetryWhenPresent(status: .transientFailure, keychainStatus: errSecUserCanceled,
                                                    isLoading: false, since: 60))
        XCTAssertFalse(Store.shouldRetryWhenPresent(status: .transientFailure, keychainStatus: errSecAuthFailed,
                                                    isLoading: false, since: 60))
        // Never two reads at once, never a burst of prompts, nothing to retry.
        XCTAssertFalse(Store.shouldRetryWhenPresent(status: .transientFailure, keychainStatus: nil, isLoading: true, since: 60))
        XCTAssertFalse(Store.shouldRetryWhenPresent(status: .transientFailure, keychainStatus: nil, isLoading: false, since: 3))
        XCTAssertFalse(Store.shouldRetryWhenPresent(status: .ok, keychainStatus: nil, isLoading: false, since: 60))
        XCTAssertFalse(Store.shouldRetryWhenPresent(status: .unreadableArchive, keychainStatus: nil, isLoading: false, since: 60))
    }

    func testTheShelfAndThePageRetryAndShowTheLock() throws {
        let views = Self.root.appendingPathComponent("Views")
        let panel = try String(contentsOf: views.appendingPathComponent("ClipboardPanel.swift"), encoding: .utf8)
        XCTAssertTrue(panel.contains("ClipboardStore.shared.retryLockedStorage()"))
        let shelf = try String(contentsOf: views.appendingPathComponent("Clipboard/ClipboardPanelView.swift"), encoding: .utf8)
        XCTAssertTrue(shelf.contains("Label(\"Pinboards locked\", systemImage: \"lock.fill\")"))
        let page = try String(contentsOf: views.appendingPathComponent("ClipboardStudioView.swift"), encoding: .utf8)
        XCTAssertTrue(page.contains("store.retryLockedStorage()"))
    }

    // MARK: Capture: Fit and actual size

    func testFitNeverScalesAboveActualSize() {
        let small = CaptureStageGeometry.fitRect(content: CGSize(width: 400, height: 300), in: CGSize(width: 1000, height: 800), inset: 20)
        XCTAssertEqual(small, CGRect(x: 300, y: 250, width: 400, height: 300))
        let large = CaptureStageGeometry.fitRect(content: CGSize(width: 2000, height: 1000), in: CGSize(width: 1000, height: 800), inset: 20)
        XCTAssertEqual(large.width, 960, accuracy: 0.001)
        XCTAssertEqual(large.height, 480, accuracy: 0.001)
        XCTAssertEqual(large.minX, 20, accuracy: 0.001)
        XCTAssertEqual(large.minY, 160, accuracy: 0.001)
    }

    func testAClickCentresThatPointAtActualSize() {
        let fit = CGRect(x: 20, y: 160, width: 960, height: 480)
        let content = CGSize(width: 2000, height: 1000)
        XCTAssertEqual(CaptureStageGeometry.panCentring(CGPoint(x: 500, y: 400), fit: fit, content: content), .zero)
        // The top-left corner: the capture moves right and down by half its size.
        XCTAssertEqual(CaptureStageGeometry.panCentring(CGPoint(x: 20, y: 160), fit: fit, content: content),
                       CGSize(width: 1000, height: 500))
        XCTAssertNil(CaptureStageGeometry.panCentring(CGPoint(x: 5, y: 5), fit: fit, content: content))
    }

    func testPanningStopsAtTheCapturesEdges() {
        let mat = CGSize(width: 1000, height: 800)
        XCTAssertEqual(CaptureStageGeometry.clamped(CGSize(width: -9_999, height: 9_999), content: CGSize(width: 2000, height: 1000), mat: mat),
                       CGSize(width: -500, height: 100))
        // A capture smaller than the mat stays centred.
        XCTAssertEqual(CaptureStageGeometry.clamped(CGSize(width: 40, height: -40), content: CGSize(width: 300, height: 200), mat: mat), .zero)
    }

    func testTheStudioIgnoresKeysWithNothingListedAndDragsFrames() throws {
        let capture = try String(contentsOf: Self.root.appendingPathComponent("Views/CaptureStudioView.swift"), encoding: .utf8)
        XCTAssertTrue(capture.contains("guard !entries.isEmpty else { return .ignored }"))
        let strip = capture.components(separatedBy: "private struct CaptureFilmstrip")[1].components(separatedBy: "private struct CaptureStageCanvas")[0]
        XCTAssertTrue(strip.contains(".onDrag { CaptureItemActions.dragProvider(entry) }"))
        XCTAssertTrue(capture.contains("Text(\"100%\").tag(true)"))
    }

    // MARK: Audio: the master line is a control; the channels follow it

    func testAudioOpensOnAMasterControlThenTheChannels() throws {
        let audio = try String(contentsOf: Self.root.appendingPathComponent("Views/AudioWorkspaceView.swift"), encoding: .utf8)
        let page = audio.components(separatedBy: "var body: some View {")[1].components(separatedBy: "// MARK: Inspector")[0]
        let master = try XCTUnwrap(page.range(of: "AudioMasterLine(service: service, devicesShown: $devicesShown)"))
        let devices = try XCTUnwrap(page.range(of: "if devicesShown {"))
        let mixer = try XCTUnwrap(page.range(of: "applicationsCard"))
        // 7.41 (UI/UX review A1): the apps follow the master line; the
        // device cards come after them, even when Devices is open.
        XCTAssertLessThan(master.lowerBound, mixer.lowerBound)
        XCTAssertLessThan(mixer.lowerBound, devices.lowerBound)
        // The line sets the volume and mutes in place; the devices card no
        // longer repeats the output's row.
        let line = audio.components(separatedBy: "private struct AudioMasterLine")[1].components(separatedBy: "private struct OutputBoostRow")[0]
        XCTAssertTrue(line.contains("AudioOutputService.shared.setVolume(percent: newValue)"))
        XCTAssertTrue(line.contains("AudioOutputService.shared.toggleOutputMute"))
        XCTAssertFalse(audio.contains("OutputDeviceRow("))
        XCTAssertTrue(audio.contains("@AppStorage(\"AOMAudioDevicesShown\") private var devicesShown = false"))
    }

    // MARK: Workspace: back to your work first

    func testWorkspaceLeadsWithRecentWorkBeforeTheTools() throws {
        let home = try String(contentsOf: Self.root.appendingPathComponent("Views/HomeDashboardView.swift"), encoding: .utf8)
        let body = home.components(separatedBy: "var body: some View {")[1]
        // 7.38 (review): stacked below the rail's width; with the rail,
        // recent activity heads the main column (AOM738Tests).
        let resume = try XCTUnwrap(body.range(of: "if showsOverview && !usesRail { resumeRow(snapshot) }"))
        let tools = try XCTUnwrap(body.range(of: "mainColumn(snapshot)"))
        XCTAssertLessThan(resume.lowerBound, tools.lowerBound)
        let column = home.components(separatedBy: "private func mainColumn(")[1].components(separatedBy: "private func resumeRow(")[0]
        XCTAssertFalse(column.contains("quickActions"), "quick actions moved up beside recent activity")
        let rail = home.components(separatedBy: "private func overviewRail(")[1].components(separatedBy: "// MARK: Hero")[0]
        XCTAssertFalse(rail.contains(".recent"), "recent activity is not repeated in the rail")
    }

    // MARK: Menu Bar: the map first (spec §13, UX-05)

    @MainActor
    func testIdenticalMenuBarIconsDifferBySectionAndPlace() {
        func icon(_ ordinal: Int, x: CGFloat) -> AOMMenuShelfItem {
            AOMMenuShelfItem(pid: 7, ownerBundleID: "com.example.vpn", ownerName: "VPN", title: "VPN", axIdentifier: "",
                             ordinal: ordinal, siblings: 2, frame: CGRect(x: x, y: 0, width: 24, height: 24), axDescription: "VPN")
        }
        let first = MenuBarLayoutItem(item: icon(0, x: 100), section: .shown)
        let second = MenuBarLayoutItem(item: icon(1, x: 140), section: .shown)
        let lanes = MenuBarLayoutPolicy.lanes([second, first])
        let names = [first, second].map { MenuBarMap.accessibilityName($0, in: lanes) }
        XCTAssertEqual(names, ["VPN, Shown, 1 of 2", "VPN, Shown, 2 of 2"])
        XCTAssertEqual(MenuBarMap.positionText(second, in: lanes), "2 of 2 in Shown, from the left")
        // Without hiding only Shown is a place an icon can go.
        XCTAssertTrue(MenuBarMap.allows(.shown, hiderOn: false))
        XCTAssertFalse(MenuBarMap.allows(.hidden, hiderOn: false))
        XCTAssertTrue(MenuBarMap.allows(.alwaysHidden, hiderOn: true))
        XCTAssertEqual(MenuBarMap.order, [.alwaysHidden, .hidden, .shown], "left to right, as in the menu bar")
    }

    func testMenuBarPageLeadsWithTheMapAndMovesThePanesToAMenu() throws {
        let views = Self.root.appendingPathComponent("Views/MenuBar")
        let page = try String(contentsOf: views.appendingPathComponent("MenuBarControlPage.swift"), encoding: .utf8)
        XCTAssertFalse(page.contains("MenuBarPaneNavigation"), "no pane list beside the map")
        XCTAssertTrue(page.contains("Label(\"Settings\", systemImage: \"gearshape\")"))
        XCTAssertTrue(page.contains("Label(\"Menu Bar Layout\", systemImage: \"chevron.left\")"))
        let editor = try String(contentsOf: views.appendingPathComponent("MenuBarLayoutEditor.swift"), encoding: .utf8)
        let map = try XCTUnwrap(editor.range(of: "MenuBarMap(lanes: lanes"))
        let lanes = try XCTUnwrap(editor.range(of: "strip(section, items: lanes[section] ?? [])"))
        XCTAssertLessThan(map.lowerBound, lanes.lowerBound, "the map comes before the three lanes")
        // A locked icon offers the guide and the manual path, never a move.
        XCTAssertTrue(editor.contains("Button(\"Setup Guide…\")"))
    }

    // MARK: Clipboard: the lock says why, when, and Try Again (UX-03)

    func testTheLockNoticeIsShortAndOnBothSurfaces() throws {
        XCTAssertLessThanOrEqual(ClipboardEmptyContent.lockReason.count, 60)
        XCTAssertLessThanOrEqual(ClipboardEmptyContent.lockRetryTimes.count, 60)
        let views = Self.root.appendingPathComponent("Views")
        let page = try String(contentsOf: views.appendingPathComponent("ClipboardStudioView.swift"), encoding: .utf8)
        XCTAssertTrue(page.contains("ClipboardLockNotice(store: store)"))
        let shelf = try String(contentsOf: views.appendingPathComponent("Clipboard/ClipboardPanelView.swift"), encoding: .utf8)
        XCTAssertTrue(shelf.contains("ClipboardLockNotice(store: store, compact: true)"))
        XCTAssertTrue(shelf.contains("if store.storageStatus == .transientFailure {\n                                Button(\"Try Again\")"))
    }

    // MARK: Settings rows are setting rows (UX-04)

    func testSettingsRowsDrawThroughTheSharedSettingRow() throws {
        let hub = try String(contentsOf: Self.root.appendingPathComponent("Views/SettingsHub.swift"), encoding: .utf8)
        let shell = hub.components(separatedBy: "struct HubRowShell")[1].components(separatedBy: "enum HubChoiceStyle")[0]
        XCTAssertTrue(shell.contains("AOMSettingRow(title, detail:"))
        XCTAssertFalse(shell.contains("HStack("), "one row drawing for Settings and every page")
        XCTAssertEqual(AOMSize.rowStandard, 30)
        XCTAssertEqual(AOMSize.rowDetail, 38)
    }

    static var root: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("AllOfMacOS")
    }
}
