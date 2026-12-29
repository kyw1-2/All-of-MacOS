import AppKit
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.2 (re-review 09): placing windows, displays and scenes.
@MainActor
final class AOM92WindowTests: XCTestCase {
    func testActionsUnderTheCursorNeedNoWindowOfTheAppInFront() {
        let actions = ActionType.allCases.filter { "\($0)".hasSuffix("WindowUnderCursor") && $0.category == .windowManagement
            && $0 != .togglePinWindowUnderCursor }
        XCTAssertEqual(Set(actions), Set(WindowManager.underPointer.keys))
        for action in actions { XCTAssertFalse(action.needsFocusedWindow, action.rawValue) }
    }

    func testABatchOfWindowsGoesAppByApp() {
        func saved(_ pid: pid_t, _ x: CGFloat) -> WindowManager.Saved {
            .init(target: .init(window: AXUIElementCreateApplication(pid), pid: pid), frame: CGRect(x: x, y: 0, width: 10, height: 10))
        }
        let groups = WindowManager.byApp([saved(7, 1), saved(3, 2), saved(7, 3), saved(9, 4), saved(3, 5)])
        XCTAssertEqual(groups.map { $0.map(\.frame.minX) }, [[1, 3], [2, 5], [4]])
        XCTAssertTrue(WindowManager.byApp([]).isEmpty)
    }

    func testPinLookupKeepsTheWindowWalkOffMain() async {
        let probe: @Sendable (AXDeadline) -> [Int] = { limit in
            var onMain = 0
            let frame = CGRect(x: 12, y: 25, width: 800, height: 640)
            let found = WindowPinningService.matchForPin(Array(0..<20), frame: frame, title: "Doc", limit: limit) { index in
                if Thread.isMainThread { onMain += 1 }
                var facts = AOMAX.WindowFacts()
                facts.frame = frame
                facts.isMinimized = index != 12
                return facts
            }
            return [found ?? -1, onMain]
        }
        XCTAssertEqual(probe(AXDeadline(budget: 1)), [12, 20])
        let result = await WindowPinningService.readForPin(probe)
        XCTAssertEqual(result, [12, 0])
    }

    func testOnlyOtherMonitorsAreAskedAgain() {
        func monitor(_ id: CGDirectDisplayID, _ uuid: String) -> DisplayTarget {
            DisplayTarget(id: uuid, displayID: id, name: "Studio", isBuiltIn: false)
        }
        let two = [monitor(1, "A"), monitor(2, "B")]
        XCTAssertTrue(DisplayMediaKeys.same(two, two.reversed()), "the main display changed")
        XCTAssertFalse(DisplayMediaKeys.same(two, [two[0]]))
        XCTAssertFalse(DisplayMediaKeys.same(two, [monitor(1, "A"), monitor(3, "B")]), "a new number is a new port")
        XCTAssertFalse(DisplayMediaKeys.same(two, [monitor(1, "A"), monitor(2, "C")]))
    }

    func testReusedDisplayNumberDoesNotInheritPendingRevert() {
        let first = DisplayModeOption(pointWidth: 1920, pointHeight: 1080, pixelWidth: 1920, pixelHeight: 1080, refreshRate: 60)
        let current = DisplayModeOption(pointWidth: 1280, pointHeight: 720, pixelWidth: 1280, pixelHeight: 720, refreshRate: 60)
        func revert(_ monitor: String?, pending: String?) -> DisplayModeOption? {
            DisplayControlService.revertMode(monitor: monitor, pendingMonitor: pending, original: first, current: current)
        }
        XCTAssertEqual(revert("A", pending: "A"), first, "several changes on A still go back to the first setting")
        XCTAssertEqual(revert("B", pending: "A"), current)
        XCTAssertEqual(revert(nil, pending: nil), current)
        XCTAssertNil(DisplayControlService.revertMode(monitor: "B", pendingMonitor: "A", original: first, current: nil))
    }

    func testASceneOpensItsAppsTogether() {
        var scene = SceneProfile(name: "Work")
        scene.launchApps = ["a", "b", "c"].map { SceneApp(bundleID: $0, name: $0) }
        scene.layoutName = "Two up"
        scene.keepAwakeMinutes = 30
        scene.quitApps = ["d", "e"].map { SceneApp(bundleID: $0, name: $0) }
        let steps = ScenePlanner.steps(scene), groups = ScenePlanner.groups(steps)
        XCTAssertEqual(groups.map(\.count), [3, 1, 1, 2])
        XCTAssertEqual(groups.flatMap { $0 }, steps, "in the same order")
        XCTAssertTrue(ScenePlanner.groups([]).isEmpty)
    }

