import AppKit
import LocalAuthentication
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.3.1, reader 07: Quick Entry's sentences, the scratchpad and the 2FA list
/// when their files can't be read, and a save of the automations that fails.
@MainActor
final class AOM931Read07Tests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("aom931-07-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    // MARK: Quick Entry

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
        return calendar
    }

    /// Month, day, hour and minute of what `text` names, said on Thursday 26
    /// November 2026 at 10:00 in Seoul; two numbers for a whole day.
    private func read(_ text: String) throws -> (title: String, at: [Int?])? {
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 26, hour: 10)))
        guard let sentence = QuickEntryParser.parse(text, now: now, calendar: calendar) else { return nil }
        let parts = calendar.dateComponents([.month, .day, .hour, .minute], from: sentence.date)
        return (sentence.title, sentence.hasTime ? [parts.month, parts.day, parts.hour, parts.minute] : [parts.month, parts.day])
    }

    private func check(_ text: String, _ title: String, _ at: [Int], line: UInt = #line) throws {
        let found = try XCTUnwrap(try read(text), text, line: line)
        XCTAssertEqual(found.title, title, text, line: line)
        XCTAssertEqual(found.at, at.map { Optional($0) }, text, line: line)
    }

    func testKoreanDaysThatWereReadAsAnotherDay() throws {
        try check("내일모레 발표", "발표", [11, 28])
        try check("모레 3시 회의", "회의", [11, 28, 15, 0])
        try check("다다음 주 월요일 회의", "회의", [12, 7])
        try check("다음 주 월요일 회의", "회의", [11, 30])
    }

    func testALengthOfTimeIsNotAnHour() throws {
        try check("내일 3시간 공부", "3시간 공부", [11, 27])
        XCTAssertNil(try read("3시간 공부"))
        try check("책 3시 반납", "책 반납", [11, 26, 15, 0])
        try check("3시 반에 회의", "회의", [11, 26, 15, 30])
        try check("내일 3시반 회의", "회의", [11, 27, 15, 30])
    }

    /// 9.16: the end of a meeting was left in its title ("5시까지 회의").
    func testAnEndIsTheLength() throws {
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 26, hour: 10)))
        for (text, start, minutes) in [("내일 3시~5시 회의", 15, 120), ("내일 3시부터 5시까지 회의", 15, 120), ("내일 오전 9시~6시 회의", 9, 540),
                                       ("내일 오전 9시부터 오후 6시 30분까지 회의", 9, 570), ("내일 14:00-15:30 회의", 14, 90), ("내일 밤 11시~새벽 1시 회의", 23, 120),
                                       ("회의 tomorrow 3-5pm", 15, 120), ("회의 tomorrow 11-1pm", 11, 120), ("회의 tomorrow 9:00 to 9:45", 9, 45),
                                       ("내일 3시 회의", 15, 60), ("내일 5시까지 회의", 17, 60)] {
            let sentence = try XCTUnwrap(QuickEntryParser.parse(text, now: now, calendar: calendar), text)
            XCTAssertEqual(sentence.title, "회의", text)
            XCTAssertEqual(calendar.component(.hour, from: sentence.date), start, text)
            XCTAssertEqual(sentence.duration, TimeInterval(minutes * 60), text)
        }
    }

    func testRangeKeepsEndMarkerAndMidnightOnTheCorrectSide() throws {
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2027, month: 12, day: 31, hour: 10)))
        for (text, start, minutes) in [("9시부터 오후 6시까지 회의", 9, 540), ("9시~오후 6시 회의", 9, 540),
                                      ("23시~밤 12시 회의", 23, 60), ("20:00-01:30 회의", 20, 330),
                                      ("09:00-00:15 회의", 9, 915), ("tomorrow 11-1pm meeting", 11, 120)] {
            let found = try XCTUnwrap(QuickEntryParser.parse(text, now: now, calendar: calendar), text)
            XCTAssertEqual(calendar.component(.hour, from: found.date), start, text)
            XCTAssertEqual(found.duration, TimeInterval(minutes * 60), text)
        }
        // A dash or 부터 that no time stands before leaves the time its half of the day.
        for (text, title, start) in [("회의 - 오전 3시", "회의", 3), ("내일부터 오전 5시 수영", "수영", 5), ("내일까지 보고서 오전 2시", "보고서", 2)] {
            let found = try XCTUnwrap(QuickEntryParser.parse(text, now: now, calendar: calendar), text)
            XCTAssertEqual(found.title, title, text)
            XCTAssertEqual(calendar.component(.hour, from: found.date), start, text)
        }
        XCTAssertEqual(QuickEntryParser.parse("밤 11시부터 오전 0시까지 회의", now: now, calendar: calendar)?.duration, 3_600)
        for text in ["9시~25시 회의", "10:00-12:65 회의", "9시부터 오전 15시까지 회의", "9시~24시 30분 회의"] {
            XCTAssertNil(QuickEntryParser.parse(text, now: now, calendar: calendar), text)
        }
    }

    func testExplicitKoreanYearAndWeekAreNotDiscarded() throws {
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 26, hour: 10)))
        let leap = try XCTUnwrap(QuickEntryParser.parse("2028년 2월 29일 점검", now: now, calendar: calendar))
        XCTAssertEqual(leap.title, "점검")
        XCTAssertEqual(AOMDateMath.isoDay(leap.date, calendar: calendar), "2028-02-29")
        try check("이번 주 월요일 회의", "회의", [11, 23])
        try check("다음주 월요일 회의", "회의", [11, 30])
        try check("3일 치과", "치과", [12, 3])
        for text in ["2027년 2월 29일 점검", "999999999999년 3월 2일 점검", "-3일 후 알림", "-30분 뒤 전화", "123시 회의", "3일 동안 운동"] {
            XCTAssertNil(QuickEntryParser.parse(text, now: now, calendar: calendar), text)
        }
    }

    func testDaysOfTheMonthAndDaysFromNow() throws {
        try check("25일 치과", "치과", [12, 25])
        try check("30일 3시 치과", "치과", [11, 30, 15, 0])
        try check("31일 월세", "월세", [12, 31])
        try check("12월 4일(금) 14:00 회의", "회의", [12, 4, 14, 0])
        try check("4일 금요일 회의", "회의", [12, 4])
        try check("2주 뒤 점검", "점검", [12, 10])
        try check("3일 후에 반납", "반납", [11, 29])
        try check("일주일 뒤 3시 통화", "통화", [12, 3, 15, 0])
        try check("한 달 뒤 갱신", "갱신", [12, 26])
        for text in ["1박 2일 여행", "3일 동안 운동", "3일차 기록"] { XCTAssertNil(try read(text), text) }
    }

    func testWaitsMonthsAndLengths() throws {
        try check("30분 뒤 전화", "전화", [11, 26, 10, 30])
        try check("2시간 반 뒤에 회의", "회의", [11, 26, 12, 30])
        try check("call mom in 20 minutes", "call mom", [11, 26, 10, 20])
        try check("다음 달 5일 월세", "월세", [12, 5])
        try check("다음달 5일 오후 3시 회의", "회의", [12, 5, 15, 0])
        try check("이번 달 말일 카드값", "카드값", [11, 30])
        try check("말일까지 신고", "신고", [11, 30])
        try check("내일 하루 종일 워크숍", "워크숍", [11, 27])
        try check("종일반 등록 내일", "종일반 등록", [11, 27])
        for text in ["다음 달 32일 회의", "다음 달 여행 계획", "월말 정산", "말일"] { XCTAssertNil(try read(text), text) }
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 26, hour: 10)))
        for (text, minutes) in [("내일 3시부터 2시간 회의", 120), ("내일 3시부터 90분간 회의", 90), ("내일 3시 회의 1시간 반 동안", 90)] {
            let sentence = try XCTUnwrap(QuickEntryParser.parse(text, now: now, calendar: calendar), text)
            XCTAssertEqual(sentence.title, "회의", text)
            XCTAssertEqual(sentence.duration, TimeInterval(minutes * 60), text)
        }
    }

    func testTonight() throws {
        try check("call mom tonight", "call mom", [11, 26, 20, 0])
        try check("dinner tonight 21:30", "dinner", [11, 26, 21, 30])
        try check("call at 9 tonight", "call", [11, 26, 21, 0])
        try check("backup tonight at 12", "backup", [11, 27, 0, 0])
    }

    // MARK: Scratchpad

    func testNotesThatCannotBeReadAreKeptAndSaid() throws {
        let file = folder.appendingPathComponent("notes.json"), damaged = Data("[{".utf8)
        try damaged.write(to: file)
        let store = ScratchpadStore(fileURL: file)
        XCTAssertEqual(store.notes.map(\.title), ["Your earlier notes couldn't be read"])
        store.add("new")
        store.saveNow()
        let kept = try XCTUnwrap(try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .first { $0.lastPathComponent.hasPrefix("notes.json.unreadable-") })
        XCTAssertEqual(try Data(contentsOf: kept), damaged)
        XCTAssertTrue(store.notes.first?.text.contains(kept.lastPathComponent) == true)
        XCTAssertEqual(ScratchpadStore(fileURL: file).notes.count, 2, "what is written from now on is saved")
        XCTAssertTrue(ScratchpadStore.unreadableText(file: file, kept: nil).contains("not saved"))
    }

    func testTypingWithoutAPauseIsSavedToo() {
        XCTAssertEqual(ScratchpadStore.wait(first: 100, now: 100), ScratchpadStore.settle, accuracy: 0.001)
        XCTAssertEqual(ScratchpadStore.wait(first: 100, now: 104.5), 0.5, accuracy: 0.001)
        XCTAssertEqual(ScratchpadStore.wait(first: 100, now: 130), 0)
    }

    // MARK: Two-factor codes

    private final class Keychain: TwoFactorSecretStore {
        private var items: [String: Data] = [:]
        func read(_ account: String) -> (OSStatus, Data?) { items[account].map { (errSecSuccess, $0) } ?? (errSecItemNotFound, nil) }
        func set(_ data: Data?, account: String, label: String) -> OSStatus { items[account] = data; return errSecSuccess }
    }

    func testADamagedAccountListIsKeptAndSaid() async throws {
        let file = folder.appendingPathComponent("accounts.json")
        try Data("[{".utf8).write(to: file)
        let vault = TwoFactorVault(fileURL: file, keychain: Keychain())
        XCTAssertEqual(vault.storageState, .setAside)
        let said = try XCTUnwrap(vault.message)
        XCTAssertTrue(said.contains("accounts.json.unreadable-"), said)
        let unlocked = await vault.unlock()
        XCTAssertTrue(unlocked)
        XCTAssertEqual(vault.message, said, "still there once the window is unlocked")
        vault.lock()
    }

    func testSecretsWithoutANameCanBeToldApart() async throws {
        let vault = TwoFactorVault(fileURL: folder.appendingPathComponent("accounts.json"), keychain: Keychain())
        _ = await vault.unlock()
        XCTAssertEqual(try vault.add(link: "JBSWY3DPEHPK3PXP").title, "Unnamed Account")
        XCTAssertThrowsError(try vault.add(link: "GEZDGNBVGY3TQOJQ")) {
            XCTAssertEqual($0 as? TwoFactorVault.AddError, .needsName)
        }
        XCTAssertEqual(try vault.add(link: "GEZDGNBVGY3TQOJQ", fallbackName: "Bank").title, "Bank")
        let named = try vault.add(link: "otpauth://totp/bob?secret=GEZDGNBVGY3TQOJQ", fallbackName: "Work")
        XCTAssertEqual([named.title, named.subtitle], ["Work", "bob"], "the name typed beside a link that has none")
        let own = try vault.add(link: "otpauth://totp/GitHub:me?secret=GEZDGNBVGY3TQOJQ&issuer=GitHub", fallbackName: "Work")
        XCTAssertEqual(own.title, "GitHub")
    }

    func testWhatAScanAndAnUnlockSay() {
        XCTAssertEqual(TwoFactorVault.scanSummary(added: ["GitHub"], failures: []), "Added GitHub.")
        XCTAssertEqual(TwoFactorVault.scanSummary(added: ["GitHub"], failures: ["No."]), "Added GitHub. 1 not added: No.")
        XCTAssertEqual(TwoFactorVault.scanSummary(added: [], failures: ["No."]), "No.")
        XCTAssertTrue(TwoFactorVault.wasDismissed(LAError(.userCancel)))
        XCTAssertFalse(TwoFactorVault.wasDismissed(LAError(.authenticationFailed)))
    }

    // MARK: Saving the automations

    func testASaveThatKeepsFailingIsToldOnce() throws {
        let manager = PresetManager(directory: folder, unsavedGrace: 0)
        defer { manager.flushPendingWrites() }
        let told = expectation(description: "told")
        told.assertForOverFulfill = true
        let expected = PresetManager.unsavedDetail(PresetCodec.Failure.invalidFormat)
        // Called on the manager's own queue.
        manager.unsavedReporter = { @Sendable detail in
            XCTAssertEqual(detail, expected)
            told.fulfill()
        }
        var preset = Preset(name: "Master Preset", isMaster: true)
        preset.activationGroups = [ActivationGroup(name: " ")]
        manager.saveInBackground(preset, createBackup: false)
        manager.saveInBackground(preset, createBackup: false)
        wait(for: [told], timeout: 10)
        XCTAssertNotNil(manager.lastPersistError)
        preset.activationGroups = [ActivationGroup(name: "Browsers")]
        manager.save(preset, createBackup: false)
        XCTAssertNil(manager.lastPersistError)
    }

    // MARK: Cards and snippets

    func testACardSaysWhenItHoldsOnlyTheStart() {
        let whole = String(repeating: "가", count: PinnedContent.maximumCharacters)
        XCTAssertFalse(PinnedContent.isCut(whole))
        XCTAssertTrue(PinnedContent.isCut(whole + "나"))
    }

    func testASnippetFormForgetsItsAnswers() {
        let form = SnippetCaretForm()
        form.values = ["Name": "kept no longer than the form"]
        form.cancel()
        XCTAssertTrue(form.values.isEmpty)
    }
}
