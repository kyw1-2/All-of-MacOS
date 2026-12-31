import AppKit
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.2 (re-review 05-3, 05-4): the menu bar's automatic presets and pictures.
@MainActor
final class AOM92MenuBarTests: XCTestCase {
    func testForecastSkipsUnrenderableMeasurementsWithoutShiftingHours() throws {
        let city = WeatherCity(id: 1, name: "A", admin: nil, country: nil, timezone: "UTC", latitude: 1, longitude: 1)
        func parse(_ json: String) throws -> WeatherReading {
            try MenuBarWeather.parseForecast(Data(json.utf8), city: city, unit: .celsius, now: Date())
        }
        XCTAssertThrowsError(try parse(#"{"current":{"temperature_2m":1e100}}"#))
        let reading = try parse(#"{"current":{"temperature_2m":10,"relative_humidity_2m":1e90},"hourly":{"time":[null,"01:00"],"temperature_2m":[30,12],"weather_code":[3,1e100]}}"#)
        XCTAssertNil(reading.humidity)
        XCTAssertEqual(reading.hours?.first?.temperature, 12)
        XCTAssertEqual(reading.hours?.first?.code, -1)
    }

    func testStatusDraftProtectsNewerUnreadableAndReplacedMenus() throws {
        let suite = "menu.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var menu = AOMStatusMenuLayout()
        menu.version += 1
        for bytes in [try JSONEncoder().encode(menu), Data([0])] {
            defaults.set(bytes, forKey: AOMStatusMenuStore.key)
            let store = AOMStatusMenuStore(defaults: defaults)
            XCTAssertEqual(store.save(.init(panel: ["bar.shelf"]), basedOn: 0), .saved)
            XCTAssertEqual(defaults.data(forKey: AOMStatusMenuStore.unreadableKey), bytes)
            XCTAssertEqual(AOMStatusMenuStore(defaults: defaults).layout.panel, ["bar.shelf"])
        }
        defaults.removeObject(forKey: AOMStatusMenuStore.key)
        let first = AOMStatusMenuStore(defaults: defaults), second = AOMStatusMenuStore(defaults: defaults)
        XCTAssertEqual(first.save(.init(panel: ["bar.strip"]), basedOn: 0), .saved)
        XCTAssertEqual(second.save(.init(), basedOn: 0), .conflict)
        // What the other one saved is there after a reload, and can be changed.
        XCTAssertEqual(second.layout, first.layout)
        XCTAssertEqual(second.save(second.layout, basedOn: second.layout.revision), .saved)
        XCTAssertEqual(AOMStatusMenuStore(defaults: defaults).layout.panel, ["bar.strip"])
    }

    func testMenuClickDoesNotFallBackToReusedOrdinal() {
        func icon(_ key: String) -> AOMMenuShelfItem {
            .init(pid: 123, ownerBundleID: "example", ownerName: "Example", title: "A", axIdentifier: key, ordinal: 0)
        }
        let item = icon("old")
        XCTAssertNil(MenuBarClick.match(item, in: .init(items: [icon("new")])))
        XCTAssertNil(MenuBarClick.match(item, in: .init(items: [item, item])))
        XCTAssertNil(MenuBarClick.match(item, in: .init(items: [item], partialApps: 1)))
        XCTAssertEqual(MenuBarClick.match(item, in: .init(items: [item])), item)
    }

    func testMenuPicturesStayWithinEachDisplaysOwnTopBand() {
        let display = CGRect(x: -1200, y: -500, width: 1200, height: 800)
        let icon = CGRect(x: -100, y: -500, width: 24, height: 32)
        XCTAssertTrue(MenuBarLayoutPolicy.inMenuBar(icon, bounds: display, height: 32))
        XCTAssertFalse(MenuBarLayoutPolicy.inMenuBar(icon.offsetBy(dx: 0, dy: 500), bounds: display, height: 32))
        XCTAssertFalse(MenuBarLayoutPolicy.inMenuBar(display, bounds: display, height: 32))
    }

    func testStatusClockRestoresOnlyCurrentDemandAfterScreenSleep() {
        let workspace = NotificationCenter()
        let screen = AOMScreenUse(workspace: workspace, session: NotificationCenter())
        var ticks: [Bool] = []
        let clock = MenuBarStatusClock(screen: screen) { ticks.append($0) }
        clock.follow(.init(stats: true))
        workspace.post(name: NSWorkspace.screensDidSleepNotification, object: nil)
        clock.follow(.init(volume: true, battery: true))
        XCTAssertEqual(clock.needs, .init())
        clock.follow(.init(stats: true))
        workspace.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
        XCTAssertEqual(ticks, [true])
        XCTAssertEqual(clock.needs, .init(stats: true))
        clock.stop()
        XCTAssertEqual(clock.needs, .init())
    }

    /// Re-review 05-5: a right-click on AOM's icon asks the displays nothing.
    func testTheDisplaysMenuIsFilledWhenItOpens() throws {
        guard let menu = DisplayMenu.build()?.submenu else { throw XCTSkip("no display here") }
        XCTAssertEqual(menu.numberOfItems, 0)
        let delegate = try XCTUnwrap(menu.delegate)
        delegate.menuNeedsUpdate?(menu)
        let count = menu.numberOfItems
        XCTAssertEqual(menu.items.last?.title, "Display Settings…")
        delegate.menuNeedsUpdate?(menu)
        XCTAssertEqual(menu.numberOfItems, count, "made again, not added to")
    }

    /// The rule that applied a preset is remembered across launches, and the
    /// layout comes back when no rule is left.
    func testAPresetARuleAppliedIsTakenBackWhenNoRuleIsLeft() {
        let standard = UserDefaults.standard, applied = standard.object(forKey: MenuBarPresets.appliedKey)
        let sections = MenuBarSectionStore.all
        defer {
            standard.set(applied, forKey: MenuBarPresets.appliedKey)
            for (app, section) in sections { MenuBarSectionStore.set(section, for: app) }
        }
        let suite = "aom.scenes.\(UUID().uuidString)", defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        standard.set("Work", forKey: MenuBarPresets.appliedKey)
        defaults.set("Work", forKey: MenuBarSceneMonitor.appliedKey)
        MenuBarSceneMonitor(defaults: defaults).start()
        XCTAssertNil(MenuBarPresets.applied)
        XCTAssertNil(defaults.string(forKey: MenuBarSceneMonitor.appliedKey))

        // One the person picked since stays.
        standard.set("Travel", forKey: MenuBarPresets.appliedKey)
        defaults.set("Work", forKey: MenuBarSceneMonitor.appliedKey)
        MenuBarSceneMonitor(defaults: defaults).start()
        XCTAssertEqual(MenuBarPresets.applied, "Travel")
        XCTAssertNil(defaults.string(forKey: MenuBarSceneMonitor.appliedKey))
    }

    func testAnIconThatLooksTheSameIsNotWrittenAgain() throws {
        func icon(_ color: CGColor) throws -> CGImage {
            let context = try XCTUnwrap(CGContext(data: nil, width: 20, height: 20, bitsPerComponent: 8, bytesPerRow: 0,
                                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.setFillColor(color)
            context.fillEllipse(in: CGRect(x: 2, y: 2, width: 16, height: 16))
            return try XCTUnwrap(context.makeImage())
        }
        let white = CGColor(gray: 1, alpha: 1), grey = CGColor(gray: 0.5, alpha: 1)
        XCTAssertTrue(MenuBarLayoutModel.samePixels(try icon(white), try icon(white)))
        XCTAssertFalse(MenuBarLayoutModel.samePixels(try icon(white), try icon(grey)))
        XCTAssertFalse(MenuBarLayoutModel.samePixels(try icon(white), nil))
    }

    func testRulesReadOnlyWhatTheyAskAbout() {
        func scene(_ trigger: MenuBarScene.Trigger, on: Bool = true) -> MenuBarScene { MenuBarScene(presetName: "P", trigger: trigger, isEnabled: on) }
        XCTAssertEqual(MenuBarSceneMonitor.needs(of: [scene(.schedule(days: [], start: 540, end: 1080)), scene(.onBattery, on: false)]), [.clock])
        XCTAssertEqual(MenuBarSceneMonitor.needs(of: [scene(.batteryAtMost(20)), scene(.app(bundleID: "a", name: "A")), scene(.externalDisplay)]),
                       [.power, .app, .displays])
        let context = MenuBarSceneMonitor.currentContext(needs: [.clock])
        XCTAssertNil(context.onBattery)
        XCTAssertNil(context.frontBundleID)
        XCTAssertEqual(context.externalDisplays, 0)
    }

    func testWarmthAndPresetClocksFollowShortAndLongNights() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let night = WarmthSchedule(enabled: true)
        let preset = MenuBarScene(presetName: "Night", trigger: .schedule(days: [], start: 1200, end: 420))
        for (month, day, hours) in [(3, 8, 10), (11, 1, 12), (5, 1, 11)] {
            let start = try XCTUnwrap(calendar.date(from: DateComponents(year: 2025, month: month, day: day, hour: 20)))
            func next(_ now: Date) throws -> Date {
                let warmth = try XCTUnwrap(LocalScheduleClock.nextCheck(after: now, calendar: calendar,
                                                                        minutesToEdge: night.minutesToNextChange(from:)))
                let menu = LocalScheduleClock.nextCheck(after: now, calendar: calendar) { MenuBarSceneMonitor.minutesToNextEdge([preset], minute: $0) }
                XCTAssertEqual(menu, warmth)
                return warmth
            }
            var check = try next(start)
            if hours != 11 {
                XCTAssertEqual(check, calendar.timeZone.nextDaylightSavingTimeTransition(after: start))
                check = try next(check.addingTimeInterval(1))
            }
            XCTAssertEqual(check, start.addingTimeInterval(TimeInterval(hours * 3600)))
            XCTAssertEqual(WarmthSchedule.minute(of: check, calendar: calendar), 420)
            XCTAssertNil(LocalScheduleClock.nextCheck(after: start, calendar: calendar, minutesToEdge: WarmthSchedule().minutesToNextChange(from:)))
        }
    }

    func testAScheduleWaitsForItsNextEdge() {
        func scene(_ start: Int, _ end: Int, on: Bool = true) -> MenuBarScene {
            MenuBarScene(presetName: "P", trigger: .schedule(days: [2], start: start, end: end), isEnabled: on)
        }
        XCTAssertNil(MenuBarSceneMonitor.minutesToNextEdge([scene(540, 1080, on: false)], minute: 0))
        XCTAssertEqual(MenuBarSceneMonitor.minutesToNextEdge([scene(540, 1080)], minute: 500), 40)
        XCTAssertEqual(MenuBarSceneMonitor.minutesToNextEdge([scene(540, 1080)], minute: 540), 540, "it has begun: until it ends")
        XCTAssertEqual(MenuBarSceneMonitor.minutesToNextEdge([scene(540, 1080)], minute: 1_100), 880, "tomorrow")
        XCTAssertEqual(MenuBarSceneMonitor.minutesToNextEdge([scene(1_320, 420)], minute: 1_400), 460)
        XCTAssertEqual(MenuBarSceneMonitor.minutesToNextEdge([scene(600, 600)], minute: 1_430), 10, "all day ends with the day")
    }

    /// 9.2: the places that open something when the pointer rests there.
    func testRestingPlaces() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let areas = [(id: "bar", rect: AOMMenuShelfPolicy.hoverArea(of: screen)), (id: "notes", rect: ScratchpadController.edge(of: screen))]
        XCTAssertEqual(AOMRestZones.place(of: CGPoint(x: 720, y: 900), in: areas), "bar", "the last row of the screen counts")
        XCTAssertEqual(AOMRestZones.place(of: CGPoint(x: 720, y: 880), in: areas), "bar")
        XCTAssertNil(AOMRestZones.place(of: CGPoint(x: 720, y: 870), in: areas))
        XCTAssertNil(AOMRestZones.place(of: CGPoint(x: 400, y: 899), in: areas), "beside the center")
        XCTAssertEqual(AOMRestZones.place(of: CGPoint(x: 1440, y: 450), in: areas), "notes")
        XCTAssertNil(AOMRestZones.place(of: CGPoint(x: 1440, y: 899), in: areas))
        XCTAssertNil(AOMRestZones.place(of: CGPoint(x: 1, y: 1), in: [(id: "bar", rect: AOMMenuShelfPolicy.hoverArea(of: CGRect(x: 0, y: 0, width: 200, height: 200)))]))
    }

    /// Re-review 05-13: a script that prints all the time is drawn at once the
    /// first time, then four times a second.
    func testAStreamingScriptIsDrawnFourTimesASecond() {
        let inbox = MenuBarStreamInbox()
        XCTAssertFalse(inbox.receive("1"))
        XCTAssertTrue(inbox.receive("~~~"))
        XCTAssertEqual(inbox.wait, 0.05, accuracy: 0.001)
        XCTAssertEqual(inbox.drain()?.content, "1")
        XCTAssertFalse(inbox.receive("2"))
        XCTAssertTrue(inbox.receive("~~~"))
        XCTAssertGreaterThan(inbox.wait, 0.1)
        XCTAssertLessThanOrEqual(inbox.wait, MenuBarStreamInbox.pace)
    }

    /// Re-review 05-20: the weather is asked for when its reading gets old,
    /// not every five minutes.
    func testTheWeatherIsAskedForWhenItGetsOld() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let seoul = WeatherCity(id: 1, name: "Seoul", admin: nil, country: nil, timezone: "Asia/Seoul", latitude: 37.5, longitude: 127)
        func next(_ age: TimeInterval?, unit: MenuBarWeather.Unit = .celsius, wait: TimeInterval? = nil) -> TimeInterval {
            let reading = age.map {
                WeatherReading(cityID: 1, temperature: 3, code: 1, isDay: true, fetchedAt: now.addingTimeInterval(-$0), unit: .celsius)
            }
            return MenuBarWeather.nextRefresh(reading, city: seoul, unit: unit, waitUntil: wait.map(now.addingTimeInterval), now: now)
                .timeIntervalSince(now)
        }
        XCTAssertEqual(next(0), 1_800)
        XCTAssertEqual(next(600), 1_200)
        XCTAssertEqual(next(1_800), 300, "old, and the last try brought nothing new")
        XCTAssertEqual(next(nil), 300)
        XCTAssertEqual(next(0, unit: .fahrenheit), 300, "a reading in the other unit is not the one asked for")
        XCTAssertEqual(next(nil, wait: 900), 900, "the provider asked to wait")
        XCTAssertEqual(next(0, wait: 900), 1_800)
    }

    /// Re-review 05-25: the panel and the menu make the commands they show.
    func testACommandIsMadeOnlyWhereItIsShown() {
        let entries: [AOMStatusMenuLayout.Entry] = [.command("aom.window"), .separator, .group("More", [.command("bar.shelf"), .command("nothing")])]
        XCTAssertEqual(AOMStatusMenuLayout.commandIDs(entries), ["aom.window", "bar.shelf", "nothing"])
        XCTAssertEqual(Set(AOMMenuCommandCatalog.index(only: AOMStatusMenuLayout.commandIDs(entries)).keys), ["aom.window", "bar.shelf"])
        XCTAssertGreaterThan(AOMMenuCommandCatalog.index().count, 10, "the editor lists them all")
    }
}