    func testOnlyANormalWindowCountsAsOne() {
        func window(_ pid: pid_t, layer: Int = 0, height: CGFloat = 400) -> [String: Any] {
            [kCGWindowOwnerPID as String: pid, kCGWindowLayer as String: layer,
             kCGWindowBounds as String: ["X": 0, "Y": 0, "Width": 300, "Height": height] as [String: CGFloat]]
        }
        XCTAssertEqual(SceneWindows.owners(in: [window(1), window(1), window(2, layer: 25), window(3, height: 22), window(4)]), [1, 4])
    }

    // MARK: Re-review 09-7

    func testAPinnedWindowIsLookedAtOftenOnlyWhileItIsWorkedIn() {
        XCTAssertEqual(WindowPinningService.pace(isWorkedIn: false, appsTell: true), 1)
        XCTAssertEqual(WindowPinningService.pace(isWorkedIn: false, appsTell: false), 0.4)
        XCTAssertEqual(WindowPinningService.pace(isWorkedIn: true, appsTell: true), 0.15, "the pointer leaves unannounced")
    }

    func testAWindowWithoutAnAppTellsNothing() {
        XCTAssertFalse(WindowNews(of: AXUIElementCreateApplication(-1), pid: -1) {}?.tellsOfMoves ?? false)
    }

    /// 07-30: the switcher's pictures go some minutes after it closes, and
    /// stay while it is open.
    func testTheSwitcherLetsItsPicturesGo() async throws {
        let context = try XCTUnwrap(AOMBitmap.context(width: 4, height: 4))
        let picture = try XCTUnwrap(context.makeImage())
        let cache = SwitcherThumbnailCache()
        cache.store(picture, for: 7)
        cache.closed(for: 0.05)
        cache.opened()
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertNotNil(cache.image(for: 7), "opened again in time")
        cache.closed(for: 0.05)
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertNil(cache.image(for: 7))
        XCTAssertEqual(SwitcherThumbnailCache.keptAfterClosing, 300)
    }

    /// 09-6: a drag is followed only while a window can be coming along.
    func testADragOfTextIsLeftAloneAfterAMoment() {
        let window = CGRect(x: 100, y: 100, width: 800, height: 600)
        let text = SnapDragWatch(window: window, press: CGPoint(x: 400, y: 500), began: 10)
        XCTAssertEqual(text.verdict(window, pointer: CGPoint(x: 450, y: 500), at: 10.1), .wait)
        XCTAssertEqual(text.verdict(window, pointer: CGPoint(x: 410, y: 500), at: 12), .wait, "hardly moved yet")
        XCTAssertEqual(text.verdict(window, pointer: CGPoint(x: 480, y: 500), at: 10.4), .somethingElse)
        XCTAssertEqual(text.verdict(nil, pointer: CGPoint(x: 410, y: 500), at: 10.1), .somethingElse, "it closed")
    }

    func testAWindowIsFollowedByItsTitleBarAndByItsBackground() {
        let window = CGRect(x: 100, y: 100, width: 800, height: 600)
        let background = SnapDragWatch(window: window, press: CGPoint(x: 400, y: 500), began: 10)
        XCTAssertEqual(background.verdict(window.offsetBy(dx: 40, dy: 0), pointer: CGPoint(x: 440, y: 500), at: 10.4), .moved)
        let title = SnapDragWatch(window: window, press: CGPoint(x: 400, y: 110), began: 10)
        XCTAssertEqual(title.verdict(window, pointer: CGPoint(x: 400, y: 30), at: 15), .wait, "held against the menu bar")
        let wider = CGRect(x: 100, y: 100, width: 900, height: 600)
        XCTAssertNotEqual(title.verdict(wider, pointer: CGPoint(x: 500, y: 110), at: 10.4), .moved, "an edge was pulled")
    }

