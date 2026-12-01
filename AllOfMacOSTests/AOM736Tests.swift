import AppKit
import Security
import XCTest
@testable import AllOfMacOS

/// 7.36: the rest of the 7.35 review (Codex, AOM-7.35 종합 개선 명세서) —
/// stores that keep their data when a read or a write fails (P1-01, 04, 05,
/// 06, 13, 14), where an agent's question goes (P1-02), and Quick Entry's
/// note destination (P2-07).
final class AOM736Tests: XCTestCase {
    private var temporary: URL!

    override func setUpWithError() throws {
        temporary = FileManager.default.temporaryDirectory.appendingPathComponent("aom736-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let enumerator = FileManager.default.enumerator(at: temporary, includingPropertiesForKeys: nil) {
            for case let url as URL in enumerator { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path) }
        }
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: temporary.path)
        try? FileManager.default.removeItem(at: temporary)
    }

    private func lock(_ url: URL) throws {
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: url.path)
    }

    private func unlock(_ url: URL, folder: Bool = false) throws {
        try FileManager.default.setAttributes([.posixPermissions: folder ? 0o755 : 0o644], ofItemAtPath: url.path)
    }

    // MARK: P1-01 — two-factor changes land in the list and the keychain together

    private final class FakeKeychain: TwoFactorSecretStore {
        var items: [String: Data] = [:]
        func read(_ account: String) -> (OSStatus, Data?) {
            items[account].map { (errSecSuccess, $0) } ?? (errSecItemNotFound, nil)
        }
        func set(_ data: Data?, account: String, label: String) -> OSStatus {
            items[account] = data
            return errSecSuccess
        }
    }

    private final class Switch { var on = false }

    @MainActor
    func testTwoFactorChangesThatCannotBeSavedAreUndone() throws {
        let keychain = FakeKeychain(), failing = Switch()
        let url = temporary.appendingPathComponent("accounts.json")
        let vault = TwoFactorVault(fileURL: url, keychain: keychain, writeFile: { data, url in
            if failing.on { throw CocoaError(.fileWriteNoPermission) }
            try data.write(to: url)
        })
        let account = try vault.add(link: "otpauth://totp/GitHub:me?secret=JBSWY3DPEHPK3PXP&issuer=GitHub")
        XCTAssertEqual(keychain.items.count, 1)
        failing.on = true
        XCTAssertThrowsError(try vault.add(link: "otpauth://totp/Other:me?secret=GEZDGNBVGY3TQOJQ&issuer=Other"))
        XCTAssertEqual(vault.accounts.count, 1, "the account that wasn't saved isn't listed")
        XCTAssertEqual(keychain.items.count, 1, "nor kept in the keychain")
        XCTAssertFalse(vault.rename(account, issuer: "Renamed", name: "x"))
        XCTAssertEqual(vault.accounts.first?.issuer, "GitHub")
        XCTAssertFalse(vault.remove(account))
        XCTAssertEqual(vault.accounts.count, 1)
        XCTAssertEqual(keychain.items.count, 1, "the secret stays while the list still holds the account")
        failing.on = false
        let reopened = TwoFactorVault(fileURL: url, keychain: keychain)
        XCTAssertEqual(reopened.accounts.map(\.issuer), ["GitHub"], "what was reported saved is still there")
        XCTAssertTrue(reopened.remove(reopened.accounts[0]))
        XCTAssertTrue(keychain.items.isEmpty)
    }

    @MainActor
    func testAnUnreadableAccountListIsNeverWrittenOver() throws {
        let url = temporary.appendingPathComponent("accounts.json")
        let keychain = FakeKeychain()
        let first = TwoFactorVault(fileURL: url, keychain: keychain)
        _ = try first.add(link: "otpauth://totp/GitHub:me?secret=JBSWY3DPEHPK3PXP&issuer=GitHub")
        let before = try Data(contentsOf: url)
        try lock(url)
        let vault = TwoFactorVault(fileURL: url, keychain: keychain)
        try XCTSkipUnless(vault.storageState != .ok, "this runner can read a 000 file (running as root)")
        XCTAssertThrowsError(try vault.add(link: "otpauth://totp/Other:me?secret=GEZDGNBVGY3TQOJQ&issuer=Other"))
        try unlock(url)
        XCTAssertEqual(try Data(contentsOf: url), before)
    }

    // MARK: P1-04 — Folder Rules waits instead of forgetting what it handled

    func testAFolderRulesMemoryThatCannotBeReadIsAProblemNotAFreshStart() throws {
        let store = FolderRulesStore(directory: temporary)
        XCTAssertNil(store.loadMemoryReport().problem, "no file yet is a first run")
        try store.save(memory: FolderRuleMemory())
        XCTAssertNil(store.loadMemoryReport().problem)
        try Data("not json".utf8).write(to: store.stateURL)
        let damaged = store.loadMemoryReport()
        XCTAssertNotNil(damaged.problem)
        let copies = try FileManager.default.contentsOfDirectory(atPath: temporary.path).filter { $0.hasPrefix("state.damaged-") }
        XCTAssertEqual(copies.count, 1, "the damaged list is kept")
        try store.save(memory: FolderRuleMemory())
        try lock(store.stateURL)
        let unreadable = store.loadMemoryReport()
        try XCTSkipIf(unreadable.problem == nil, "this runner can read a 000 file (running as root)")
        XCTAssertTrue(unreadable.problem?.contains("automatic runs wait") == true)
    }

    // MARK: P1-06 — a drag file written for a removed capture is thrown away

    private static func pixel() -> CGImage {
        let context = CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(NSColor.systemTeal.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
        return context.makeImage()!
    }

    private final class Gate: @unchecked Sendable { var started = false; var open = false }

    @MainActor
    func testADragFileForARemovedCaptureIsThrownAway() async throws {
        let gate = Gate()
        let cache = CaptureDragFiles(directory: temporary.appendingPathComponent("drag", isDirectory: true), writeFile: { _, folder in
            gate.started = true
            while !gate.open { try await Task.sleep(nanoseconds: 10_000_000) }
            let file = folder.appendingPathComponent("Capture.png")
            try Data([1, 2, 3]).write(to: file)
            return file
        })
        let entry = CaptureHistoryEntry(image: Self.pixel(), kind: .area, capturedAt: Date(), windowTitle: nil, fileURL: nil)
        cache.prefetch(entry)
        for _ in 0..<300 where !gate.started { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertTrue(gate.started, "the write began")
        cache.purge([entry.id])
        gate.open = true
        for _ in 0..<50 { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertFalse(cache.hasFiles(for: entry.id), "nothing of the removed capture stays in the drag folder")
        XCTAssertNil(cache.readyFile(for: entry))
    }

    // MARK: P1-14 — the interrupted-recordings list survives a bad read

    @MainActor
    func testInterruptedRecordingsSurviveAJournalThatCannotBeRead() throws {
        RecordingRecovery.folderOverride = temporary
        defer { RecordingRecovery.folderOverride = nil }
        let one = temporary.appendingPathComponent("one.mov"), two = temporary.appendingPathComponent("two.mov")
        let three = temporary.appendingPathComponent("three.mov")
        for url in [one, two, three] { try Data([0]).write(to: url) }
        let journal = temporary.appendingPathComponent("interrupted-recordings.json")
        try JSONEncoder().encode([one.path, two.path]).write(to: journal)
        XCTAssertEqual(Set(RecordingRecovery.pending()), [one, two])
        try lock(journal)
        try XCTSkipIf(RecordingRecovery.journal() != .unreadable, "this runner can read a 000 file (running as root)")
        try RecordingRecovery.add(three)
        XCTAssertEqual(RecordingRecovery.pending(), [three], "the new recording is registered on its own")
        try unlock(journal)
        XCTAssertEqual(Set(RecordingRecovery.pending()), [one, two, three], "the old list was never rewritten")
        RecordingRecovery.remove(two)
        XCTAssertEqual(Set(RecordingRecovery.pending()), [one, three])
        // Damaged bytes that can't be kept aside stay where they are.
        try Data("{".utf8).write(to: journal)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: temporary.path)
        XCTAssertEqual(RecordingRecovery.journal(), .unreadable)
        try unlock(temporary, folder: true)
        XCTAssertEqual(try String(contentsOf: journal, encoding: .utf8), "{")
    }

    // MARK: P1-02 — an agent's question leaves this Mac

    func testAnAgentsQuestionIsSaidToLeaveThisMac() {
        for provider in [AOMAIProvider.claudeCode, .codex, .deepSeekHarness] {
            let egress = provider.egress(model: "", baseURL: "")
            XCTAssertTrue(egress.leavesMac, "\(provider)")
            XCTAssertTrue(egress.label(provider).contains("answered by"), "\(provider)")
        }
        XCTAssertFalse(AOMAIProvider.apple.egress(model: "", baseURL: "").leavesMac)
        // A receipt saved before 7.35 that said "stays" is read as having left.
        let old = AOMAIReceipt(destination: "Claude Code · its own read-only access", leavesMac: false, allowed: "Nothing")
        XCTAssertTrue(old.mayHaveLeftMac)
    }

    // MARK: UX-08 — an If/Else step moves between its lists

    func testAStepMovesBetweenThenAndElseAndOutOfTheIf() throws {
        var branch = TriggerAction(actionType: .ifElse)
        let first = TriggerAction(actionType: .snapWindowLeft), second = TriggerAction(actionType: .snapWindowRight)
        let other = TriggerAction(actionType: .wait)
        branch.parameters.children = [first]
        branch.parameters.elseChildren = [second, other]
        let after = TriggerAction(actionType: .wait)
        let steps = [branch, after]
        let rows = ActionTree.rows(steps)
        XCTAssertEqual(rows.first { $0.id == first.id }?.branch, .then)
        XCTAssertEqual(rows.first { $0.id == second.id }?.branch, .otherwise)
        XCTAssertNil(rows.first { $0.id == after.id }?.branch)
        // Else's one step to Then: it joins the end of Then; the rest stays.
        let moved = try XCTUnwrap(ActionTree.movedToOtherBranch(steps, step: second.id))
        XCTAssertEqual(moved[0].parameters.children?.map(\.id), [first.id, second.id])
        XCTAssertEqual(moved[0].parameters.elseChildren?.map(\.id), [other.id])
        XCTAssertNil(ActionTree.problem(moved), "the moved recipe is still valid")
        // Out of the If: right after it, at the top level.
        let out = try XCTUnwrap(ActionTree.movedOutOfContainer(steps, step: other.id))
        XCTAssertEqual(out.map(\.id), [branch.id, other.id, after.id])
        XCTAssertNil(ActionTree.movedToOtherBranch(steps, step: after.id), "a top-level step has no other branch")
    }

    // MARK: UX-06 / UX-07 — the Activity axis and the Focus band

    @MainActor
    func testTheActivityKeysStayOnTheAxisAndTheFocusBandLeavesGapsEmpty() {
        XCTAssertEqual(StatisticsView.step(from: nil, by: -1, count: 7), 6, "from the newest span")
        XCTAssertEqual(StatisticsView.step(from: 0, by: -1, count: 7), 0)
        XCTAssertEqual(StatisticsView.step(from: 6, by: 1, count: 7), 6)
        XCTAssertEqual(StatisticsView.step(from: 3, by: 1, count: 7), 4)
        let calendar = Calendar(identifier: .gregorian)
        let day = calendar.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: 0))!
        func at(_ hour: Double) -> Date { day.addingTimeInterval(hour * 3600) }
        let morning = FocusLogEntry(start: at(9), end: at(9.5), plannedMinutes: 25, focusedSeconds: 1500, completed: true)
        let stopped = FocusLogEntry(start: at(13), end: at(13.25), plannedMinutes: 25, focusedSeconds: 900, completed: false)
        let yesterday = FocusLogEntry(start: at(-5), end: at(-4.5), plannedMinutes: 25, focusedSeconds: 1500, completed: true)
        let now = at(15.5)
        let today = FocusTodayBand.today([yesterday, stopped, morning], now: now, calendar: calendar)
        XCTAssertEqual(today.map(\.id), [morning.id, stopped.id])
        let axis = FocusTodayBand.axis(for: today, now: now, calendar: calendar)
        XCTAssertEqual(axis.start, at(8))
        XCTAssertEqual(axis.end, at(16))
        let first = FocusTodayBand.span(morning, axis: axis, width: 800)
        let second = FocusTodayBand.span(stopped, axis: axis, width: 800)
        XCTAssertEqual(first.minX, 100, accuracy: 0.001)
        XCTAssertEqual(first.width, 50, accuracy: 0.001)
        XCTAssertGreaterThan(second.minX, first.minX + first.width, "the time between them stays empty")
        XCTAssertEqual(FocusTodayBand.caption(today), "1 finished · 40 min focused")
        XCTAssertEqual(FocusStage.symbol(for: .shortBreak), "cup.and.saucer", "phases differ without colour")
    }

    // MARK: P2-07 — the note's destination is said before typing

    func testQuickEntrySaysANoteGoesToClipboardHistory() throws {
        XCTAssertEqual(QuickEntryStore.Destination.note.title, "Clipboard Note")
        let readme = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("README.md"), encoding: .utf8)
        XCTAssertTrue(readme.contains("clipboard notes (kept in Clipboard history, not the Notes app)"))
        XCTAssertFalse(readme.contains("Apple%20Silicon%20%26%20Intel"), "the release is arm64 only")
    }
}
