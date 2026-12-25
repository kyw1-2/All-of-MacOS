import AppKit
import CoreAudio
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 7.28: the roadmap-16 features (docs/design-7.28.md).
@MainActor
final class AOM728Tests: XCTestCase {
    private func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("aom728-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    // MARK: TOTP (Step Two)

    func testBase32DecodesTheRFCSeed() {
        XCTAssertEqual(TOTP.base32Decode("GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ"), Data("12345678901234567890".utf8))
        XCTAssertEqual(TOTP.base32Decode("gezd gnbv-gy3t qojq gezd gnbv gy3t qojq===="), Data("12345678901234567890".utf8))
        XCTAssertNil(TOTP.base32Decode("GEZ1"), "1 is not base32")
        XCTAssertNil(TOTP.base32Decode(""))
    }

    func testHOTPMatchesRFC4226() {
        let key = Data("12345678901234567890".utf8)
        XCTAssertEqual((0..<3).map { TOTP.hotp(secret: key, counter: UInt64($0)) }, ["755224", "287082", "359152"])
    }

    func testTOTPMatchesRFC6238Vectors() {
        let sha1 = Data("12345678901234567890".utf8)
        let sha256 = Data("12345678901234567890123456789012".utf8)
        let sha512 = Data("1234567890123456789012345678901234567890123456789012345678901234".utf8)
        let vectors: [(TimeInterval, String, String, String)] = [
            (59, "94287082", "46119246", "90693936"),
            (1_111_111_109, "07081804", "68084774", "25091201"),
            (1_234_567_890, "89005924", "91819424", "93441116"),
            (2_000_000_000, "69279037", "90698825", "38618901"),
        ]
        for (time, one, two, five) in vectors {
            let date = Date(timeIntervalSince1970: time)
            XCTAssertEqual(TOTP.code(secret: sha1, at: date, digits: 8, algorithm: .sha1), one, "SHA1 \(time)")
            XCTAssertEqual(TOTP.code(secret: sha256, at: date, digits: 8, algorithm: .sha256), two, "SHA256 \(time)")
            XCTAssertEqual(TOTP.code(secret: sha512, at: date, digits: 8, algorithm: .sha512), five, "SHA512 \(time)")
        }
    }

    func testRemainingSecondsAndGrouping() {
        XCTAssertEqual(TOTP.remaining(at: Date(timeIntervalSince1970: 59)), 1)
        XCTAssertEqual(TOTP.remaining(at: Date(timeIntervalSince1970: 60)), 30)
        XCTAssertEqual(TOTP.grouped("123456"), "123 456")
        XCTAssertEqual(TOTP.grouped("12345678"), "1234 5678")
    }

    func testOtpauthLinksParse() throws {
        let link = "otpauth://totp/GitHub:me%40example.com?secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ&issuer=GitHub&digits=8&period=60&algorithm=sha256"
        let parsed = try XCTUnwrap(TOTP.parse(link))
        XCTAssertEqual(parsed.issuer, "GitHub")
        XCTAssertEqual(parsed.account, "me@example.com")
        XCTAssertEqual(parsed.digits, 8)
        XCTAssertEqual(parsed.period, 60)
        XCTAssertEqual(parsed.algorithm, .sha256)
        // The label's prefix names the issuer when the query doesn't.
        XCTAssertEqual(TOTP.parse("otpauth://totp/Acme:bob?secret=GEZDGNBVGY3TQOJQ")?.issuer, "Acme")
        XCTAssertEqual(TOTP.parse("otpauth://totp/bob?secret=GEZDGNBVGY3TQOJQ")?.algorithm, .sha1)
        XCTAssertNil(TOTP.parse("otpauth://hotp/x?secret=GEZDGNBVGY3TQOJQ&counter=1"), "HOTP isn't offered")
        XCTAssertNil(TOTP.parse("otpauth://totp/x?secret=GEZDGNBVGY3TQOJQ&digits=4"))
        XCTAssertNil(TOTP.parse("otpauth://totp/x?secret=GEZDGNBVGY3TQOJQ&algorithm=MD5"))
        XCTAssertNil(TOTP.parse("otpauth://totp/x?secret=not*base32"))
        XCTAssertNil(TOTP.parse("https://example.com/?secret=GEZDGNBVGY3TQOJQ"))
    }

    func testLauncherMatchingPutsPrefixesFirst() {
        let names = ["My GitHub", "GitLab", "Google", "GitHub"]
        XCTAssertEqual(TOTP.matches(names, query: "git") { $0 }, ["GitLab", "GitHub", "My GitHub"])
        XCTAssertEqual(TOTP.matches(names, query: " ") { $0 }, names)
    }

    // MARK: Window dimming (HazeOver)

    func testFrontWindowIsTheAppsFirstNormalWindow() {
        func info(pid: Int32, layer: Int, rect: CGRect, alpha: Double = 1) -> [String: Any] {
            [kCGWindowOwnerPID as String: NSNumber(value: pid), kCGWindowLayer as String: NSNumber(value: layer),
             kCGWindowAlpha as String: NSNumber(value: alpha), kCGWindowNumber as String: NSNumber(value: rect.width),
             kCGWindowBounds as String: rect.dictionaryRepresentation as NSDictionary]
        }
        let list = [
            info(pid: 7, layer: 25, rect: CGRect(x: 0, y: 0, width: 400, height: 24)),       // a status item
            info(pid: 9, layer: 0, rect: CGRect(x: 0, y: 0, width: 800, height: 600)),       // another app
            info(pid: 7, layer: 0, rect: CGRect(x: 0, y: 0, width: 30, height: 30)),         // a tiny helper
            info(pid: 7, layer: 0, rect: CGRect(x: 5, y: 5, width: 300, height: 300), alpha: 0),
            info(pid: 7, layer: 0, rect: CGRect(x: 100, y: 80, width: 640, height: 480)),
        ]
        XCTAssertEqual(WindowDimmer.frontWindow(list, pid: 7)?.frame, CGRect(x: 100, y: 80, width: 640, height: 480))
        XCTAssertEqual(WindowDimmer.frontWindow(list, pid: 7)?.id, 640)
        XCTAssertNil(WindowDimmer.frontWindow(list, pid: 3))
    }

    // MARK: Scratchpad (SideNotes)

    func testScratchpadMathAnswersLinesEndingInEquals() {
        let answers = ScratchpadMath.answers(in: "groceries\n12 * 11 =\n  2 + 2=\nnot a sum =\n=")
        XCTAssertEqual(answers.map(\.line), [1, 2])
        XCTAssertEqual(answers.first?.answer, "132")
        XCTAssertEqual(answers.last?.expression, "2 + 2")
    }

    func testScratchpadFileNamesAndOrder() {
        XCTAssertEqual(ScratchpadStore.fileName(for: "Meeting: notes/2"), "Meeting- notes-2.md")
        XCTAssertEqual(ScratchpadStore.fileName(for: "Empty note"), "Note.md")
        let old = ScratchpadStore.Note(id: UUID(), text: "a", color: "yellow", pinned: false, modified: Date(timeIntervalSince1970: 1))
        let new = ScratchpadStore.Note(id: UUID(), text: "b", color: "yellow", pinned: false, modified: Date(timeIntervalSince1970: 2))
        let pinned = ScratchpadStore.Note(id: UUID(), text: "\n  Title  \nbody", color: "blue", pinned: true, modified: Date(timeIntervalSince1970: 0))
        XCTAssertEqual(ScratchpadStore.ordered([old, new, pinned]).map(\.id), [pinned.id, new.id, old.id])
        XCTAssertEqual(pinned.title, "Title")
        func title(_ text: String) -> String { ScratchpadStore.Note(id: UUID(), text: text, color: "gray", pinned: false, modified: Date()).title }
        XCTAssertEqual(title(""), "Empty note")
        XCTAssertEqual(title(" \n\t\n"), "Empty note")
        XCTAssertEqual(title("one line   \nsecond"), "one line")
        XCTAssertEqual(title(String(repeating: "가", count: 80)).count, 60)
    }

    func testScratchpadNotesSurviveARelaunch() throws {
        let file = try temporaryFolder().appendingPathComponent("notes.json")
        let store = ScratchpadStore(fileURL: file)
        let note = store.add("first line\n3 * 3 =")
        store.update(note.id, text: "changed")
        store.saveNow()
        let again = ScratchpadStore(fileURL: file)
        XCTAssertEqual(again.notes.map(\.text), ["changed"])
        let attributes = try? FileManager.default.attributesOfItem(atPath: file.path)
        XCTAssertEqual((attributes?[.posixPermissions] as? NSNumber)?.intValue, 0o600)
    }

    // MARK: Linked items (Hookmark)

    func testLinkKeysIgnoreFragmentsAndHostCase() {
        XCTAssertEqual(ItemLinks.key(URL(string: "https://Example.com/a#top")!), ItemLinks.key(URL(string: "https://example.com/a")!))
        XCTAssertNotEqual(ItemLinks.key(URL(string: "https://example.com/a?x=1")!), ItemLinks.key(URL(string: "https://example.com/a")!))
        XCTAssertEqual(ItemLinks.key(URL(fileURLWithPath: "/tmp/../tmp/x.pdf")), ItemLinks.key(URL(fileURLWithPath: "/tmp/x.pdf")))
    }

    func testLinkingIsTwoWayWithoutDuplicates() {
        func item(_ url: String, _ title: String) -> ItemLinks.Item {
            ItemLinks.Item(id: UUID(), title: title, url: url, bookmark: nil, added: Date())
        }
        let pdf = item("file:///Users/me/Report.pdf", "Report")
        let mail = item("message://%3Cabc@example.com%3E", "Re: Report")
        let page = item("https://example.com/spec#intro", "Spec")
        var library = ItemLinks.Library()
        library = ItemLinks.linking(library, pdf, mail, now: Date(timeIntervalSince1970: 1))
        library = ItemLinks.linking(library, pdf, page, now: Date(timeIntervalSince1970: 2))
        // The same pair again (the page without its fragment), and an item with itself.
        library = ItemLinks.linking(library, item("https://example.com/spec", "Spec"), item("file:///Users/me/Report.pdf", "Report"))
        library = ItemLinks.linking(library, mail, mail)
        XCTAssertEqual(library.links.count, 2)
        XCTAssertEqual(library.items.count, 3)
        XCTAssertEqual(ItemLinks.related(to: URL(string: "file:///Users/me/Report.pdf")!, in: library).map(\.title), ["Spec", "Re: Report"])
        XCTAssertEqual(ItemLinks.related(to: URL(string: "message://%3Cabc@example.com%3E")!, in: library).map(\.title), ["Report"])
        let unlinked = ItemLinks.unlinking(library, pdf.id, mail.id)
        XCTAssertEqual(unlinked.links.count, 1)
        XCTAssertFalse(unlinked.items.contains { $0.id == mail.id }, "an item with no link left is dropped")
    }

    // MARK: Connections (Little Snitch)

    func testNettopConnectionsParse() {
        let sample = """
        ,state,
        kernel_task.0,,
        udp4 *:320<->*:*,,
        launchd.1,,
        tcp4 *:22<->*:*,Listen,
        apsd.625,,
        tcp4 172.30.1.88:59482<->17.57.145.25:5223,Established,
        tcp4 127.0.0.1:5000<->127.0.0.1:61000,Established,
        usbmuxd.628,,
        tcp6 fe80::180e:3a5d%en0.60378<->fe80::1c93:24a1%en0.54318,Established,
        trustd.679,,
        quic4 172.30.1.88:49824<->17.250.125.2:443,,
        quic4 172.30.1.88:50099<->17.250.125.2:443,,
        quic4 172.30.1.88:50099<->17.250.125.2:443,,
        """
        let rows = ConnectionMap.parse(sample)
        XCTAssertEqual(rows.map(\.name), ["trustd", "apsd", "usbmuxd"], "busiest first; listeners and loopback dropped")
        XCTAssertEqual(rows.first?.connections.count, 2, "a repeated socket counts once")
        XCTAssertEqual(rows[1].connections.first?.remoteHost, "17.57.145.25")
        XCTAssertEqual(rows[1].connections.first?.remotePort, "5223")
        XCTAssertEqual(rows[1].connections.first?.state, "Established")
        XCTAssertEqual(rows[2].connections.first?.remoteHost, "fe80::1c93:24a1%en0")
        XCTAssertEqual(rows[2].connections.first?.remotePort, "54318")
        XCTAssertEqual(ConnectionMap.pairs(rows).count, 3)
    }

    func testEndpointsSplitByFamily() {
        XCTAssertNil(ConnectionMap.endpoint("*:*", ipv6: false))
        XCTAssertNil(ConnectionMap.endpoint("*.*", ipv6: true))
        XCTAssertEqual(ConnectionMap.endpoint("2001:db8::1.443", ipv6: true)?.0, "2001:db8::1")
        XCTAssertTrue(ConnectionMap.isLoopback("::1"))
        XCTAssertTrue(ConnectionMap.isLoopback("127.0.0.53"))
        XCTAssertFalse(ConnectionMap.isLoopback("10.0.0.1"))
    }

    // MARK: Bluetooth batteries and the microphone (AirBuddy)

    func testSystemProfilerBatteriesParse() throws {
        let json = """
        {"SPBluetoothDataType":[{"controller_properties":{},
          "device_connected":[{"Keyboard K380":{"device_address":"F4:73","device_minorType":"Keyboard","device_batteryLevelMain":"62%"}},
                              {"Studio Display":{"device_address":"AA:BB"}}],
          "device_not_connected":[{"Kim’s AirPods Pro":{"device_address":"74:15","device_minorType":"Headphones",
              "device_batteryLevelCase":"100%","device_batteryLevelLeft":"80%","device_batteryLevelRight":"75 %"}},
              {"iPhone":{"device_address":"28:02"}}]}]}
        """
        let devices = BluetoothBatteries.parse(Data(json.utf8))
        XCTAssertEqual(devices.map(\.name), ["Keyboard K380", "Studio Display", "Kim’s AirPods Pro"],
                       "connected first; a disconnected device without a level is left out")
        XCTAssertEqual(devices[0].levels, [.init(part: "", percent: 62)])
        let airpods = try XCTUnwrap(devices.last)
        XCTAssertEqual(BluetoothBatteries.summary(airpods), "L 80 % · R 75 % · Case 100 %")
        XCTAssertEqual(airpods.lowest, 75)
        XCTAssertEqual(BluetoothBatteries.symbol(airpods.kind), "airpods")
        XCTAssertNil(BluetoothBatteries.percent("n/a"))
        XCTAssertNil(BluetoothBatteries.percent("140%"))
        XCTAssertEqual(BluetoothBatteries.parse(Data("not json".utf8)), [])
    }

    func testMicrophoneComesBackOnlyFromBluetooth() {
        let bt = kAudioDeviceTransportTypeBluetooth
        XCTAssertTrue(MicrophonePin.shouldRestore(currentUID: "airpods", currentTransport: bt, pinnedUID: "builtin", pinnedAvailable: true))
        XCTAssertTrue(MicrophonePin.shouldRestore(currentUID: "le", currentTransport: kAudioDeviceTransportTypeBluetoothLE,
                                                  pinnedUID: "builtin", pinnedAvailable: true))
        XCTAssertFalse(MicrophonePin.shouldRestore(currentUID: "usb", currentTransport: kAudioDeviceTransportTypeUSB,
                                                   pinnedUID: "builtin", pinnedAvailable: true), "a USB microphone the user chose stays")
        XCTAssertFalse(MicrophonePin.shouldRestore(currentUID: "airpods", currentTransport: bt, pinnedUID: "builtin", pinnedAvailable: false))
        XCTAssertFalse(MicrophonePin.shouldRestore(currentUID: "builtin", currentTransport: bt, pinnedUID: "builtin", pinnedAvailable: true))
    }

    // MARK: Panel month and world clocks (Dato)

    func testMonthCellsFollowTheFirstWeekday() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.firstWeekday = 1
        let february = calendar.date(from: DateComponents(year: 2026, month: 2, day: 10))!
        XCTAssertEqual(PanelCalendar.cells(for: february, calendar: calendar).count, 28, "Feb 2026 starts on a Sunday")
        calendar.firstWeekday = 2
        let cells = PanelCalendar.cells(for: february, calendar: calendar)
        XCTAssertEqual(cells.prefix(6).filter { $0 == nil }.count, 6, "Monday-first: six blanks before Sunday the 1st")
        XCTAssertEqual(cells.count % 7, 0)
        XCTAssertEqual(PanelCalendar.weekdaySymbols(calendar: calendar).count, 7)
        XCTAssertEqual(PanelCalendar.weekdaySymbols(calendar: calendar).first, calendar.veryShortStandaloneWeekdaySymbols[1])
    }

