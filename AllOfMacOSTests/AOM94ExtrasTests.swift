import AppKit
import CoreGraphics
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.4: the helpers of December 24, without a key, a window or a sound: what
/// they decide, and that one that is off runs nothing.
@MainActor
final class AOM94ExtrasTests: XCTestCase {
    private func freshDefaults(_ name: String = #function) -> UserDefaults {
        let suite = "AOM94ExtrasTests.\(name)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return defaults
    }

    // MARK: Switches

    private final class Fake: AOMExtraService {
        var log: [String] = []
        func start() { log.append("start") }
        func stop() { log.append("stop") }
        func settingsChanged() { log.append("changed") }
    }

    func testAHelperRunsOnlyWhileItIsOn() {
        let defaults = freshDefaults()
        var made: [AOMExtra: Fake] = [:]
        let extras = AOMExtras(defaults: defaults) { extra in
            let fake = Fake()
            made[extra] = fake
            return fake
        }
        extras.refresh()
        XCTAssertTrue(made.isEmpty, "Off, nothing is even made")
        extras.set(.finderCut, on: true)
        XCTAssertEqual(extras.runningNow, [.finderCut])
        extras.set(.finderCut, on: true)
        XCTAssertEqual(made[.finderCut]?.log, ["start"], "Once")
        extras.set(.finderCut, on: false)
        XCTAssertEqual(made[.finderCut]?.log, ["start", "stop"])
        extras.set(.archivePreview, on: true)
        XCTAssertTrue(extras.runningNow.isEmpty, "macOS has the switch of an extension")
        extras.set(.volumeLimit, on: true)
        extras.end()
        XCTAssertEqual(made[.volumeLimit]?.log, ["start", "stop"], "What it changed goes back when AOM quits")
        XCTAssertTrue(AOMExtras.isOn(.volumeLimit, in: defaults), "It is on again next time")
    }

    func testAllStartOffAndAreNamedShortly() {
        let defaults = freshDefaults()
        for extra in AOMExtra.allCases {
            XCTAssertFalse(AOMExtras.isOn(extra, in: defaults), extra.rawValue)
            XCTAssertLessThanOrEqual(extra.detail.count, 72, extra.rawValue)
            XCTAssertFalse(extra.detail.hasSuffix("."), extra.rawValue)
            XCTAssertTrue(extra.keywords.contains { $0.unicodeScalars.contains { (0xAC00...0xD7A3).contains($0.value) } }, "Found in Korean: \(extra.rawValue)")
            XCTAssertNotNil(NSImage(systemSymbolName: extra.symbol, accessibilityDescription: nil), "\(extra.rawValue): \(extra.symbol)")
        }
        XCTAssertEqual(Set(AOMExtra.allCases.map(\.title)).count, AOMExtra.allCases.count)
    }

    func testTheirRowsAreInSettingsAndFoundInKorean() {
        let items = SettingsCatalog.extraItems()
        XCTAssertEqual(Set(items.map(\.id)).count, items.count)
        for (group, rows) in Dictionary(grouping: items, by: { $0.group ?? "" }) {
            XCTAssertFalse(group.isEmpty)
            XCTAssertLessThanOrEqual(rows.count, 8, group)
        }
        for extra in AOMExtra.built where extra.hasSwitch {
            guard case .settings(let category) = extra.place else { continue }
            XCTAssertTrue(items.contains { $0.id == extra.rawValue && $0.category == category }, extra.rawValue)
        }
        XCTAssertFalse(SettingsSearch.sections(in: items, query: "창 옮기기", category: .windows).isEmpty)
        XCTAssertTrue(AOMFeatureSearch.matches(.audio, query: "음량 제한"))
    }

    // MARK: Accessibility on macOS 27.3

    func testAFewAppsAreNotAllApps() {
        XCTAssertEqual(AOMAccessibilityReach.of(trusted: false, everything: nil), .none)
        XCTAssertEqual(AOMAccessibilityReach.of(trusted: true, everything: nil), .all, "Before 27.3 there is one kind")
        XCTAssertEqual(AOMAccessibilityReach.of(trusted: false, everything: false), .none)
        XCTAssertEqual(AOMAccessibilityReach.of(trusted: true, everything: false), .some)
        XCTAssertEqual(AOMAccessibilityReach.of(trusted: true, everything: true), .all)
        XCTAssertTrue(AOMAccessibilityNotice.words(.some, name: "X").detail.contains("X"))
    }

    // MARK: Drag windows from anywhere

    func testAClickInPlaceReachesTheApp() {
        var machine = WindowGrabMachine()
        let start = CGPoint(x: 100, y: 100)
        let press = machine.pressed(.left, at: start, verb: .move)
        XCTAssertFalse(press.passes)
        XCTAssertEqual(press.effects, [.look(start)])
        XCTAssertEqual(machine.looked(found: true), [])
        XCTAssertEqual(machine.dragged(.left, to: CGPoint(x: 102, y: 101)).effects, [], "A hand that shakes isn't a drag")
        let release = machine.released(.left, at: CGPoint(x: 102, y: 101))
        XCTAssertFalse(release.passes)
        XCTAssertEqual(release.effects, [.giveBackClick(.left, start)])
        XCTAssertTrue(machine.isIdle)
    }

    func testADragCarriesTheWindowFromWhereItWasPressed() {
        var machine = WindowGrabMachine()
        let start = CGPoint(x: 100, y: 100), there = CGPoint(x: 140, y: 100)
        _ = machine.pressed(.left, at: start, verb: .move)
        // The window answers after the mouse has moved on.
        XCTAssertEqual(machine.dragged(.left, to: there).effects, [])
        XCTAssertEqual(machine.looked(found: true), [.begin(.move, from: start), .follow(there)])
        let far = CGPoint(x: 300, y: 200)
        XCTAssertEqual(machine.dragged(.left, to: far).effects, [.follow(far)])
        let end = machine.released(.left, at: far)
        XCTAssertFalse(end.passes)
        XCTAssertEqual(end.effects, [.drop(far)])
    }