    /// 09-8: the dark parts cover the display around the hole, each place once.
    func testASpotlightsDarkPartsCoverTheRestOfTheDisplay() {
        let display = CGRect(x: 0, y: 0, width: 1000, height: 600)
        for origin in [CGPoint(x: 300, y: 200), CGPoint(x: -140, y: -140), CGPoint(x: 860, y: 460), CGPoint(x: 400, y: 460)] {
            let hole = CGRect(origin: origin, size: CGSize(width: 280, height: 280))
            let parts = DarkScreen.around(hole, in: display) + [hole.intersection(display)]
            XCTAssertEqual(parts.map { $0.width * $0.height }.reduce(0, +), 600_000, accuracy: 0.1)
            for (index, one) in parts.enumerated() {
                for other in parts.dropFirst(index + 1) {
                    let both = one.intersection(other)
                    XCTAssertTrue(both.isNull || both.width * both.height == 0)
                }
            }
        }
        XCTAssertEqual(DarkScreen.around(CGRect(x: 5000, y: 0, width: 10, height: 10), in: display), [display, .zero, .zero, .zero])
        XCTAssertEqual(DarkScreen.around(.null, in: display), [display, .zero, .zero, .zero], "no hole: all dark")
    }

    /// 09-9: each corner is dark outside the arc and open towards the hole.
    func testTheHolesCornersAreRound() {
        for right in [false, true] {
            for top in [false, true] {
                let path = DarkScreen.corner(12, right: right, top: top)
                func at(_ x: CGFloat, _ y: CGFloat) -> Bool { path.contains(CGPoint(x: right ? 12 - x : x, y: top ? 12 - y : y)) }
                XCTAssertTrue(at(1, 1), "the outer corner")
                XCTAssertFalse(at(11, 11), "towards the hole")
                XCTAssertFalse(at(4, 4), "just inside the arc")
                let box = path.boundingBoxOfPath
                for (side, wanted) in [(box.minX, 0), (box.minY, 0), (box.maxX, 12), (box.maxY, 12)] {
                    XCTAssertEqual(side, CGFloat(wanted), accuracy: 0.001)
                }
            }
        }
    }

    func testAStrokeStaysOrFades() {
        let view = PresenterCanvasView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        view.beginStroke(at: CGPoint(x: 10, y: 10), color: .systemRed, width: 4)
        view.extendStroke(to: CGPoint(x: 100, y: 10), straight: false)
        view.extendStroke(to: CGPoint(x: 100, y: 80), straight: false)
        XCTAssertEqual(view.strokes[0].layer.path?.boundingBox, CGRect(x: 10, y: 10, width: 90, height: 70))
        view.extendStroke(to: CGPoint(x: 10, y: 80), straight: true)
        XCTAssertEqual(view.strokes[0].layer.path?.boundingBox, CGRect(x: 10, y: 10, width: 0, height: 70), "Shift draws a straight line")
        XCTAssertTrue(view.endStroke(fade: 0))
        XCTAssertNil(view.strokes[0].fadesAt)
        XCTAssertFalse(view.endStroke(fade: 2), "it ended before")
        view.beginStroke(at: CGPoint(x: 50, y: 50), color: .systemBlue, width: 4)
        XCTAssertTrue(view.endStroke(fade: 2))
        XCTAssertNotNil(view.strokes[1].fadesAt)
        view.removeLastStroke()
        XCTAssertEqual(view.strokes.count, 1)
    }

    /// 09-14: a slow app gets the newest place, not every one on the way.
    func testAWindowGoesToTheNewestPlaceOnly() {
        let started = expectation(description: "the first place is being sent"), sent = expectation(description: "the last place was sent")
        let answer = DispatchSemaphore(value: 0)
        let places = AOMLocked([CGFloat]())
        let sender = WindowPlaceSender { frame in
            places.withValue { $0.append(frame.minX) }
            if frame.minX == 1 { started.fulfill(); answer.wait() }
            if frame.minX == 9 { sent.fulfill() }
        }
        sender.send(CGRect(x: 1, y: 0, width: 10, height: 10))
        wait(for: [started], timeout: 10)
        for x in 2...9 { sender.send(CGRect(x: x, y: 0, width: 10, height: 10)) }
        answer.signal()
        wait(for: [sent], timeout: 10)
        XCTAssertEqual(places.value, [1, 9])
    }

    /// 09-11: where no title-bar gesture starts is just what the band leaves.
    func testAWindowsBodyStartsBelowItsTopBand() {
        let window = CGRect(x: 100, y: 50, width: 800, height: 600)
        let body = SwishSnap.belowPreFilterBand(of: window)
        for y in stride(from: 50.0, through: 649, by: 0.5) {
            XCTAssertNotEqual(body.contains(CGPoint(x: 300, y: y)),
                              SwishSnap.inPreFilterBand(pointerY: y, windowTop: window.minY, anywhere: false), "\(y)")
        }
        XCTAssertTrue(SwishSnap.belowPreFilterBand(of: CGRect(x: 0, y: 0, width: 300, height: 90)).isNull)
    }