    func testBusyDaysCoverMultiDayEvents() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let start = calendar.date(from: DateComponents(year: 2026, month: 11, day: 3, hour: 22))!
        let end = calendar.date(from: DateComponents(year: 2026, month: 11, day: 5, hour: 0))!
        let days = PanelCalendar.busyDays([PaletteFreeSlots.Busy(start: start, end: end, isAllDay: false, isFree: false)], calendar: calendar)
        XCTAssertEqual(days.count, 2, "Nov 3 and 4; ending at midnight doesn't touch the 5th")
        XCTAssertEqual(PanelCalendar.city("America/Los_Angeles"), "Los Angeles")
        XCTAssertEqual(PanelCalendar.city("UTC"), "UTC")
    }

    // MARK: Hotspot Saver (TripMode) and the edge trigger

    func testKeepClosedNeverQuitsAOM() {
        XCTAssertTrue(HotspotSaverLogic.keepsClosed("com.dropbox", listed: ["com.dropbox"], own: "com.kyw.allofmacos"))
        XCTAssertFalse(HotspotSaverLogic.keepsClosed("com.kyw.allofmacos", listed: ["com.kyw.allofmacos"], own: "com.kyw.allofmacos"))
        XCTAssertFalse(HotspotSaverLogic.keepsClosed("com.apple.Safari", listed: ["com.dropbox"], own: nil))
    }

    func testScratchpadEdgeIsTheRightEdgesMiddle() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        XCTAssertTrue(ScratchpadController.edge(of: screen).contains(CGPoint(x: 1439, y: 450)))
        XCTAssertFalse(ScratchpadController.edge(of: screen).contains(CGPoint(x: 1439, y: 890)), "corners stay for hot corners")
        XCTAssertFalse(ScratchpadController.edge(of: screen).contains(CGPoint(x: 1300, y: 450)))
    }

    // MARK: Links and actions

    func testPresenterAndScratchpadLinksParse() {
        XCTAssertEqual(AOMCaptureDeepLink.parse(URL(string: "aom://present-draw")!), .presentDraw)
        XCTAssertEqual(AOMCaptureDeepLink.parse(URL(string: "aom://present-spotlight")!), .presentSpotlight)
        XCTAssertEqual(AOMCaptureDeepLink.parse(URL(string: "aom://scratchpad")!), .scratchpad)
        XCTAssertNil(AOMCaptureDeepLink.parse(URL(string: "aom://scratchpad?text=x")!), "unknown parameters fail closed")
    }

    func testEveryNewActionIsDispatchedAndDescribed() {
        for type in Actions728.handled {
            XCTAssertFalse(type.description.isEmpty, type.rawValue)
            XCTAssertFalse(ExtendedActions.handles(type), "\(type.rawValue) is dispatched once")
            XCTAssertFalse(ParityActions.handles(type), "\(type.rawValue) is dispatched once")
        }
        XCTAssertEqual(Actions728.handled.count, 19, "12 in 7.28, 3 more in 7.29, the magnifier lens in 7.64, 3 in 9.5")
    }

    func testNewSystemToolsAreListed() {
        for id in [SystemToolID.windowDim, .bluetoothBatteries, .connections] {
            XCTAssertNotNil(SystemToolCatalog.byID[id], id.rawValue)
        }
        XCTAssertEqual(SystemToolCatalog.byID[.windowDim]?.kind, .toggle)
    }
}