    func testWhatCantBeCarriedGetsItsPressBack() {
        var machine = WindowGrabMachine()
        let start = CGPoint(x: 10, y: 10)
        _ = machine.pressed(.left, at: start, verb: .move)
        XCTAssertEqual(machine.looked(found: false), [.giveBackPress(.left, start)])
        XCTAssertTrue(machine.dragged(.left, to: CGPoint(x: 90, y: 90)).passes)
        XCTAssertTrue(machine.released(.left, at: CGPoint(x: 90, y: 90)).passes)
        XCTAssertTrue(machine.isIdle)
        XCTAssertEqual(machine.looked(found: true), [], "An answer that comes too late")
    }

    func testTheRightButtonAndShiftResize() {
        XCTAssertEqual(WindowGrabMachine.verb(.left, shift: false, resizes: true), .move)
        XCTAssertEqual(WindowGrabMachine.verb(.left, shift: true, resizes: true), .resize)
        XCTAssertEqual(WindowGrabMachine.verb(.right, shift: false, resizes: true), .resize)
        XCTAssertNil(WindowGrabMachine.verb(.right, shift: false, resizes: false), "The menu of a right click stays")
        XCTAssertEqual(WindowGrabMachine.verb(.left, shift: true, resizes: false), .move)
        XCTAssertTrue(WindowGrab.Keys.controlCommand.held([.control, .command]))
        XCTAssertTrue(WindowGrab.Keys.controlCommand.held([.control, .command, .shift, .capsLock]))
        XCTAssertFalse(WindowGrab.Keys.controlCommand.held([.control, .command, .option]))
        XCTAssertFalse(WindowGrab.Keys.controlCommand.held([.command]))
    }

    // MARK: Hold ⌘Q to quit

    func testAShortPressExplainsAndALongOneQuits() {
        var machine = HoldToQuit.Machine(options: .init(way: .hold, seconds: 0.6))
        XCTAssertEqual(machine.pressed(12, pid: 7, at: 10), .wait(until: 10.6))
        XCTAssertEqual(machine.looked(at: 10.3), .nothing)
        XCTAssertEqual(machine.released(12, at: 10.4), .explain)
        XCTAssertEqual(machine.looked(at: 10.6), .nothing, "Let go: the timer that was set quits nothing")
        _ = machine.pressed(12, pid: 7, at: 20)
        XCTAssertEqual(machine.looked(at: 20.6), .send)
        XCTAssertEqual(machine.released(12, at: 20.7), .nothing)
    }

    func testTwoPressesQuitOnlyInTimeAndInOneApp() {
        var machine = HoldToQuit.Machine(options: .init(way: .twice, seconds: 1))
        XCTAssertEqual(machine.pressed(12, pid: 7, at: 0), .explain)
        XCTAssertEqual(machine.pressed(12, pid: 7, at: 0.9), .send)
        XCTAssertEqual(machine.pressed(12, pid: 7, at: 2), .explain, "After quitting it starts over")
        XCTAssertEqual(machine.pressed(12, pid: 8, at: 2.2), .explain, "Another app")
        XCTAssertEqual(machine.pressed(13, pid: 8, at: 2.4), .explain, "Another key")
        XCTAssertEqual(machine.pressed(13, pid: 8, at: 3.5), .explain, "Too late")
        machine.letGo()
        XCTAssertEqual(machine.pressed(13, pid: 8, at: 3.6), .explain)
    }

    func testTheAppSwitcherKeepsItsQ() {
        XCTAssertFalse(HoldToQuit.switcherIsUp(since: nil, now: 5) { 100 })
        XCTAssertTrue(HoldToQuit.switcherIsUp(since: 4, now: 5) { 3 }, "⌘ has been down since before ⇥")
        XCTAssertFalse(HoldToQuit.switcherIsUp(since: 4, now: 5) { 0.2 }, "⌘ was let go and pressed again")
    }

    func testTheTimeStaysInItsRange() {
        let defaults = freshDefaults()
        XCTAssertEqual(HoldToQuit.Options.read(defaults), .init(way: .hold, seconds: 0.6))
        defaults.set(9.0, forKey: HoldToQuit.secondsKey)
        defaults.set("twice", forKey: HoldToQuit.wayKey)
        XCTAssertEqual(HoldToQuit.Options.read(defaults), .init(way: .twice, seconds: 1.5))
    }

    // MARK: Volume limit

    func testTheLimitOnlyLowers() {
        typealias R = VolumeLimit.Reading
        XCTAssertEqual(VolumeLimit.lowered(R(level: 0.8), limit: 40), 40)
        XCTAssertNil(VolumeLimit.lowered(R(level: 0.4), limit: 40))
        XCTAssertNil(VolumeLimit.lowered(R(level: 0.1), limit: 40), "Never louder")
        XCTAssertNil(VolumeLimit.lowered(R(level: 0.8, isMuted: true), limit: 40))
        XCTAssertNil(VolumeLimit.lowered(R(level: 0.8, isWritable: false), limit: 40))
        XCTAssertNil(VolumeLimit.lowered(R(level: nil), limit: 40))
        XCTAssertNil(VolumeLimit.lowered(R(level: 0.8), before: R(level: 0.5), limit: 40), "Set by hand in the meantime")
        XCTAssertEqual(VolumeLimit.lowered(R(level: 0.8), before: R(level: 0.8), limit: 40), 40)
        XCTAssertEqual(AOMVolumeCapRow.choices(with: 45), [10, 20, 30, 40, 45, 50, 60, 70])
        XCTAssertEqual(AOMVolumeCapRow.choices(with: 40), [10, 20, 30, 40, 50, 60, 70])
    }

    // MARK: Music

    func testMusicIsEndedOnlyWhenNobodyOpenedIt() {
        var signs = MusicGuard.Signs()
        XCTAssertFalse(MusicGuard.ends(always: false, shift: false, signs: signs, at: 100), "Opened by hand")
        signs.playKey = 98
        XCTAssertTrue(MusicGuard.ends(always: false, shift: false, signs: signs, at: 100))
        XCTAssertFalse(MusicGuard.ends(always: false, shift: false, signs: signs, at: 104))
        signs = .init(playKey: nil, headphones: 96)
        XCTAssertTrue(MusicGuard.ends(always: false, shift: false, signs: signs, at: 100))
        XCTAssertTrue(MusicGuard.ends(always: true, shift: false, signs: .init(), at: 100))
        XCTAssertFalse(MusicGuard.ends(always: true, shift: true, signs: .init(), at: 100), "⇧ lets it open")
    }

