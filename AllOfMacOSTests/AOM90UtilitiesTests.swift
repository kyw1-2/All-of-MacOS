@testable import AOMCore
@testable import AllOfMacOS
import AppKit
import XCTest

/// 9.0: timers, makers, colours, Mirror and Cleaning Mode — their pure parts.
final class AOM90UtilitiesTests: XCTestCase {
    // MARK: Timers

    func testTimerLinesInBothLanguages() {
        func check(_ text: String, _ seconds: Int, _ label: String = "", line: UInt = #line) {
            XCTAssertEqual(AOMTimerQuery.parse(text), .init(seconds: seconds, label: label), text, line: line)
        }
        check("timer 10", 600)
        check("timer 10 tea", 600, "tea")
        check("Timer 10 min Tea", 600, "Tea")
        check("timer for 1h30m", 5_400)
        check("timer 1h30", 5_400)
        check("timer 1 h 30 min laundry", 5_400, "laundry")
        check("timer 1:30", 90)
        check("timer 1:00:00", 3_600)
        check("timer 90s eggs", 90, "eggs")
        check("10 min timer pasta", 600, "pasta")
        check("타이머 3분 라면", 180, "라면")
        check("타이머 1시간반", 5_400)
        check("타이머 1시간 30분 빨래", 5_400, "빨래")
        check("10분뒤 타이머", 600)
        check("10분 뒤 알려줘", 600)
        check("30분 뒤에 빨래 알려줘", 1_800, "빨래")
        check("timer 10 room 204", 600, "room 204")
    }

    func testKoreanHalfUnitCanBeSpaced() {
        let expected = AOMTimerQuery.Request(seconds: 5400, label: "빨래")
        for text in ["타이머 1시간 반 빨래", "타이머 1 시간 반 빨래", "타이머 1 시간반 빨래"] {
            XCTAssertEqual(AOMTimerQuery.parse(text), expected, text)
        }
        XCTAssertEqual(AOMTimerQuery.parse("타이머 2분 반 반죽"), .init(seconds: 150, label: "반죽"))
        XCTAssertEqual(AOMTimerQuery.parse("타이머 2분 반죽"), .init(seconds: 120, label: "반죽"))
        XCTAssertNil(AOMTimerQuery.parse("타이머 -3분 20초"))
    }

    func testOtherLinesStaySearches() {
        for text in ["timer", "tea 10", "timer tea", "timer 0", "timer 25h", "timers settings", "", "menubar timer app", "회의 알려줘", "10분 알려줘"] {
            XCTAssertNil(AOMTimerQuery.parse(text), text)
        }
        XCTAssertTrue(AOMTimerQuery.isBare(" Timer "))
        XCTAssertTrue(AOMTimerQuery.isBare("타이머"))
        XCTAssertFalse(AOMTimerQuery.isBare("timer 3"))
        XCTAssertEqual(AOMTimerQuery.words(5_430), "1 h 30 min 30 s")
        XCTAssertEqual(AOMTimerQuery.words(600), "10 min")
    }

    func testTimerKeepsItsTimeThroughAPause() {
        let now = Date(timeIntervalSince1970: 1_000)
        var timer = AOMQuickTimer(label: "Tea", length: 300, now: now)
        XCTAssertEqual(timer.remaining(at: now.addingTimeInterval(100)), 200)
        timer.pause(at: now.addingTimeInterval(100))
        XCTAssertTrue(timer.isPaused)
        XCTAssertEqual(timer.remaining(at: now.addingTimeInterval(9_999)), 200)
        XCTAssertFalse(timer.isDone(at: now.addingTimeInterval(9_999)))
        timer.resume(at: now.addingTimeInterval(1_000))
        XCTAssertEqual(timer.remaining(at: now.addingTimeInterval(1_100)), 100)
        timer.add(60, at: now.addingTimeInterval(1_100))
        XCTAssertEqual(timer.remaining(at: now.addingTimeInterval(1_100)), 160)
        XCTAssertTrue(timer.isDone(at: now.addingTimeInterval(1_260)))
        XCTAssertEqual(timer.progress(at: now.addingTimeInterval(5_000)), 1)
    }