    /// 09-12: what a layout keeps of a window, from what its app told at once.
    func testASavedWindowKeepsItsPlaceOnItsDisplay() {
        let screens = [(frame: CGRect(x: 0, y: 0, width: 1000, height: 800), visible: CGRect(x: 0, y: 25, width: 1000, height: 700)),
                       (frame: CGRect(x: 1000, y: 0, width: 2000, height: 1000), visible: CGRect(x: 1000, y: 0, width: 2000, height: 1000))]
        let window = WindowManager.OpenWindow(
            target: WindowManager.Target(window: AXUIElementCreateSystemWide(), pid: 1), bundleID: "com.example.notes",
            title: "Notes", identifier: "main", frame: CGRect(x: 1500, y: 250, width: 1000, height: 500))
        XCTAssertEqual(window.placement(screens: screens, displayIDs: ["one", "two"]),
                       SavedWindowPlacement(bundleID: "com.example.notes", title: "Notes", identifier: "main", displayID: "two",
                                            normalizedFrame: CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)))
        XCTAssertNil(window.placement(screens: screens, displayIDs: ["one", ""]), "a display without an identity")
    }

    /// 09-20: the menu search finds an item by any of its names.
    func testAMenuItemIsFoundByAnyOfItsNames() {
        let names: Set<String> = ["Move Tab to New Window", "탭을 새로운 윈도우로 이동", " "]
        let items: [(title: String?, enabled: Bool)] = [(nil, true), ("", true), ("move tab to new window…", false), ("탭을 새로운 윈도우로 이동...", true)]
        XCTAssertEqual(AXMenuSearch.firstEnabled(items, titles: names), 3)
        XCTAssertNil(AXMenuSearch.firstEnabled(Array(items.prefix(3)), titles: names), "off, or without a name")
    }

    /// 09-17: a window closed in Mission Control leaves the other buttons alone.
    func testMissionControlButtonsStayWithTheirWindows() {
        XCTAssertEqual(MissionControlOverlayService.places(of: ["b", "c"], in: ["a", "b", "c"]), [1, 2])
        XCTAssertEqual(MissionControlOverlayService.places(of: ["new", "a", "b"], in: ["a", "b"]), [nil, 0, 1])
        XCTAssertEqual(MissionControlOverlayService.places(of: ["x", "x", "x"], in: ["x", "y", "x"]), [0, 2, nil], "the same title twice")
        let one = MissionControlThumbnail(title: "Notes", identifier: "com.example.notes.space.1", frame: .zero)
        let moved = MissionControlThumbnail(title: "Notes", identifier: "com.example.notes.space.1", frame: CGRect(x: 9, y: 9, width: 9, height: 9))
        XCTAssertEqual(MissionControlOverlayService.key(one), MissionControlOverlayService.key(moved))
    }

    /// 10-42, 10-16: a new picture is the card's own news, and one taken a
    /// moment ago is taken no second time.
    @MainActor func testAWindowsPictureLeavesTheListAlone() throws {
        let switcher = WindowSwitcherController()
        switcher.groupsByApp = false
        func window(_ id: CGWindowID, _ title: String, _ app: String, _ pid: pid_t) -> WindowSwitcherController.Item {
            .init(id: id, title: title, appName: app, icon: nil, axWindow: nil, pid: pid, picture: .init())
        }
        switcher.items = [window(1, "Notes", "Notes", 10), window(2, "GitHub", "Safari", 20), window(3, "Ideas", "Notes", 10)]
        XCTAssertEqual(switcher.visibleItems.map(\.id), [1, 2, 3])
        switcher.groupsByApp = true
        XCTAssertEqual(switcher.visibleItems.map(\.id), [1, 3, 2])
        switcher.query = "git"
        XCTAssertEqual(switcher.visibleItems.map(\.id), [2])
        switcher.query = ""
        switcher.items.removeFirst()
        XCTAssertEqual(switcher.visibleItems.map(\.id), [2, 3])

        let image = try XCTUnwrap(AOMBitmap.context(width: 4, height: 4)?.makeImage())
        var news = 0
        let heard = switcher.objectWillChange.sink { news += 1 }
        switcher.items[0].picture.image = image
        XCTAssertEqual(news, 0)
        XCTAssertNotNil(switcher.visibleItems[0].picture.image)
        heard.cancel()

        let cache = SwitcherThumbnailCache()
        XCTAssertFalse(cache.isFresh(7))
        cache.store(image, for: 7)
        XCTAssertTrue(cache.isFresh(7))
        XCTAssertFalse(cache.isFresh(7, within: 0))
    }
}