    func testThePlayKeyIsToldFromTheVolumeKeys() {
        XCTAssertTrue(MusicGuard.isPlayKey(16 << 16 | 0x0a << 8))
        XCTAssertFalse(MusicGuard.isPlayKey(16 << 16 | 0x0b << 8), "Its release")
        XCTAssertFalse(MusicGuard.isPlayKey(0 << 16 | 0x0a << 8), "Volume up")
    }

    // MARK: Cut and paste in Finder

    func testWhatWasCutIsForgottenWithTheNextCopy() {
        let cut = FinderCut.Cut(change: 12, items: 3)
        XCTAssertTrue(cut.isStillThere(change: 12, holdsFiles: true))
        XCTAssertFalse(cut.isStillThere(change: 13, holdsFiles: true))
        XCTAssertFalse(cut.isStillThere(change: 12, holdsFiles: false))
    }

    func testAnAppListKnowsAnAppHoweverItIsWritten() {
        let defaults = freshDefaults()
        let list = AOMAppList(key: "list")
        XCTAssertFalse(list.contains("com.apple.Safari", defaults))
        defaults.set(["com.apple.safari"], forKey: "list")
        XCTAssertTrue(list.contains("com.apple.Safari", defaults))
        XCTAssertFalse(list.contains(nil, defaults))
    }

    // MARK: The Dock

    func testOnlyAQuickClickOnTheFrontAppPutsItAway() {
        let press = DockHide.Press(pid: 5, at: CGPoint(x: 100, y: 20), time: 10)
        let near = CGPoint(x: 102, y: 21)
        XCTAssertTrue(DockHide.isClick(press, releasedAt: near, time: 10.2, front: 5))
        XCTAssertFalse(DockHide.isClick(press, releasedAt: near, time: 10.5, front: 5), "The Dock's menu")
        XCTAssertFalse(DockHide.isClick(press, releasedAt: CGPoint(x: 130, y: 20), time: 10.2, front: 5), "A drag")
        XCTAssertFalse(DockHide.isClick(press, releasedAt: near, time: 10.2, front: 6))
        XCTAssertFalse(DockHide.isClick(nil, releasedAt: near, time: 10.2, front: nil), "Nothing was pressed and nothing is in front")
    }

    func testClicksAwayFromTheEdgesAskNothing() {
        let screens = [CGRect(x: 0, y: 0, width: 1440, height: 900), CGRect(x: 1440, y: -100, width: 1920, height: 1080)]
        XCTAssertTrue(AOMDockPlace.isNearEdge(CGPoint(x: 700, y: 30), screens: screens))
        XCTAssertTrue(AOMDockPlace.isNearEdge(CGPoint(x: 3340, y: 500), screens: screens))
        XCTAssertFalse(AOMDockPlace.isNearEdge(CGPoint(x: 700, y: 500), screens: screens))
        XCTAssertFalse(AOMDockPlace.isNearEdge(CGPoint(x: 700, y: 895), screens: screens), "The menu bar")
    }

