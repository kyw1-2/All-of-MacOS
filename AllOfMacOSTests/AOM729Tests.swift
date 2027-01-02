import AppKit
import Security
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 7.29: DeepSeek's 7.28.0 review (D1–D10) and the whole-codebase audit
/// (docs/design-7.29.md).
@MainActor
final class AOM729Tests: XCTestCase {
    private func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("aom729-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    // MARK: D1–D10

    func testConnectionMapNeverQuitsAOMOrLaunchd() {
        XCTAssertFalse(ConnectionMap.canQuit(pid: 4321, own: 4321))
        XCTAssertFalse(ConnectionMap.canQuit(pid: 1, own: 4321))
        XCTAssertFalse(ConnectionMap.canQuit(pid: 0, own: 4321))
        XCTAssertTrue(ConnectionMap.canQuit(pid: 999, own: 4321))
    }

    func testBase32RefusesCutSecrets() {
        XCTAssertNil(TOTP.base32Decode("AB"), "10 bits: a cut secret, not one zero byte")
        XCTAssertNil(TOTP.base32Decode("A"), "five bits make no byte")
        XCTAssertEqual(TOTP.base32Decode("MZXW6==="), Data("foo".utf8))
        XCTAssertEqual(TOTP.base32Decode("MZXW6YQ="), Data("foob".utf8))
        XCTAssertEqual(TOTP.base32Decode("GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ"), Data("12345678901234567890".utf8))
    }

    /// One secret for every account, never the login keychain.
    private struct OneSecret: TwoFactorSecretStore {
        func read(_ account: String) -> (OSStatus, Data?) { (errSecSuccess, Data("12345678901234567890".utf8)) }
        func set(_ data: Data?, account: String, label: String) -> OSStatus { errSecSuccess }
    }

    func testVaultNeverKeepsLockedImportsOrServesRemovedCodes() async throws {
        let vault = TwoFactorVault(fileURL: try temporaryFolder().appendingPathComponent("accounts.json"), keychain: OneSecret())
        XCTAssertThrowsError(try vault.add(link: "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ", fallbackName: "Fixture")) {
            XCTAssertEqual($0 as? TwoFactorVault.AddError, .locked)
        }
        XCTAssertEqual(vault.cachedSecretCount, 0)
        let unlocked = await vault.unlock()
        XCTAssertTrue(unlocked)
        let account = try vault.add(link: "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ", fallbackName: "Fixture")
        let date = Date()
        XCTAssertNotNil(vault.code(for: account, at: date))
        XCTAssertTrue(vault.remove(account))
        XCTAssertNil(vault.code(for: account, at: date))
        XCTAssertNil(vault.code(for: account, at: date.addingTimeInterval(60)))
        XCTAssertEqual(vault.cachedSecretCount, 0)
    }

    /// 9.3.1: with an account. An empty vault holds no secret at any time.
    func testVaultSecretsLeaveMemoryWhenTheUnlockEnds() async throws {
        let vault = TwoFactorVault(fileURL: try temporaryFolder().appendingPathComponent("accounts.json"), keychain: OneSecret())
        let unlocked = await vault.unlock()
        XCTAssertTrue(unlocked)
        let account = try vault.add(link: "otpauth://totp/GitHub:me?secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ&issuer=GitHub")
        XCTAssertTrue(vault.isUnlocked)
        XCTAssertNotNil(vault.code(for: account))
        XCTAssertEqual(vault.cachedSecretCount, 1)
        vault.expireIfNeeded(now: Date().addingTimeInterval(TwoFactorVault.unlockLifetime + 1))
        XCTAssertFalse(vault.isUnlocked)
        XCTAssertEqual(vault.cachedSecretCount, 0)
        XCTAssertNil(vault.code(for: account), "nor is one read again while it is locked")
        XCTAssertEqual(vault.cachedSecretCount, 0)
    }

    func testWorldClockShowsHalfHourZones() {
        XCTAssertEqual(PanelCalendarCard.offsetText(seconds: 0), "")
        XCTAssertEqual(PanelCalendarCard.offsetText(seconds: 9 * 3600), "+9h")
        XCTAssertEqual(PanelCalendarCard.offsetText(seconds: 5 * 3600 + 1800), "+5:30", "Kolkata from UTC")
        XCTAssertEqual(PanelCalendarCard.offsetText(seconds: -(3 * 3600 + 1800)), "-3:30", "St John's")
        XCTAssertEqual(PanelCalendarCard.offsetText(seconds: 5 * 3600 + 2700), "+5:45", "Kathmandu")
        let kolkata = TimeZone(identifier: "Asia/Kolkata")!, utc = TimeZone(identifier: "UTC")!
        XCTAssertTrue(PanelCalendarCard.time(Date(timeIntervalSince1970: 0), kolkata, local: utc).contains("+5:30"))
    }

    func testScratchpadExportsDoNotCollideAndArePrivate() throws {
        let store = ScratchpadStore(fileURL: try temporaryFolder().appendingPathComponent("notes.json"))
        let one = store.add("Same title\nfirst"), two = store.add("Same title\nsecond")
        let a = try XCTUnwrap(store.exportFile(one)), b = try XCTUnwrap(store.exportFile(two))
        XCTAssertNotEqual(a, b)
        XCTAssertEqual(a.lastPathComponent, b.lastPathComponent, "the dragged file keeps the note's name")
        XCTAssertEqual(try String(contentsOf: a, encoding: .utf8), "Same title\nfirst")
        XCTAssertEqual(try String(contentsOf: b, encoding: .utf8), "Same title\nsecond")
        let mode = try FileManager.default.attributesOfItem(atPath: a.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(mode?.intValue, 0o600)
    }

    func testNewConnectionsCountPortsToo() {
        let https = ConnectionMap.Connection(proto: "tcp4", local: "a", remoteHost: "1.2.3.4", remotePort: "443", state: "")
        let alt = ConnectionMap.Connection(proto: "tcp4", local: "a", remoteHost: "1.2.3.4", remotePort: "8443", state: "")
        XCTAssertNotEqual(ConnectionMap.pairKey("Safari", https), ConnectionMap.pairKey("Safari", alt))
    }

    func testBluetoothReadingGoesStaleAfterAMinute() {
        let now = Date()
        XCTAssertTrue(BluetoothBatteries.isStale(nil, now: now))
        XCTAssertFalse(BluetoothBatteries.isStale(now.addingTimeInterval(-30), now: now))
        XCTAssertTrue(BluetoothBatteries.isStale(now.addingTimeInterval(-61), now: now))
    }

    func testLinkedItemsFindAMovedFileThroughItsBookmark() {
        let pdf = ItemLinks.Item(id: UUID(), title: "Report", url: "file:///old/Report.pdf", bookmark: Data([1]), added: Date())
        let mail = ItemLinks.Item(id: UUID(), title: "Mail", url: "message://%3Cx@y%3E", bookmark: nil, added: Date())
        let library = ItemLinks.linking(ItemLinks.Library(), pdf, mail)
        let moved = URL(fileURLWithPath: "/new/Report.pdf")
        XCTAssertTrue(ItemLinks.related(to: moved, in: library).isEmpty, "the stored path no longer matches")
        let found = ItemLinks.related(to: moved, in: library) { $0.id == pdf.id ? moved : nil }
        XCTAssertEqual(found.map(\.title), ["Mail"])
    }

    // MARK: Audit §2.1 — clipboard payloads stay in their blobs

    func testLazyReferencesRoundTripAndRefuseLookalikes() {
        let name = String(repeating: "ab", count: 32)
        let reference = ClipboardBlobVault.reference(name: name, size: 123_456)
        XCTAssertEqual(ClipboardBlobVault.parse(reference)?.name, name)
        XCTAssertEqual(ClipboardBlobVault.parse(reference)?.size, 123_456)
        XCTAssertEqual(ClipboardBlobVault.size(of: reference), 123_456)
        XCTAssertNil(ClipboardBlobVault.parse(Data("AOMLAZY1:short:1".utf8)))
        XCTAssertNil(ClipboardBlobVault.parse(Data("plain text".utf8)))
        // Copied text that only looks like a reference stays text.
        let lookalike = ClipboardBlobVault.reference(name: String(repeating: "cd", count: 32), size: 3)
        XCTAssertEqual(ClipboardBlobVault.shared.resolve(lookalike), lookalike)
    }

    func testSavedPayloadsLeaveMemoryAndComeBackOnDemand() async throws {
        let directory = try temporaryFolder().appendingPathComponent("Clipboard", isDirectory: true)
        let store = ClipboardStore(directory: directory)
        await store.ready()
        let big = Data((0..<40_000).map { UInt8(truncatingIfNeeded: $0 &* 7 &+ 3) })
        let text = String(repeating: "log line\n", count: 4_000)
        _ = store.createTextItem(text)
        let entry = try XCTUnwrap(store.entries.first)
        XCTAssertGreaterThan(entry.byteCount, ClipboardHistoryArchive.blobThreshold)
        let digest = entry.payloadDigest
        await store.flush()
        let kept = try XCTUnwrap(store.entries.first { $0.id == entry.id })
        let raw = try XCTUnwrap(kept.items.first?[NSPasteboard.PasteboardType.string.rawValue])
        XCTAssertNotNil(ClipboardBlobVault.parse(raw), "the saved payload left memory")
        XCTAssertEqual(kept.text, text, "the text stays whole for search (r2 rule)")
        XCTAssertEqual(kept.byteCount, entry.byteCount)
        XCTAssertEqual(kept.payloadDigest, digest)
        XCTAssertEqual(kept.resolvedItems.first?[NSPasteboard.PasteboardType.string.rawValue].map { String(decoding: $0, as: UTF8.self) }, text)
        XCTAssertNotNil(big)
    }

    func testOldStylePayloadDigestStillDeduplicates() {
        let items = [[NSPasteboard.PasteboardType.string.rawValue: Data("hello".utf8)]]
        let a = ClipboardEntry(title: "a", items: items), b = ClipboardEntry(title: "b", items: items)
        XCTAssertEqual(a.payloadDigest, b.payloadDigest)
        XCTAssertNotEqual(a.payloadDigest, ClipboardEntry(title: "c", items: [[NSPasteboard.PasteboardType.string.rawValue: Data("hellp".utf8)]]).payloadDigest)
    }

    // MARK: Audit §4.1 — action metadata

    func testEveryActionHasMetadataAndOneRunner() {
        for type in ActionType.allCases {
            let metadata = type.metadata
            XCTAssertFalse(metadata.symbol.isEmpty, type.rawValue)
            XCTAssertFalse(metadata.description.isEmpty, type.rawValue)
            XCTAssertEqual(type.category, metadata.category)
            XCTAssertEqual(type.iconName, metadata.symbol)
            let runners = [ExtendedActions.handles(type), ParityActions.handles(type), Actions728.handles(type)].filter { $0 }.count
            XCTAssertLessThanOrEqual(runners, 1, "\(type.rawValue) is claimed by \(runners) runners")
        }
    }

    // MARK: Audit §4.2

    func testDefaultsKeysKeepTheirStoredNames() {
        XCTAssertEqual(AOMDefaultsKey.hudEnabled, "AOMHUDEnabled")
        XCTAssertEqual(AOMDefaultsKey.audioMute("com.apple.Safari"), "AOMAudioMute_com.apple.Safari")
        XCTAssertEqual(AOMDefaultsKey.audioMagicBoost("x"), "AOMAudioMagicBoost_x")
        XCTAssertEqual(AOMDefaultsKey.audioRoute("x"), "AOMAudioRoute_x")
        XCTAssertEqual(AOMDefaultsKey.audioGain("x"), "AOMAudioGain_x")
    }

    func testMenuBarRestartIncludesMenuBarAgent() {
        XCTAssertTrue(AOMSystemRestarter.menuBarHosts.contains("MenuBarAgent"), "macOS 27 hosts system items there")
    }

    // MARK: R4 archives

    func testArchivePathsThatLeaveTheFolderAreRefused() {
        XCTAssertNil(AOMArchive.safeRelativePath("../etc/passwd"))
        XCTAssertNil(AOMArchive.safeRelativePath("a/../../b"))
        XCTAssertNil(AOMArchive.safeRelativePath("/etc/passwd"))
        XCTAssertNil(AOMArchive.safeRelativePath("~/x"))
        XCTAssertNil(AOMArchive.safeRelativePath("a\u{0}b"), "NUL")
        XCTAssertEqual(AOMArchive.safeRelativePath("./a//b/"), "a/b")
    }

    func testArchivesRoundTripAndPasswordsAreChecked() throws {
        let root = try temporaryFolder()
        let source = root.appendingPathComponent("src", isDirectory: true)
        try FileManager.default.createDirectory(at: source.appendingPathComponent("sub"), withIntermediateDirectories: true)
        try Data("hello".utf8).write(to: source.appendingPathComponent("a.txt"))
        let blob = Data((0..<200_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        try blob.write(to: source.appendingPathComponent("sub/b.bin"))
        for format in AOMArchive.Format.allCases {
            let archive = root.appendingPathComponent("t." + format.pathExtension)
            try AOMArchive.create([source], format: format, to: archive)
            XCTAssertEqual(try AOMArchive.list(archive).filter { !$0.isDirectory }.count, 2, format.title)
            let out = root.appendingPathComponent("out-" + format.rawValue)
            let result = try AOMArchive.extract(archive, to: out)
            XCTAssertEqual(result.written.count, 2, format.title)
            XCTAssertEqual(try Data(contentsOf: out.appendingPathComponent("src/sub/b.bin")), blob, format.title)
        }
        let locked = root.appendingPathComponent("locked.zip")
        try AOMArchive.create([source.appendingPathComponent("a.txt")], format: .zip, passphrase: "s3cret", to: locked)
        XCTAssertThrowsError(try AOMArchive.extract(locked, to: root.appendingPathComponent("none"))) {
            XCTAssertEqual($0 as? AOMArchive.Failure, .needsPassword)
        }
        let opened = try AOMArchive.extract(locked, to: root.appendingPathComponent("open"), passphrase: "s3cret")
        XCTAssertEqual(try String(contentsOf: try XCTUnwrap(opened.written.first), encoding: .utf8), "hello")
        XCTAssertThrowsError(try AOMArchive.create([source], format: .sevenZip, passphrase: "x", to: root.appendingPathComponent("p.7z")))
    }

    // MARK: R1 media

    func testConvertedCopiesNeverReplaceAFile() {
        let source = URL(fileURLWithPath: "/tmp/Clip.mov")
        let mp4 = MediaConverter.videoPresets[0], hevc = MediaConverter.videoPresets[2]
        XCTAssertEqual(MediaConverter.destination(for: source, preset: mp4, exists: { _ in false }).lastPathComponent, "Clip.mp4")
        XCTAssertEqual(MediaConverter.destination(for: source, preset: hevc, exists: { _ in false }).lastPathComponent, "Clip (converted).mov",
                       "the source's own name is never the output")
        var taken: Set<String> = ["Clip.mp4", "Clip (converted).mp4"]
        XCTAssertEqual(MediaConverter.destination(for: source, preset: mp4, exists: { taken.contains($0.lastPathComponent) }).lastPathComponent,
                       "Clip (converted 2).mp4")
        taken.removeAll()
        XCTAssertEqual(MediaConverter.gifTimes(duration: 1.0).count, 10)
        XCTAssertEqual(MediaConverter.gifTimes(duration: 0).count, 0)
        XCTAssertEqual(MediaConverter.kind(of: URL(fileURLWithPath: "/a.mov")), .video)
        XCTAssertEqual(MediaConverter.kind(of: URL(fileURLWithPath: "/a.m4a")), .audio)
        XCTAssertEqual(MediaConverter.kind(of: URL(fileURLWithPath: "/a.png")), .image)
        XCTAssertNil(MediaConverter.kind(of: URL(fileURLWithPath: "/a.txt")))
        XCTAssertTrue(MediaConverter.imagePresets.contains { $0.fileExtension == "png" })
    }

    // MARK: R3 compare

    func testTextDiffIsMinimalAndPairsChanges() throws {
        let lines = try XCTUnwrap(TextDiff.diff(["a", "b", "c"], ["a", "x", "c", "d"]))
        XCTAssertEqual(TextDiff.counts(lines).added, 2)
        XCTAssertEqual(TextDiff.counts(lines).removed, 1)
        // 7.37 (D5): rows carry each side's line number and their kind.
        XCTAssertEqual(TextDiff.rows(lines), [TextDiff.Row(left: "a", right: "a", leftNumber: 1, rightNumber: 1),
                                              TextDiff.Row(left: "b", right: "x", leftNumber: 2, rightNumber: 2),
                                              TextDiff.Row(left: "c", right: "c", leftNumber: 3, rightNumber: 3),
                                              TextDiff.Row(left: nil, right: "d", leftNumber: nil, rightNumber: 4)])
        XCTAssertEqual(TextDiff.rows(lines).map(\.kind), [.same, .modified, .same, .added])
        XCTAssertEqual(TextDiff.diff([], ["n"]), [.added("n")])
        XCTAssertEqual(TextDiff.diff(["o"], []), [.removed("o")])
        let big = (0..<5_000).map { "line \($0)" }
        var edited = big; edited[100] = "changed"; edited.append("end")
        XCTAssertEqual(TextDiff.counts(try XCTUnwrap(TextDiff.diff(big, edited))).added, 2)
        XCTAssertNil(TextDiff.diff(big, big.reversed(), deadline: Date.distantPast), "an expired budget gives up")
    }
}
