import AppKit
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 7.25.0 — DeepSeek's 2026-11-28 spec (five paid-app features) and the HUD frame.
@MainActor
final class AOM725Tests: XCTestCase {
    // MARK: HUD

    func testHUDWindowLeavesRoomForTheDrawnShadow() {
        let size = AOMHUDWindow.windowSize(card: NSSize(width: 200, height: 160))
        XCTAssertEqual(size.width, 200 + AOMHUDWindow.margin * 2)
        XCTAssertGreaterThanOrEqual(AOMHUDWindow.margin, 10 * 2 + 4, "blur radius × 2 + drop must fit, or the shadow is clipped square")
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: true)
        panel.hasShadow = true
        AOMHUDWindow.configure(panel)
        XCTAssertFalse(panel.hasShadow, "the window-server shadow draws the Dark Mode outline")
        XCTAssertFalse(panel.isOpaque)
    }

    // MARK: Macro recording

    private func event(_ t: TimeInterval, _ kind: MacroRecordedEvent.Kind) -> MacroRecordedEvent { .init(time: t, kind: kind) }

    func testRecordingBecomesSteps() {
        let steps = MacroRecording.steps([
            event(0, .activate(path: "/Applications/TextEdit.app", name: "TextEdit")),
            event(0.2, .click(button: 0, count: 1, normalized: CGPoint(x: 0.5, y: 0.25), modifiers: 0,
                              target: ClickTarget(display: 7))),
            event(0.4, .key(code: 4, characters: "h", modifiers: 0)),
            event(0.5, .key(code: 34, characters: "i", modifiers: 0)),
            event(0.6, .key(code: 36, characters: "\r", modifiers: 0)),
            event(3.0, .key(code: 1, characters: "s", modifiers: NSEvent.ModifierFlags.command.rawValue)),
        ])
        XCTAssertEqual(steps.map(\.actionType), [.activateApplication, .moveMouseToPosition, .leftClick, .typeText,
                                                 .sendKeyStroke, .wait, .sendKeyStroke])
        XCTAssertEqual(steps[1].parameters.mouseX, 0.5)
        XCTAssertEqual(steps[1].parameters.mouseDisplayID, 7, "replays on the display it was recorded on")
        XCTAssertEqual(steps[3].parameters.text, "hi")
        XCTAssertEqual(steps[4].parameters.shortcutKeyCode, 36)
        XCTAssertEqual(steps[5].parameters.waitMs, 2400)
        XCTAssertEqual(steps[6].parameters.shortcutModifiers, NSEvent.ModifierFlags.command.rawValue)
    }

    func testDoubleClickFoldsAndWindowPointWins() {
        let target = ClickTarget(display: 1, windowPoint: CGPoint(x: 0.1, y: 0.2))
        let steps = MacroRecording.steps([
            event(0, .click(button: 0, count: 1, normalized: CGPoint(x: 0.3, y: 0.3), modifiers: 0, target: target)),
            event(0.2, .click(button: 0, count: 2, normalized: CGPoint(x: 0.3, y: 0.3), modifiers: 0, target: target)),
        ])
        XCTAssertEqual(steps.map(\.actionType), [.moveMouseToPosition, .doubleLeftClick])
        XCTAssertEqual(steps[0].parameters.mouseRelativeToWindow, true)
        XCTAssertEqual(steps[0].parameters.mouseX, 0.1)
        XCTAssertNil(steps[0].parameters.mouseDisplayID)
    }

    func testNamedControlIsPressedByName() {
        let element = ClickTarget.Element(title: "Save", identifier: "", role: "AXButton", bundleID: "com.apple.TextEdit")
        let steps = MacroRecording.steps([event(0, .click(button: 0, count: 1, normalized: .zero, modifiers: 0,
                                                          target: ClickTarget(element: element)))])
        XCTAssertEqual(steps.map(\.actionType), [.pressAccessibilityElement])
        XCTAssertEqual(steps[0].parameters.uiElementTitle, "Save")
        XCTAssertEqual(steps[0].parameters.targetApplicationBundleID, "com.apple.TextEdit")
        // A double click on it falls back to coordinates.
        let double = MacroRecording.steps([
            event(0, .click(button: 0, count: 1, normalized: CGPoint(x: 0.4, y: 0.4), modifiers: 0, target: ClickTarget(element: element))),
            event(0.1, .click(button: 0, count: 2, normalized: CGPoint(x: 0.4, y: 0.4), modifiers: 0, target: ClickTarget(element: element))),
        ])
        XCTAssertEqual(double.map(\.actionType), [.moveMouseToPosition, .doubleLeftClick])
    }

    func testCommandTabIsNotRecordedTwice() {
        let steps = MacroRecording.steps([
            event(0, .key(code: 48, characters: "\t", modifiers: NSEvent.ModifierFlags.command.rawValue)),
            event(0.1, .activate(path: "/Applications/Safari.app", name: "Safari")),
        ])
        XCTAssertEqual(steps.map(\.actionType), [.activateApplication])
    }

    func testKoreanIMETypingIsComposed() {
        let keys: [MacroRecordedEvent] = Array("dkssud").enumerated().map { index, c in
            event(Double(index) * 0.1, .key(code: 0, characters: String(c), modifiers: 0, korean: true))
        } + [event(0.7, .key(code: 0, characters: "!", modifiers: 0, korean: false))]
        let steps = MacroRecording.steps(keys)
        XCTAssertEqual(steps.compactMap(\.parameters.text), ["안녕", "!"])
    }

    // MARK: Conflict palette

    func testConflictPaletteChoices() {
        XCTAssertTrue(ConflictPaletteSettings.shouldAsk(matchCount: 2, enabled: true))
        XCTAssertFalse(ConflictPaletteSettings.shouldAsk(matchCount: 1, enabled: true))
        XCTAssertFalse(ConflictPaletteSettings.shouldAsk(matchCount: 3, enabled: false))
        XCTAssertEqual(ConflictPaletteSettings.choice(for: "2", keyCode: 19, count: 3), .one(1))
        XCTAssertNil(ConflictPaletteSettings.choice(for: "4", keyCode: 21, count: 3))
        XCTAssertEqual(ConflictPaletteSettings.choice(for: "a", keyCode: 0, count: 3), .all)
        XCTAssertEqual(ConflictPaletteSettings.choice(for: "", keyCode: 53, count: 3), .cancel)
    }

    // MARK: Time tracking

    func testLedgerMergesSamplesAndDropsIdle() {
        var ledger = TimeLedger()
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        for i in 0..<6 { ledger.record(bundleID: "a", app: "A", title: "doc", at: t0.addingTimeInterval(Double(i) * 5), idle: false) }
        ledger.record(bundleID: "b", app: "B", title: nil, at: t0.addingTimeInterval(30), idle: false)
        ledger.record(bundleID: "b", app: "B", title: nil, at: t0.addingTimeInterval(35), idle: false)
        ledger.record(bundleID: "b", app: "B", title: nil, at: t0.addingTimeInterval(40), idle: false)
        ledger.record(bundleID: "b", app: "B", title: nil, at: t0.addingTimeInterval(45), idle: true)
        ledger.record(bundleID: "b", app: "B", title: nil, at: t0.addingTimeInterval(300), idle: false)
        XCTAssertEqual(ledger.segments.count, 3)
        XCTAssertEqual(ledger.segments[0].duration, 25)
        XCTAssertEqual(ledger.segments[1].start, t0.addingTimeInterval(25), "starts at the previous sample")
        XCTAssertEqual(ledger.segments[1].duration, 15)
        XCTAssertEqual(ledger.kept.count, 2, "the 0 s segment after idle is dropped")
    }

    func testTimeReports() {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let segments = [TimeSegment(start: t0, end: t0.addingTimeInterval(3600), bundleID: "com.apple.dt.Xcode", app: "Xcode", title: "AOM — Package.swift"),
                        TimeSegment(start: t0, end: t0.addingTimeInterval(1800), bundleID: "com.apple.Safari", app: "Safari", title: "News, today")]
        XCTAssertEqual(TimeReport.byApp(segments).map(\.name), ["Xcode", "Safari"])
        let categories = TimeReport.byCategory(segments, categories: ["com.apple.dt.Xcode": .productive])
        XCTAssertEqual(categories[.productive], 3600)
        XCTAssertEqual(categories[.neutral], 1800)
        let project = TimeProject(name: "AOM", match: "aom", rate: 50)
        let billed = TimeReport.byProject(segments, projects: [project])
        XCTAssertEqual(billed.first?.amount, 50)
        let csv = TimeReport.csv(segments, projects: [project]).split(separator: "\n")
        XCTAssertEqual(csv.first, "start,end,app,title,project,minutes,amount")
        XCTAssertTrue(csv.contains { $0.contains("\"News, today\"") }, "commas are quoted")
        XCTAssertEqual(TimeReport.duration(3_720), "1 h 2 min")
    }

    // MARK: Backups

    func testBackupSafety() {
        XCTAssertNotNil(BackupPlanner.problem(source: "/Users/me", destination: "/"))
        XCTAssertNotNil(BackupPlanner.problem(source: "/Users/me", destination: "/Users/me/Backup"))
        XCTAssertNotNil(BackupPlanner.problem(source: "/Volumes/Disk/me", destination: "/Volumes/Disk"))
        XCTAssertNotNil(BackupPlanner.problem(source: "/Users/me", destination: "/System/Volumes/x"))
        XCTAssertNil(BackupPlanner.problem(source: "/Users/me/Documents", destination: "/Volumes/Backup/Documents"))
        XCTAssertNotNil(BackupPlanner.problem(source: "/Users/me/Documents", destination: NSHomeDirectory()))
        XCTAssertNotNil(BackupPlanner.problem(source: "/Users/me/Documents", destination: "/Volumes"))
        XCTAssertNotNil(BackupPlanner.problem(source: "/Users/me/Documents", destination: "/Users/other"))
        XCTAssertNotNil(BackupPlanner.problem(source: "/Users/me/Docs/", destination: "/Users/me/Docs/../Docs/sub"), "normalized first")
        // A symlink to the source is the source.
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("aom725-link-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let real = root.appendingPathComponent("real"), link = root.appendingPathComponent("link")
        try? FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        try? FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        XCTAssertNotNil(BackupPlanner.problem(source: real.path, destination: link.appendingPathComponent("backup").path))
        XCTAssertFalse(BackupPlanner.hasRoom(needed: 100, available: 110))
        XCTAssertTrue(BackupPlanner.hasRoom(needed: 100, available: 120))
        XCTAssertEqual(BackupPlanner.verifySample((0..<50).map(String.init)).count, 5)
        let now = Date()
        let old = BackupEngine.safetyNetFormatter.string(from: now.addingTimeInterval(-8 * 86_400))
        let fresh = BackupEngine.safetyNetFormatter.string(from: now.addingTimeInterval(-86_400))
        XCTAssertEqual(BackupPlanner.expiredSafetyNets([old, fresh, "junk"], now: now, days: 7), [old])
    }

    func testBackupScheduleIsDue() {
        let now = Date()
        var set = BackupSet(name: "x", source: "/a", destination: "/b", schedule: .daily)
        XCTAssertTrue(set.isDue(now: now, destinationAvailable: true))
        XCTAssertFalse(set.isDue(now: now, destinationAvailable: false))
        set.lastRun = now.addingTimeInterval(-3600)
        XCTAssertFalse(set.isDue(now: now, destinationAvailable: true))
        set.schedule = .manual
        set.lastRun = nil
        XCTAssertFalse(set.isDue(now: now, destinationAvailable: true))
    }

    func testIncrementalAndMirrorRunsOnDisk() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("aom725-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("src"), destination = root.appendingPathComponent("dst")
        try FileManager.default.createDirectory(at: source.appendingPathComponent("sub"), withIntermediateDirectories: true)
        try Data("one".utf8).write(to: source.appendingPathComponent("a.txt"))
        try Data("two".utf8).write(to: source.appendingPathComponent("sub/b.txt"))
        var set = BackupSet(name: "t", source: source.path, destination: destination.path, mode: .mirror)

        let first = try BackupEngine.run(set)
        XCTAssertEqual(first.copied, 2)
        XCTAssertEqual(first.verified, 2)
        XCTAssertFalse(first.failed)

        let second = try BackupEngine.run(set)
        XCTAssertEqual(second.copied, 0, "nothing changed")
        XCTAssertEqual(second.unchanged, 2)

        try FileManager.default.removeItem(at: source.appendingPathComponent("a.txt"))
        try Data("two, longer".utf8).write(to: source.appendingPathComponent("sub/b.txt"))
        let third = try BackupEngine.run(set)
        XCTAssertEqual(third.copied, 1)
        XCTAssertEqual(third.movedToSafetyNet, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.appendingPathComponent("a.txt").path))
        let nets = try FileManager.default.contentsOfDirectory(atPath: destination.appendingPathComponent(BackupEngine.safetyNetFolder).path)
        XCTAssertEqual(nets.count, 1, "the deleted file is kept in SafetyNet")
        XCTAssertEqual(try String(contentsOf: destination.appendingPathComponent("sub/b.txt"), encoding: .utf8), "two, longer")

        set.mode = .incremental
        try Data("new".utf8).write(to: source.appendingPathComponent("c.txt"))
        let fourth = try BackupEngine.run(set)
        XCTAssertEqual(fourth.copied, 1)
        XCTAssertEqual(fourth.movedToSafetyNet, 0)
    }

    // MARK: Hotspot Saver

    func testHotspotLogic() {
        XCTAssertEqual(HotspotSaverLogic.transition(wasCostly: false, isCostly: true), .joined)
        XCTAssertEqual(HotspotSaverLogic.transition(wasCostly: true, isCostly: false), .left)
        XCTAssertEqual(HotspotSaverLogic.transition(wasCostly: true, isCostly: true), .none)
        XCTAssertEqual(HotspotSaverLogic.delta(previous: 100, current: 250), 150)
        XCTAssertEqual(HotspotSaverLogic.delta(previous: (1 << 32) - 10, current: 5), 15, "a wrapped 32-bit counter")
        XCTAssertEqual(HotspotSaverLogic.delta(previous: 1_000_000_000, current: 500), 500, "a counter reset is not 3 GB")
        XCTAssertEqual(HotspotSaverLogic.crossed(before: 700, after: 1_050, budget: 1_000), [0.8, 1.0])
        XCTAssertEqual(HotspotSaverLogic.crossed(before: 850, after: 900, budget: 1_000), [])
        XCTAssertEqual(HotspotSaverLogic.crossed(before: 0, after: 5_000, budget: 0), [])
    }

    // MARK: Remote files

    func testSyncPlans() {
        let t = Date(timeIntervalSince1970: 1_800_000_000)
        let e = { (size: Int64, offset: TimeInterval) in FileSyncPlanner.Entry(size: size, modified: t.addingTimeInterval(offset)) }
        let local = ["same": e(1, 0), "newLocal": e(1, 0), "editedLocal": e(2, 100), "goneRemote": e(1, 0), "both": e(5, 300)]
        let remote = ["same": e(1, 30), "newRemote": e(1, 0), "editedLocal": e(1, 0), "goneLocal": e(1, 0), "both": e(6, 200)]
        let baseline = ["editedLocal": FileSyncPlanner.Baseline(local: e(1, 0), remote: e(1, 0)),
                        "goneRemote": .init(local: e(1, 0), remote: e(1, 0)),
                        "goneLocal": .init(local: e(1, 0), remote: e(1, 0)),
                        "both": .init(local: e(1, 0), remote: e(1, 0))]
        let two = FileSyncPlanner.plan(local: local, remote: remote, baseline: baseline, direction: .twoWay, policy: .newer)
        XCTAssertEqual(Set(two.operations), Set([.upload("newLocal"), .download("newRemote"), .upload("editedLocal"),
                                                  .deleteLocal("goneRemote"), .deleteRemote("goneLocal"), .upload("both")]))
        XCTAssertEqual(two.unchanged, 1, "30 s apart is the same (sftp lists minutes)")
        let skip = FileSyncPlanner.plan(local: local, remote: remote, baseline: baseline, direction: .twoWay, policy: .skip)
        XCTAssertEqual(skip.conflicts, ["both"])
        let up = FileSyncPlanner.plan(local: local, remote: remote, direction: .upload, policy: .newer)
        XCTAssertTrue(up.operations.contains(.deleteRemote("newRemote")))
        XCTAssertFalse(up.operations.contains { if case .download = $0 { true } else { false } })
        XCTAssertEqual(FileSyncPlanner.backoff(attempt: 3), 4)
    }

    func testWebDAVPropfindParsing() {
        let xml = """
        <?xml version="1.0"?><d:multistatus xmlns:d="DAV:">
        <d:response><d:href>/dav/files/me/Docs/</d:href><d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop></d:propstat></d:response>
        <d:response><d:href>/dav/files/me/Docs/My%20Notes.txt</d:href><d:propstat><d:prop><d:resourcetype/>
        <d:getcontentlength>42</d:getcontentlength><d:getlastmodified>Sat, 28 Nov 2026 10:00:00 GMT</d:getlastmodified></d:prop></d:propstat></d:response>
        <d:response><d:href>/dav/files/me/Docs/Sub/</d:href><d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop></d:propstat></d:response>
        </d:multistatus>
        """
        let items = WebDAVParser.items(Data(xml.utf8), basePath: "/dav/files/me")
        XCTAssertEqual(items.map(\.path), ["/Docs", "/Docs/My Notes.txt", "/Docs/Sub"])
        XCTAssertEqual(items[1].size, 42)
        XCTAssertNotNil(items[1].modified)
        XCTAssertTrue(items[2].isFolder)
        XCTAssertEqual(WebDAVClient(base: URL(string: "https://h/dav/files/me")!, user: "", password: "").url("/Docs/My Notes.txt").absoluteString,
                       "https://h/dav/files/me/Docs/My%20Notes.txt")
    }

    func testS3ListingAndSigning() {
        let xml = """
        <ListBucketResult><IsTruncated>true</IsTruncated><NextContinuationToken>tok</NextContinuationToken>
        <Contents><Key>photos/a.jpg</Key><LastModified>2026-11-28T10:00:00.000Z</LastModified><Size>10</Size></Contents>
        <Contents><Key>photos/</Key><Size>0</Size></Contents>
        <CommonPrefixes><Prefix>photos/2026/</Prefix></CommonPrefixes></ListBucketResult>
        """
        let page = S3ListParser.parse(Data(xml.utf8))
        XCTAssertEqual(page.next, "tok")
        XCTAssertEqual(page.items.map(\.path), ["/photos/2026", "/photos/a.jpg"])
        XCTAssertNotNil(page.items[1].modified)
        XCTAssertEqual(S3Signer.encodePath("a b/c+d"), "a%20b/c%2Bd")

        let client = S3Client(endpoint: URL(string: "https://s3.us-east-1.amazonaws.com")!, bucket: "bucket", region: "us-east-1",
                              accessKey: "AKID", secretKey: "secret")
        var request = URLRequest(url: client.url(key: "photos/a b.jpg"))
        request.httpMethod = "GET"
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        S3Signer.sign(&request, accessKey: "AKID", secretKey: "secret", region: "us-east-1", date: date)
        let auth = request.value(forHTTPHeaderField: "Authorization") ?? ""
        XCTAssertTrue(auth.hasPrefix("AWS4-HMAC-SHA256 Credential=AKID/20270115/us-east-1/s3/aws4_request, SignedHeaders=host;x-amz-content-sha256;x-amz-date, Signature="))
        XCTAssertEqual(auth.split(separator: "=").last?.count, 64)
        var again = URLRequest(url: client.url(key: "photos/a b.jpg"))
        again.httpMethod = "GET"
        S3Signer.sign(&again, accessKey: "AKID", secretKey: "secret", region: "us-east-1", date: date)
        XCTAssertEqual(again.value(forHTTPHeaderField: "Authorization"), auth, "deterministic")
        XCTAssertEqual(request.url?.absoluteString, "https://s3.us-east-1.amazonaws.com/bucket/photos/a%20b.jpg")
    }

    func testSFTPListingParsing() {
        let now = Date(timeIntervalSince1970: 1_795_000_000) // Nov 2026
        let output = """
        drwxr-xr-x    3 me  staff     96 Nov 20 09:15 .
        drwxr-xr-x    5 me  staff    160 Nov 20 09:15 ..
        -rw-r--r--    1 me  staff   1234 Nov 20 09:15 report final.pdf
        drwxr-xr-x    2 me  staff     64 Jan  3  2025 old
        lrwxr-xr-x    1 me  staff     10 Nov 19 08:00 link -> target
        """
        let items = SFTPListParser.items(output, in: "/home/me", now: now)
        XCTAssertEqual(items.map(\.name), ["report final.pdf", "old", "link"])
        XCTAssertEqual(items[0].path, "/home/me/report final.pdf")
        XCTAssertEqual(items[0].size, 1234)
        XCTAssertTrue(items[1].isFolder)
        XCTAssertEqual(Calendar.current.component(.year, from: items[1].modified ?? now), 2025)
        XCTAssertEqual(RemotePath.parent("/a/b/c.txt"), "/a/b")
        XCTAssertEqual(RemotePath.parent("/a"), "/")
        XCTAssertEqual(RemotePath.ancestors("/a/b/c.txt"), ["/a", "/a/b"])
        XCTAssertEqual(RemotePath.ancestors("/c.txt"), [])
        XCTAssertEqual(try SFTPClient.quote(#"a "b"\c"#), #""a \"b\"\\c""#)
        XCTAssertThrowsError(try SFTPClient.quote("a\nrm -rf x"), "a line break would start a second batch command")
        XCTAssertTrue(SFTPClient.isSafeDestination("me@host.example"))
        XCTAssertFalse(SFTPClient.isSafeDestination("-oProxyCommand=touch /tmp/x"))
        XCTAssertFalse(SFTPClient.isSafeDestination("me@host extra"))
        XCTAssertTrue(SFTPClient.explain("Host key verification failed.", destination: "me@h").contains("known_hosts"))
    }
}