    @MainActor
    func testCheckingUnexpiredTimersDoesNotRewriteTheirSavedList() throws {
        let suite = "timer-check-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let now = Date()
        let timer = AOMQuickTimer(label: "Tea", length: 60, now: now)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .prettyPrinted
        let original = try encoder.encode([timer])
        defaults.set(original, forKey: AOMTimers.storageKey)
        let center = AOMTimers(defaults: defaults)
        center.ring(now: now)
        center.cancel(UUID())
        XCTAssertEqual(defaults.data(forKey: AOMTimers.storageKey), original)
        center.ring(now: now.addingTimeInterval(61))
        XCTAssertEqual(AOMTimers(defaults: defaults).timers, [])
        XCTAssertEqual(center.done.map(\.id), [timer.id])
    }

    @MainActor
    func testTimersAreSavedAndRingOnce() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "AOM90UtilitiesTests"))
        defaults.removePersistentDomain(forName: "AOM90UtilitiesTests")
        defer { defaults.removePersistentDomain(forName: "AOM90UtilitiesTests") }
        let now = Date()
        let center = AOMTimers(defaults: defaults)
        let long = try XCTUnwrap(center.start(seconds: 600, label: "Long", now: now))
        let short = try XCTUnwrap(center.start(seconds: 60, label: "Short", now: now))
        XCTAssertEqual(center.timers.map(\.id), [short.id, long.id], "the soonest first")
        XCTAssertEqual(AOMTimers(defaults: defaults).timers.count, 2, "saved")
        center.ring(now: now.addingTimeInterval(61))
        XCTAssertEqual(center.done.map(\.id), [short.id])
        XCTAssertEqual(center.timers.map(\.id), [long.id])
        center.ring(now: now.addingTimeInterval(62))
        XCTAssertEqual(center.done.count, 1, "rings once")
        center.repeat(short.id, now: now)
        XCTAssertTrue(center.done.isEmpty)
        XCTAssertEqual(center.timers.count, 2)
        for _ in 0..<20 { center.start(seconds: 60, now: now) }
        XCTAssertEqual(center.timers.count, AOMTimers.limit)
    }

    /// A timer that rang comes before everything on the island.
    func testARungTimerLeadsTheIsland() {
        let done = AOMLiveActivity(id: "a", kind: .timerDone, symbol: "bell.fill", leading: "Tea", trailing: "Time's up")
        let recording = AOMLiveActivity(id: "b", kind: .recording, symbol: "record.circle", leading: "Recording", trailing: "00:10")
        let running = AOMLiveActivity(id: "c", kind: .timer, symbol: "timer", leading: "Tea", trailing: "02:00")
        XCTAssertEqual(AOMIslandModel.ordered([running, recording, done]).map(\.id), ["a", "b", "c"])
    }

    // MARK: Makers

    func testMakerLines() {
        XCTAssertEqual(AOMMakerQuery.parse("qr https://example.com/a b"), .qr("https://example.com/a b"))
        XCTAssertEqual(AOMMakerQuery.parse("QR code Hello"), .qr("Hello"))
        XCTAssertEqual(AOMMakerQuery.parse("password"), .password(length: 20, symbols: true))
        XCTAssertEqual(AOMMakerQuery.parse("password 32 plain"), .password(length: 32, symbols: false))
        XCTAssertEqual(AOMMakerQuery.parse("비밀번호 16자리"), .password(length: 16, symbols: true))
        for text in ["qr", "qr ", "password 4", "password manager", "passwords", "qrt x"] { XCTAssertNil(AOMMakerQuery.parse(text), text) }
        XCTAssertNil(AOMMakerQuery.parse("qr " + String(repeating: "a", count: 2_001)))
    }

    func testPasswordsHoldEveryKindAndNoLookalikes() {
        var seen = Set<String>()
        for _ in 0..<200 {
            let password = AOMPasswordMaker.make(length: 12, symbols: true)
            XCTAssertEqual(password.count, 12)
            XCTAssertTrue(password.contains(where: \.isLowercase) && password.contains(where: \.isUppercase) && password.contains(where: \.isNumber))
            XCTAssertTrue(password.contains { "!@#$%&*-_=+?".contains($0) })
            XCTAssertFalse(password.contains { "0O1lI".contains($0) })
            seen.insert(password)
        }
        XCTAssertEqual(seen.count, 200)
        XCTAssertTrue(AOMPasswordMaker.make(length: 20, symbols: false).allSatisfy { $0.isLetter || $0.isNumber })
        XCTAssertEqual(AOMPasswordMaker.make(length: 2, symbols: true).count, 8, "never shorter than eight")
        XCTAssertGreaterThan(AOMPasswordMaker.bits(length: 20, symbols: true), 100)
    }

    @MainActor
    func testQRCodeIsAPictureThatReadsBack() throws {
        let image = try XCTUnwrap(AOMMakers.qr("https://example.com", side: 480))
        XCTAssertGreaterThanOrEqual(image.size.width, 480)
        var rect = CGRect(origin: .zero, size: image.size)
        let picture = try XCTUnwrap(image.cgImage(forProposedRect: &rect, context: nil, hints: nil))
        let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: nil)
        let found = detector?.features(in: CIImage(cgImage: picture)).compactMap { ($0 as? CIQRCodeFeature)?.messageString }
        XCTAssertEqual(found, ["https://example.com"])
    }

    // MARK: Colours

    func testColorFormats() throws {
        let blue = try XCTUnwrap(AOMColorFormat.parse("#1D70F0"))
        XCTAssertEqual(AOMColorFormat.hex.text(blue), "#1D70F0")
        XCTAssertEqual(AOMColorFormat.rgb.text(blue), "rgb(29, 112, 240)")
        XCTAssertEqual(AOMColorFormat.hsl.text(blue), "hsl(216, 88%, 53%)")
        XCTAssertTrue(AOMColorFormat.swiftUI.text(blue).hasPrefix("Color(red: 0.114, green: 0.439"))
        XCTAssertEqual(AOMColorFormat.parse("fff")?.hex, "#FFFFFF")
        for text in ["", "#12", "blue", "#12345G"] { XCTAssertNil(AOMColorFormat.parse(text), text) }
        // OKLCH there and back is the same colour.
        for hex in ["#1D70F0", "#EE612C", "#000000", "#FFFFFF", "#808080", "#8E47E6"] {
            let color = try XCTUnwrap(AOMColorFormat.parse(hex))
            XCTAssertEqual(AOMColorMath.srgb(AOMColorFormat.oklch(color)).hex, hex)
        }
        XCTAssertEqual([21.0, 5, 3.2, 1.1].map(AOMColorFormat.grade), ["AAA", "AA", "Large text only", "Too low"])
    }

    @MainActor
    func testShelfKeepsTheNewestFirstWithoutRepeats() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "AOM90ColorShelf"))
        defaults.removePersistentDomain(forName: "AOM90ColorShelf")
        defer { defaults.removePersistentDomain(forName: "AOM90ColorShelf") }
        let shelf = AOMColorShelf(defaults: defaults)
        let colors = (0..<40).map { AOMRGB(Double($0) / 40, 0.5, 0.5) }
        colors.forEach(shelf.add)
        shelf.add(colors[39 - 2])
        XCTAssertEqual(shelf.colors.count, AOMColorShelf.limit)
        XCTAssertEqual(shelf.colors.first?.hex, colors[37].hex)
        XCTAssertEqual(Set(shelf.colors.map(\.hex)).count, shelf.colors.count)
        shelf.format = .oklch
        XCTAssertEqual(AOMColorShelf(defaults: defaults).format, .oklch)
        XCTAssertEqual(AOMColorShelf(defaults: defaults).colors.map(\.hex), shelf.colors.map(\.hex))
    }

    // MARK: Idle work

    /// Mission Control is looked for often only when it can have opened.
    func testMissionControlLooksSlowDownWhenNothingHappens() {
        func pause(showing: Bool = false, quick: Bool = false, announced: Bool = false, input: Double) -> Double {
            MissionControlWatch.pause(showing: showing, quick: quick, announced: announced, sinceInput: input)
        }
        XCTAssertEqual(pause(input: 0.2), 0.5, "someone is at the Mac")
        XCTAssertEqual(pause(input: 60), 3, "nobody is, a backstop all the same")
        XCTAssertEqual(pause(announced: true, input: 0.2), 2)
        XCTAssertEqual(pause(showing: true, announced: true, input: 60), 0.5)
        XCTAssertEqual(pause(showing: true, quick: true, announced: true, input: 60), 0.2)
    }

    // MARK: Shortcut sheet, converter

    func testShortcutSheetSearchesTitlesMenusAndKeys() {
        func item(_ title: String, _ keys: String) -> PaletteMenuItem {
            PaletteMenuItem(id: title, title: title, path: ["File"], shortcut: keys, isEnabled: true, isChecked: false)
        }
        let groups = [(menu: "File", items: [item("New Tab", "⌘T"), item("Print…", "⌘P")]), (menu: "Edit", items: [item("Undo", "⌘Z")])]
        XCTAssertEqual(CheatSheetView.filter(groups, query: " ").count, 2)
        XCTAssertEqual(CheatSheetView.filter(groups, query: "tab").first?.items.map(\.title), ["New Tab"])
        XCTAssertEqual(CheatSheetView.filter(groups, query: "file").first?.items.count, 2, "a menu's name keeps all of it")
        XCTAssertEqual(CheatSheetView.filter(groups, query: "⌘Z").map(\.menu), ["Edit"])
        XCTAssertTrue(CheatSheetView.filter(groups, query: "nothing").isEmpty)
        XCTAssertEqual(CheatSheetView.filter(groups, query: "tab file").first?.items.map(\.title), ["New Tab"], "words in any order")
        XCTAssertEqual(CheatSheetView.filter(groups, query: "ㅅ뮤").first?.items.map(\.title), ["New Tab"], "tab with Korean on")
        // Two stacks, each menu under the shorter one.
        let dealt = CheatSheetView.columns(groups + [(menu: "View", items: [item("Zoom In", "⌘+")])])
        XCTAssertEqual(dealt.map { $0.map(\.menu) }, [["File"], ["Edit", "View"]])
    }

    func testConverterSaysWhatACopySaved() {
        // Re-review 04-28: 100 steps at most for a file, and the last one always.
        let told = AOMLocked<[Double]>([])
        let progress = MediaConvertModel.byTheHundredth { value in told.withValue { $0.append(value) } }
        for step in 1...10_000 { progress(Double(step) / 10_000) }
        XCTAssertLessThanOrEqual(told.value.count, 101)
        XCTAssertEqual(told.value.last, 1)
        XCTAssertTrue(MediaConvertModel.change(from: 4_000_000, to: 1_000_000).hasSuffix("75 % smaller"))
        XCTAssertFalse(MediaConvertModel.change(from: 1_000_000, to: 4_000_000).contains("smaller"))
        XCTAssertFalse(MediaConvertModel.change(from: 0, to: 4_000_000).contains("smaller"))
        XCTAssertEqual(TwoFactorView.tint("GitHub"), TwoFactorView.tint("github"), "one colour per issuer")
    }

    // MARK: Mirror, Cleaning Mode

    func testMicrophoneBarAndEscHold() {
        XCTAssertEqual(AOMMirror.bar(-80), 0)
        XCTAssertEqual(AOMMirror.bar(-25), 0.5, accuracy: 0.001)
        XCTAssertEqual(AOMMirror.bar(3), 1)
        let now = Date()
        XCTAssertFalse(AOMCleaningMode.holdEnds(since: nil, now: now))
        XCTAssertFalse(AOMCleaningMode.holdEnds(since: now.addingTimeInterval(-1), now: now))
        XCTAssertTrue(AOMCleaningMode.holdEnds(since: now.addingTimeInterval(-2), now: now))
        XCTAssertTrue(AOMCleaningMode.lengths.contains(AOMCleaningMode.standardLength))
        XCTAssertLessThanOrEqual(AOMCleaningMode.lengths.max() ?? 0, 120, "never locked for long")
    }
}