    func testAPreviewStandsBesideItsIconAndInsideTheScreen() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900), size = CGSize(width: 400, height: 200)
        let icon = CGRect(x: 700, y: 5, width: 60, height: 60)
        XCTAssertEqual(AOMDockPlace.frame(of: size, beside: icon, side: .bottom, in: screen), CGRect(x: 530, y: 75, width: 400, height: 200))
        let first = AOMDockPlace.frame(of: size, beside: CGRect(x: 10, y: 5, width: 60, height: 60), side: .bottom, in: screen)
        XCTAssertEqual(first.minX, 8)
        let left = AOMDockPlace.frame(of: size, beside: CGRect(x: 5, y: 860, width: 60, height: 40), side: .left, in: screen)
        XCTAssertEqual(left.minX, 75)
        XCTAssertEqual(left.maxY, 892)
        let right = AOMDockPlace.frame(of: size, beside: CGRect(x: 1375, y: 400, width: 60, height: 60), side: .right, in: screen)
        XCTAssertEqual(right.maxX, 1365)
        XCTAssertEqual(AOMDockPlace.side(nil), .bottom)
        XCTAssertEqual(AOMDockPlace.side("left"), .left)
    }

    func testThePointerMayCrossFromTheIconToThePreview() {
        let icon = CGRect(x: 700, y: 5, width: 60, height: 60), panel = CGRect(x: 530, y: 75, width: 400, height: 200)
        XCTAssertTrue(AOMDockPlace.keeps(CGPoint(x: 730, y: 30), item: icon, panel: panel, side: .bottom))
        XCTAssertTrue(AOMDockPlace.keeps(CGPoint(x: 740, y: 70), item: icon, panel: panel, side: .bottom))
        XCTAssertTrue(AOMDockPlace.keeps(CGPoint(x: 540, y: 250), item: icon, panel: panel, side: .bottom))
        XCTAssertFalse(AOMDockPlace.keeps(CGPoint(x: 540, y: 40), item: icon, panel: panel, side: .bottom))
        XCTAssertFalse(AOMDockPlace.keeps(CGPoint(x: 730, y: 500), item: icon, panel: panel, side: .bottom))
    }

    func testThePreviewsFitTheScreen() {
        let card = CGSize(width: 192, height: 144), screen = CGSize(width: 1440, height: 900)
        XCTAssertEqual(DockPreviewModel.columns(1, side: .bottom, card: card, in: screen), 1)
        XCTAssertEqual(DockPreviewModel.columns(8, side: .bottom, card: card, in: screen), 6)
        XCTAssertEqual(DockPreviewModel.columns(4, side: .left, card: card, in: screen), 1)
        XCTAssertEqual(DockPreviewModel.columns(8, side: .left, card: card, in: screen), 2)
        XCTAssertTrue(DockPreviews.shows(1, skipsOne: false))
        XCTAssertFalse(DockPreviews.shows(1, skipsOne: true))
        XCTAssertFalse(DockPreviews.shows(0, skipsOne: false))
        XCTAssertTrue(DockPreviews.shows(2, skipsOne: true))
    }

    // MARK: Quit with the last window

    func testAnAppWithAWindowAnywhereStays() {
        func window(_ id: CGWindowID, onScreen: Bool = true, layer: Int = 0, title: String = "", size: CGFloat = 400) -> SwitcherServerWindow {
            SwitcherServerWindow(windowID: id, pid: 9, title: title, frame: CGRect(x: 0, y: 0, width: size, height: size), layer: layer, isOnScreen: onScreen, alpha: 1)
        }
        typealias W = AOMAppWindows
        XCTAssertFalse(W.hasWindow(server: [], told: .count(0)) { _ in 0 })
        XCTAssertTrue(W.hasWindow(server: [], told: .count(1)) { _ in 0 }, "Minimized, or a question about saving")
        XCTAssertTrue(W.hasWindow(server: [], told: .noAnswer) { _ in 0 }, "Only a clear no quits an app")
        XCTAssertTrue(W.hasWindow(server: [window(1)], told: .count(0)) { _ in 0 })
        XCTAssertTrue(W.hasWindow(server: [window(1, onScreen: false)], told: .count(0)) { _ in 1 }, "On another desktop")
        XCTAssertFalse(W.hasWindow(server: [window(1, onScreen: false, title: "Old")], told: .count(0)) { _ in 0 }, "Closed, and kept by its app")
        XCTAssertTrue(W.hasWindow(server: [window(1, onScreen: false, title: "Old")], told: .count(0)) { _ in nil })
        XCTAssertFalse(W.hasWindow(server: [window(1, layer: 25), window(2, size: 20)], told: .count(0)) { _ in 1 }, "Its menu bar icon")
    }

    func testOnlyTheChosenAppsQuitAndFinderNever() {
        func applies(_ id: String?, regular: Bool = true, every: Bool = false, menuBar: Bool = true) -> Bool {
            LastWindowQuit.applies(id, isRegular: regular, every: every, sparesMenuBarApps: menuBar, chosen: { $0 == "a" }, spared: { $0 == "b" })
        }
        XCTAssertTrue(applies("a"))
        XCTAssertFalse(applies("c"))
        XCTAssertFalse(applies(nil))
        XCTAssertTrue(applies("c", every: true))
        XCTAssertFalse(applies("b", every: true))
        XCTAssertFalse(applies("com.apple.finder", every: true))
        XCTAssertFalse(applies("a", regular: false))
        XCTAssertTrue(applies("a", regular: false, menuBar: false))
        let window = CGRect(x: 100, y: 50, width: 800, height: 600)
        XCTAssertTrue(LastWindowQuit.isAtCloseButton(CGPoint(x: 116, y: 68), of: window))
        XCTAssertFalse(LastWindowQuit.isAtCloseButton(CGPoint(x: 500, y: 68), of: window))
        XCTAssertFalse(LastWindowQuit.isAtCloseButton(CGPoint(x: 116, y: 400), of: window))
    }

    // MARK: The Finder menu

    func testTheMenuShowsWhatFitsTheClick() {
        var plan = FinderMenuPlan()
        let folder = URL(fileURLWithPath: "/tmp/a", isDirectory: true)
        let picture = URL(fileURLWithPath: "/tmp/a/x.png"), text = URL(fileURLWithPath: "/tmp/a/y.txt")
        XCTAssertEqual(plan.shown(at: .init(files: [], folder: folder)), [], "Off")
        plan.isOn = true
        XCTAssertEqual(plan.shown(at: .init(files: [], folder: folder)), [.newFile, .copyPath, .terminal])
        XCTAssertEqual(plan.shown(at: .init(files: [picture], folder: folder)), [.newFile, .copyPath, .terminal, .compress, .annotate])
        plan.folders = ["/tmp/b"]
        plan.items = [.moveTo, .copyPath, .annotate]
        XCTAssertEqual(plan.shown(at: .init(files: [picture, text], folder: folder)), [.moveTo, .copyPath], "In the person's order")
    }

    func testOnlyASealedLinkIsOpenedAndOnlyForHalfAMinute() throws {
        let key = Data(repeating: 7, count: 32), now = Date(timeIntervalSince1970: 1_800_000_000)
        let request = FinderMenuRequest(item: .moveTo, files: ["/tmp/보고서 \"최종\".pdf"], folder: "/tmp", choice: "/tmp/b")
        let link = try XCTUnwrap(request.link(key: key, now: now, number: "1"))
        XCTAssertTrue(FinderMenuRequest.isOne(link))
        let read = try XCTUnwrap(FinderMenuRequest.open(link, key: key, now: now.addingTimeInterval(5)))
        XCTAssertEqual(read.request, request)
        XCTAssertEqual(read.number, "1")
        XCTAssertNil(FinderMenuRequest.open(link, key: Data(repeating: 8, count: 32), now: now), "Another key")
        XCTAssertNil(FinderMenuRequest.open(link, key: key, now: now.addingTimeInterval(60)), "Too old")
        var parts = try XCTUnwrap(URLComponents(url: link, resolvingAgainstBaseURL: false))
        let other = try XCTUnwrap(FinderMenuRequest(item: .moveTo, files: ["/tmp/other"], folder: "/tmp", choice: "/tmp/b").link(key: Data(repeating: 9, count: 32), now: now))
        parts.queryItems = [URLComponents(url: other, resolvingAgainstBaseURL: false)!.queryItems![0], parts.queryItems![1]]
        XCTAssertNil(FinderMenuRequest.open(parts.url!, key: key, now: now), "Another request under the same seal")
        XCTAssertNil(FinderMenuRequest.open(URL(string: "aom://finder?item=moveTo")!, key: key, now: now))
        let relative = try XCTUnwrap(FinderMenuRequest(item: .copyPath, files: ["a"], folder: nil, choice: nil).link(key: key, now: now))
        XCTAssertNil(FinderMenuRequest.open(relative, key: key, now: now))
    }

    func testThePlanIsKeptAndItsKeyStays() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("aom-finder-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var plan = FinderMenuPlan()
        plan.isOn = true
        plan.folders = ["/tmp/한글 폴더"]
        try plan.write(to: folder)
        XCTAssertEqual(FinderMenuPlan.read(folder), plan)
        let key = try XCTUnwrap(FinderMenuPlan.key(folder))
        plan.isOn = false
        try plan.write(to: folder)
        XCTAssertEqual(FinderMenuPlan.key(folder), key)
        let mode = try FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent("key").path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o600)
    }

    func testANewFileNeverReplacesOne() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("aom-new-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data("mine".utf8).write(to: folder.appendingPathComponent("Untitled.txt"))
        XCTAssertEqual(try FinderMenuHost.makeFile("txt", in: folder).lastPathComponent, "Untitled 2.txt")
        XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent("Untitled.txt"), encoding: .utf8), "mine")
        XCTAssertThrowsError(try FinderMenuHost.makeFile("txt", in: folder.appendingPathComponent("gone")))
        XCTAssertEqual(FinderMenuHost.types("txt, .MD  html,txt; ../x"), ["txt", "md", "html", "x"])
        let files = [URL(fileURLWithPath: "/a/b/one.txt"), URL(fileURLWithPath: "/a/b/two.txt"), URL(fileURLWithPath: "/a/c", isDirectory: true)]
        XCTAssertEqual(FinderMenuHost.places(files, nil) { $0.lastPathComponent == "c" }.map(\.path), ["/a/b", "/a/c"])
    }

    // MARK: Archives

    private func tarHeader(_ name: [UInt8], size: Int, kind: Character = "0") -> [UInt8] {
        var block = [UInt8](repeating: 0, count: 512)
        func put(_ text: String, _ at: Int) { for (index, byte) in text.utf8.enumerated() { block[at + index] = byte } }
        for (index, byte) in name.prefix(100).enumerated() { block[index] = byte }
        put("0000644", 100); put(String(format: "%011o", size), 124); put(String(format: "%011o", 1_700_000_000), 136)
        put(String(kind), 156); put("ustar", 257); put("00", 263); put("        ", 148)
        put(String(format: "%06o", block.reduce(0) { $0 + Int($1) }) + "\0 ", 148)
        return block
    }

    private func write(_ bytes: [UInt8], _ name: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("aom-\(UUID().uuidString)-\(name)")
        try Data(bytes).write(to: url)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testATarIsListedWithItsLongAndItsOldKoreanNames() throws {
        let body = [UInt8](repeating: 65, count: 700) + [UInt8](repeating: 0, count: 324)
        let long = "folder/" + String(repeating: "길", count: 60) + ".txt"
        let longBytes = Array(long.utf8) + [0]
        let cp949: [UInt8] = [0xC7, 0xD1, 0xB1, 0xDB, 0x2E, 0x74, 0x78, 0x74] // 한글.txt
        var bytes = tarHeader(Array("folder/".utf8), size: 0, kind: "5")
        bytes += tarHeader(Array("a.txt".utf8), size: 700) + body
        bytes += tarHeader(Array("././@LongLink".utf8), size: longBytes.count, kind: "L") + longBytes + [UInt8](repeating: 0, count: 512 - longBytes.count)
        bytes += tarHeader(Array("cut".utf8), size: 0)
        bytes += tarHeader(cp949, size: 0) + [UInt8](repeating: 0, count: 1024)
        let page = try ArchivePage.read(write(bytes, "x.tar"))
        XCTAssertEqual(page.rows.map(\.path), ["folder/", "a.txt", long, "한글.txt"])
        XCTAssertEqual(page.files, 3)
        XCTAssertEqual(page.size, 700)
        // The same, compressed.
        let raw = try (Data(bytes) as NSData).compressed(using: .zlib) as Data
        let gzip = [0x1F, 0x8B, 8, 0, 0, 0, 0, 0, 0, 3] + [UInt8](raw) + [UInt8](repeating: 0, count: 8)
        XCTAssertEqual(try? ArchivePage.read(write(gzip, "x.tar.gz")).rows, page.rows, "The check sum comes after the list")
        XCTAssertThrowsError(try ArchivePage.read(write(Array("no tar at all".utf8), "y.tar")))
    }

    func testAZipPageIsSafeAndSaysWhatItLeavesOut() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("aom-zip-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("<b>보고서 & \"표\".txt")
        try Data("12345".utf8).write(to: file)
        let zip = folder.appendingPathComponent("a.zip")
        try AOMArchive.create([file], format: .zip, to: zip)
        let page = try ArchivePage.read(zip)
        XCTAssertEqual(page.files, 1)
        XCTAssertEqual(page.size, 5)
        let html = page.html(name: "<script>.zip")
        XCTAssertFalse(html.contains("<script>"))
        XCTAssertTrue(html.contains("&lt;b&gt;보고서 &amp; &quot;표&quot;.txt"))
        XCTAssertEqual(ArchivePage.escaped("a\u{202E}b\n"), "a\u{FFFD}b\u{FFFD}")
        var many = ArchivePage()
        for number in 0..<5_100 { many.add(.init(path: "f\(number)", size: 1, modified: nil)) }
        XCTAssertEqual(many.rows.count, 5_000)
        XCTAssertEqual(many.files, 5_100)
        XCTAssertTrue(many.html(name: "m").contains("are shown"))
    }

    // MARK: Cable and charging

    func testAHubThatMacOSHoldsBackIsExplained() throws {
        let reports = PortReport.reports(PortNode.sample)
        XCTAssertEqual(reports.map(\.title), ["USB-C port 1", "USB-C port 2"])
        let hub = try XCTUnwrap(reports.first)
        XCTAssertEqual(hub.summary, "USB 2 · Display")
        XCTAssertTrue(hub.lines.contains(.init(name: "Display", value: "LG TV, 2 lanes at 5.4 Gbps (HBR2)")))
        XCTAssertEqual(hub.advice.filter(\.isWarning).count, 1)
        XCTAssertTrue(hub.advice[0].opensPrivacy)
        let charger = reports[1]
        XCTAssertEqual(charger.lines, [.init(name: "Charging", value: "up to 45 W (20 V, 2.25 A)")])
        XCTAssertTrue(charger.advice.isEmpty)
    }

    func testAPortThatSaysNothingBreaksNothing() {
        let empty = PortReport.report(PortNode(kind: "", name: "Port", values: [:]))
        XCTAssertFalse(empty.isConnected)
        XCTAssertEqual(empty.summary, "Nothing connected")
        let quiet = PortReport.report(PortNode(kind: "", name: "Port", values: ["ConnectionActive": true, "PortNumber": "one"]))
        XCTAssertEqual(quiet.summary, "Connected")
        XCTAssertTrue(PortReport.reports([]).isEmpty)
    }

    func testChargingIsExplainedByItsFigures() {
        var battery = BatteryTelemetry()
        XCTAssertTrue(PortReport.charging(battery, watts: nil).isEmpty, "Not plugged in")
        (battery.externalConnected, battery.percent, battery.adapterRating) = (true, 80, 45)
        XCTAssertFalse(PortReport.charging(battery, watts: 45)[0].isWarning, "The charge limit")
        (battery.percent, battery.isCharging, battery.batteryWatts) = (40, true, -5)
        XCTAssertTrue(PortReport.charging(battery, watts: 45)[0].isWarning, "It drains while plugged in")
        (battery.batteryWatts, battery.adapterRating) = (10, 20)
        XCTAssertTrue(PortReport.charging(battery, watts: 20)[0].text.contains("20 W"))
    }

    func testACablesOwnChipIsRead() {
        func cable(_ word: UInt32) -> PortNode {
            let words = [UInt32(0), 0, 0, word].map { value in Data((0..<4).map { UInt8(value >> (8 * UInt32($0)) & 0xFF) }) }
            return PortNode(kind: "IOPortTransportComponentCCUSBPDSOPp", name: "SOP'", values: ["Metadata": ["VDOs": words]])
        }
        XCTAssertEqual(PortReport.cable(cable(2 | 2 << 5))?.watts, 100)
        XCTAssertEqual(PortReport.cable(cable(2 | 2 << 5))?.speed, "10 Gbps")
        XCTAssertEqual(PortReport.cable(cable(3 | 2 << 5 | 3 << 9))?.watts, 240)
        XCTAssertEqual(PortReport.cable(cable(0 | 1 << 5))?.speed, "USB 2 speed")
        XCTAssertNil(PortReport.cable(PortNode(kind: "", name: "SOP'", values: [:])))
        XCTAssertFalse(PortNode.unspoken.isDisjoint(with: ["SerialNumber"]))
    }

    // MARK: Group 4: displays and sleep

    func testBuiltInScreenIsDarkOnlyBesideARealMonitor() {
        typealias Off = BuiltInDisplayOff
        XCTAssertEqual(Off.step(.init(hasBuiltIn: true, monitors: 1), isDark: false), .darken)
        XCTAssertEqual(Off.step(.init(hasBuiltIn: true, monitors: 1), isDark: true), .nothing)
        XCTAssertEqual(Off.step(.init(hasBuiltIn: true, monitors: 0), isDark: true), .light, "the last monitor is gone")
        XCTAssertEqual(Off.step(.init(hasBuiltIn: true, monitors: 0), isDark: false), .nothing)
        XCTAssertEqual(Off.step(.init(hasBuiltIn: true, monitors: 2, isAsleep: true), isDark: true), .light)
        XCTAssertEqual(Off.step(.init(hasBuiltIn: true, monitors: 2, isPaused: true), isDark: true), .light)
        XCTAssertEqual(Off.step(.init(hasBuiltIn: false, monitors: 1), isDark: true), .light, "the lid is closed")
    }

    func testEightCommandsBringTheScreenBack() {
        var taps = BuiltInDisplayOff.Taps()
        for n in 0..<7 {
            XCTAssertFalse(taps.pressed(isDown: true, alone: true, at: Double(n) * 0.3))
            XCTAssertFalse(taps.pressed(isDown: false, alone: true, at: Double(n) * 0.3 + 0.1))
        }
        XCTAssertTrue(taps.pressed(isDown: true, alone: true, at: 2.1))
        // Slower ones, and those of a shortcut, don't count.
        taps = .init()
        for n in 0..<12 { XCTAssertFalse(taps.pressed(isDown: true, alone: true, at: Double(n))) }
        taps = .init()
        for n in 0..<7 { _ = taps.pressed(isDown: true, alone: true, at: Double(n) * 0.3) }
        XCTAssertFalse(taps.pressed(isDown: true, alone: false, at: 2.1))
        XCTAssertFalse(taps.pressed(isDown: true, alone: true, at: 2.4))
    }

    func testMonitorFollowsBetweenItsTwoLevels() {
        var curve = MatchBrightness.Curve(darkest: 0.2, brightest: 0.8)
        XCTAssertEqual(curve.level(for: 0), 0.2, accuracy: 0.001)
        XCTAssertEqual(curve.level(for: 0.5), 0.5, accuracy: 0.001)
        XCTAssertEqual(curve.level(for: 1), 0.8, accuracy: 0.001)
        curve = curve.moved(to: 0.7, source: 0.5)
        XCTAssertEqual(curve.offset, 0.2, accuracy: 0.001)
        XCTAssertEqual(curve.level(for: 1), 1, accuracy: 0.001)
        XCTAssertEqual(curve.moved(to: 0.7, source: 0.5), curve, "the distance is measured from the sliders, not added up")
        XCTAssertTrue(MatchBrightness.isDimming(from: 0.8, to: 0.4, idle: 60))
        XCTAssertFalse(MatchBrightness.isDimming(from: 0.8, to: 0.4, idle: 2), "a brightness key")
        XCTAssertFalse(MatchBrightness.isDimming(from: 0.4, to: 0.8, idle: 60))
    }

    func testClosedLidHasItsLimits() {
        XCTAssertNil(LidAwake.refusal(.init(percent: 80, onBattery: true), floor: 20))
        XCTAssertNil(LidAwake.refusal(.init(percent: 5, onBattery: false), floor: 20))
        XCTAssertNotNil(LidAwake.refusal(.init(percent: 19, onBattery: true), floor: 20))
        XCTAssertNotNil(LidAwake.refusal(.init(percent: 80, lowPower: true), floor: 20))
        XCTAssertNotNil(LidAwake.refusal(.init(percent: 80, isHot: true), floor: 20))
    }

    /// macOS's own switch, its lid, and a file in a folder of the test's own.
    private final class Lid {
        var isOff = false, takes = true, isClosed = false, isHot = false, sleeps = 0, writes: [Bool] = []
        let marker = FileManager.default.temporaryDirectory.appendingPathComponent("aom-lid-\(UUID().uuidString)")
        lazy var hold = LidHold(marker: marker, read: { self.isOff }, write: { on in
            self.writes.append(on)
            guard self.takes else { return false }
            self.isOff = on
            return true
        }, isClosed: { self.isClosed }, sleep: { self.sleeps += 1 }, isHot: { self.isHot })
        deinit { try? FileManager.default.removeItem(at: marker) }
    }

    func testLidHoldEndsWithoutBeingAskedAgain() {
        let lid = Lid()
        XCTAssertNil(lid.hold.hold(now: 100))
        XCTAssertTrue(lid.isOff)
        XCTAssertTrue(lid.hold.isOwed)
        XCTAssertNil(lid.hold.hold(now: 130))
        lid.hold.look(now: 170)
        XCTAssertTrue(lid.hold.isHeld)
        lid.isClosed = true
        lid.hold.look(now: 176)
        XCTAssertFalse(lid.isOff)
        XCTAssertFalse(lid.hold.isOwed)
        XCTAssertEqual(lid.sleeps, 1, "closed, so it goes to sleep at once")
        XCTAssertEqual(lid.writes, [true, false], "asked once, however long it is held")
    }

    func testLidHoldPutsRightWhatACrashLeft() {
        let lid = Lid()
        XCTAssertNil(lid.hold.hold(now: 100))
        // The helper starts anew: only the file knows.
        let after = LidHold(marker: lid.marker, read: { lid.isOff }, write: { lid.isOff = $0; return true }, isClosed: { false }, sleep: {}, isHot: { false })
        XCTAssertFalse(after.isHeld)
        XCTAssertTrue(after.isOwed)
        after.look(now: 1)
        XCTAssertFalse(lid.isOff)
        XCTAssertFalse(after.isOwed)
    }

    func testLidHoldKeepsTryingAndLeavesOthersAlone() {
        let lid = Lid()
        XCTAssertNil(lid.hold.hold(now: 100))
        lid.takes = false
        XCTAssertFalse(lid.hold.release())
        XCTAssertTrue(lid.hold.isOwed, "still to be put back")
        lid.takes = true
        lid.hold.look(now: 105)
        XCTAssertFalse(lid.isOff)
        // Somebody else's setting isn't touched.
        let other = Lid()
        other.isOff = true
        XCTAssertNotNil(other.hold.hold(now: 1))
        XCTAssertFalse(other.hold.isOwed)
        XCTAssertTrue(other.isOff)
        let hot = Lid()
        XCTAssertNil(hot.hold.hold(now: 1))
        hot.isHot = true
        hot.hold.look(now: 2)
        XCTAssertFalse(hot.isOff)
        XCTAssertNotNil(hot.hold.hold(now: 3))
    }

    // MARK: Music goes down

    private func hear(_ rule: inout DuckMusic.Rule, _ level: Float, inCall: Bool = false, from: Double, to: Double) -> [DuckMusic.Rule.Act] {
        stride(from: from, to: to, by: 0.15).map { rule.hears(level, inCall: inCall, at: $0) }.filter { $0 != .nothing }
    }

    func testAShortSoundLeavesMusicAlone() {
        var rule = DuckMusic.Rule()
        for message in 0..<10 {
            let start = Double(message) * 5
            XCTAssertEqual(hear(&rule, 0.3, from: start, to: start + 0.9), [])
            XCTAssertEqual(hear(&rule, 0, from: start + 0.9, to: start + 5), [])
        }
    }

    func testMusicGoesDownForAVideoAndComesBackOnce() {
        var rule = DuckMusic.Rule()
        XCTAssertEqual(hear(&rule, 0, from: 0, to: 3), [], "a silent video isn't heard")
        XCTAssertEqual(hear(&rule, 0.2, from: 3, to: 4.5), [.lower], "within a second and a half")
        XCTAssertEqual(hear(&rule, 0, from: 4.5, to: 5.7), [], "a pause in the talk")
        XCTAssertEqual(hear(&rule, 0.2, from: 5.7, to: 8), [])
        XCTAssertEqual(hear(&rule, 0, from: 8, to: 12), [.bringBack], "once, two seconds after")
        XCTAssertEqual(rule.over(), .nothing)
    }

    func testACallThatIsQuietGoesOn() {
        var rule = DuckMusic.Rule()
        XCTAssertEqual(hear(&rule, 0, inCall: true, from: 0, to: 60), [.lower])
        XCTAssertEqual(rule.over(), .bringBack)
        XCTAssertFalse(rule.isLowered)
    }

    func testAVolumeChangedMeanwhileStays() {
        let owed = DuckMusic.Owed(before: 80, lowered: 20)
        XCTAssertTrue(owed.isUntouched(21), "an app rounds")
        XCTAssertFalse(owed.isUntouched(45))
        XCTAssertTrue(DuckMusic.rampScript("com.apple.Music", from: 80, to: 20).contains("{68, 56, 44, 32, 20}"))
    }

    // MARK: Camera and microphone

    func testACallIsToldOnceHoweverItIsPutThrough() {
        var news = InUseAlerts.News(["Voice Memos"])
        XCTAssertTrue(news.sees(["Voice Memos"], at: 0).isNothing, "it was on before anybody asked")
        XCTAssertEqual(news.sees(["Voice Memos", "camera", "Zoom"], at: 1).began, ["camera", "Zoom"])
        XCTAssertTrue(news.sees(["Voice Memos", "Zoom"], at: 5).isNothing, "the camera is off for a moment")
        XCTAssertEqual(news.due, 15)
        XCTAssertTrue(news.sees(["Voice Memos", "Zoom", "camera"], at: 9).isNothing)
        XCTAssertNil(news.due)
        XCTAssertTrue(news.sees([], at: 60).isNothing)
        XCTAssertEqual(news.sees([], at: 70).ended, ["Voice Memos", "Zoom", "camera"])
        XCTAssertTrue(news.sees([], at: 90).isNothing, "once")
        XCTAssertEqual(news.sees(["Zoom"], at: 100).began, ["Zoom"])
    }

    func testAGuessIsSaidAsOne() {
        func said(_ began: Set<String>, _ ended: Set<String> = [], guess: String? = nil) -> String {
            InUseAlerts.words(.init(began: began, ended: ended), guess: guess).map { "\($0.title)|\($0.detail)" } ?? "-"
        }
        XCTAssertEqual(said(["camera"], guess: "Photo Booth"), "Camera on|Probably Photo Booth")
        XCTAssertEqual(said(["camera", "Zoom"], guess: "Zoom"), "Camera and mic on|Probably Zoom")
        XCTAssertEqual(said(["Zoom"]), "Microphone on|Zoom", "who records is known")
        XCTAssertEqual(said(["Discord", "Zoom"]), "Microphone on|Discord and 1 more")
        XCTAssertEqual(said([], ["camera"]), "Camera off|")
        XCTAssertEqual(said([], ["Zoom"]), "Microphone off|Zoom")
        XCTAssertEqual(said([]), "-")
        XCTAssertEqual(InUseAlerts.guess(recording: ["Zoom"], front: "Notes"), "Zoom")
        XCTAssertEqual(InUseAlerts.guess(recording: ["Discord", "Zoom"], front: "Zoom"), "Zoom")
        XCTAssertEqual(InUseAlerts.guess(recording: [], front: "Photo Booth"), "Photo Booth")
        XCTAssertNil(InUseAlerts.guess(recording: [], front: nil))
    }

    func testACameraIsATriggerOfItsOwn() throws {
        XCTAssertTrue(SystemSignalMatcher.matches(.cameraInUse(active: true), .camera(active: true)))
        XCTAssertFalse(SystemSignalMatcher.matches(.cameraInUse(active: false), .camera(active: true)))
        XCTAssertFalse(SystemSignalMatcher.matches(.cameraInUse(active: true), .microphone(active: true)))
        XCTAssertEqual(SignalSource.needs(for: [.cameraInUse(active: true), .cameraInUse(active: false)]), [.camera])
        let saved = try JSONEncoder().encode(SystemTriggerKind.cameraInUse(active: true))
        XCTAssertEqual(try JSONDecoder().decode(SystemTriggerKind.self, from: saved), .cameraInUse(active: true))
    }

    // MARK: Desktops

    private func space(_ id: Int, _ uuid: String, type: Int = 0, app: String? = nil) -> [String: Any] {
        var space: [String: Any] = ["id64": NSNumber(value: id), "ManagedSpaceID": NSNumber(value: id), "uuid": uuid, "type": NSNumber(value: type)]
        if let app { space["TileLayoutManager"] = ["TileSpaces": [["appName": app, "pid": NSNumber(value: 42)]]] }
        return space
    }

    func testDesktopsAreCountedOverAllDisplaysAndFullScreenIsNone() {
        let all = AOMDesktops.list([
            ["Display Identifier": "A", "Current Space": space(4, "k", type: 4, app: "Keynote"),
             "Spaces": [space(1, ""), space(4, "k", type: 4, app: "Keynote"), space(3, "c")]],
            ["Display Identifier": "B", "Current Space": space(9, "z"), "Spaces": [space(9, "z")]],
        ])
        XCTAssertEqual(all.map(\.number), [1, nil, 2, 3])
        XCTAssertEqual(all.map(\.id), ["first", "k", "c", "z"])
        XCTAssertEqual(AOMDesktops.current(all, on: "B")?.number, 3)
        let full = AOMDesktops.current(all, on: "A")
        XCTAssertEqual(full.map { DesktopNumber.words($0, names: [:]) }, "Keynote")
        XCTAssertEqual(DesktopNumber.words(all[2], names: [2: "Mail and calendar"]), "2 · Mail and ca…")
        XCTAssertEqual(DesktopNumber.words(all[3], names: [2: "Mail"]), "3")
        XCTAssertEqual(DesktopSwipe.steps(to: 2, in: all, display: "A"), 1)
        XCTAssertEqual(DesktopSwipe.steps(to: 1, in: all, display: "A"), -1)
        XCTAssertNil(DesktopSwipe.steps(to: 3, in: all, display: "A"), "on the other display")
        XCTAssertTrue(AOMDesktops.list([["Spaces": [["uuid": "x"]]], [:]]).isEmpty)
    }

    func testADesktopKeepsItsNameWhenMacOSReordersThem() {
        let defaults = freshDefaults()
        defaults.set(["1": "Study", "2": "Mail", "5": "Later"], forKey: AOMDesktopNames.key)
        func desktops(_ ids: String...) -> [AOMDesktop] {
            ids.enumerated().map { AOMDesktop(id: $1, spaceID: UInt64($0), number: $0 + 1, isCurrent: $0 == 0, display: "Main") }
        }
        XCTAssertEqual(AOMDesktopNames.all(defaults: defaults, desktops: desktops("first", "b", "c")), [1: "Study", 2: "Mail", 5: "Later"])
        XCTAssertEqual(AOMDesktopNames.all(defaults: defaults, desktops: desktops("b", "c", "first")), [1: "Mail", 3: "Study", 5: "Later"])
        AOMDesktopNames.setName("Code", for: 2, defaults: defaults, desktops: desktops("b", "c", "first"))
        AOMDesktopNames.setName("", for: 1, defaults: defaults, desktops: desktops("b", "c", "first"))
        XCTAssertEqual(AOMDesktopNames.all(defaults: defaults, desktops: desktops("first", "b", "c")), [1: "Study", 3: "Code", 5: "Later"])
        XCTAssertEqual(AOMDesktopNames.all(defaults: defaults, desktops: desktops("first", "b", "c", "d", "e"))[5], "Later", "it was waiting")
        XCTAssertNil(defaults.dictionary(forKey: AOMDesktopNames.key))
        AOMDesktopNames.setName("One", for: 1, defaults: defaults, desktops: nil)
        XCTAssertEqual(AOMDesktopNames.all(defaults: defaults, desktops: nil), [1: "One"], "without macOS's word, by number")
    }
}
