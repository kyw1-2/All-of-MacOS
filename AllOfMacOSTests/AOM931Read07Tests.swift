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

    func testSecretsWithoutANameCanBeToldApart() throws {
        let vault = TwoFactorVault(fileURL: folder.appendingPathComponent("accounts.json"), keychain: Keychain())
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
