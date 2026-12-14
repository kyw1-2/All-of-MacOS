import AppKit
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 7.37: the Codex 7.36.0 spec (AOM-7.36.0-디자인-성능-고아코드-개선명세서) —
/// results that belong to what is shown (Compare Files, the two-pane
/// browser, Archives), rows that read without colour, and the rest.
@MainActor
final class AOM737Tests: XCTestCase {
    /// Holds named work until released; counts calls and main-thread calls.
    private final class Gate: @unchecked Sendable {
        private let lock = NSLock()
        private var held: Set<String> = []
        private var started: [String] = []
        private var mainThreadCalls = 0

        func hold(_ names: String...) { lock.withLock { held.formUnion(names) } }
        func release() { lock.withLock { held = [] } }
        var calls: [String] { lock.withLock { started } }
        var onMainThread: Int { lock.withLock { mainThreadCalls } }

        /// Records `name`, then waits while it is held (up to 10 s).
        func pass(_ name: String) {
            lock.withLock {
                started.append(name)
                if Thread.isMainThread { mainThreadCalls += 1 }
            }
            let deadline = Date().addingTimeInterval(10)
            while lock.withLock({ held.contains(name) }), Date() < deadline { usleep(5_000) }
        }
    }

    private func waitUntil(_ what: String, timeout: TimeInterval = 10, _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            guard Date() < deadline else { XCTFail("timed out waiting for \(what)"); return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    // MARK: F1 — a comparison belongs to the pair it compared

    func testACompareThatFinishesLateLeavesTheNewPairAlone() async throws {
        let gate = Gate()
        gate.hold("b.txt")
        let model = FileCompareModel(textWork: { _, right in
            gate.pass(right.lastPathComponent)
            let lines: [TextDiff.Line] = right.lastPathComponent == "b.txt"
                ? [.same("a"), .removed("old"), .added("from b")] : [.same("a"), .added("from c")]
            return .success(FileCompareModel.textResult(lines))
        })
        let a = URL(fileURLWithPath: "/tmp/aom737/a.txt"), b = URL(fileURLWithPath: "/tmp/aom737/b.txt")
        let c = URL(fileURLWithPath: "/tmp/aom737/c.txt")
        model.left = a
        model.right = b
        model.compareIfReady()
        try await waitUntil("A/B started") { gate.calls.contains("b.txt") }
        XCTAssertTrue(model.busy)
        XCTAssertEqual(model.compared, FileCompareModel.Pair(left: a, right: b))

        // Picking C clears the table at once, before anything is compared.
        model.right = c
        XCTAssertNil(model.text)
        XCTAssertNil(model.compared, "the titles no longer name B")
        XCTAssertFalse(model.busy)
        XCTAssertEqual(model.content, .none)

        model.compareIfReady()
        try await waitUntil("A/C compared") { model.text != nil }
        XCTAssertEqual(model.compared, FileCompareModel.Pair(left: a, right: c))
        XCTAssertEqual(model.text?.rows.last?.right, "from c")

        // A/B answers last: nothing of it lands.
        gate.release()
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(model.compared, FileCompareModel.Pair(left: a, right: c))
        XCTAssertEqual(model.text?.rows.last?.right, "from c")
        XCTAssertEqual(model.text?.summary, "0 lines removed, 1 added")
        XCTAssertFalse(model.busy)
    }

    func testTheTextResultCarriesItsCountsAndFirstChange() throws {
        let lines = try XCTUnwrap(TextDiff.diff(["a", "b", "c"], ["a", "x", "c", "d"]))
        let result = FileCompareModel.textResult(lines)
        XCTAssertEqual(result.added, 2)
        XCTAssertEqual(result.removed, 1)
        XCTAssertEqual(result.firstChange, 1, "the title and the scroll target come with the result")
        XCTAssertEqual(result.summary, "1 line removed, 2 added")
        XCTAssertNil(FileCompareModel.textResult([.same("a"), .same("b")]).firstChange)
        XCTAssertEqual(FileCompareModel.textResult([.same("a")]).summary, "The texts are the same.")
    }

    func testHugePicturesAreComparedAtThePreviewSize() throws {
        XCTAssertEqual(FileCompareModel.comparedSize(CGSize(width: 3840, height: 2160)), CGSize(width: 3840, height: 2160), "4K fits the budget")
        XCTAssertEqual(FileCompareModel.comparedSize(CGSize(width: 7680, height: 4320)), CGSize(width: 4096, height: 2304), "8K is scaled")
        XCTAssertEqual(FileCompareModel.comparedSize(.zero), .zero)

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("AOM737-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("big.png")
        let side = 5_000 // 25 MP, over the 24 MP budget
        let context = try XCTUnwrap(CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(NSColor.systemTeal.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))

        let read = try XCTUnwrap(FileCompareModel.image(url))
        XCTAssertEqual(read.size, CGSize(width: side, height: side), "the full size comes from the metadata")
        XCTAssertEqual(max(read.image.width, read.image.height), FileCompareModel.previewSide, "never decoded whole")
        let result = try XCTUnwrap(FileCompareModel.imageResult(url, url))
        XCTAssertEqual(result.scaledFrom, CGSize(width: side, height: side), "the card says it was compared smaller")
        XCTAssertEqual(result.changed ?? 0, 0, accuracy: 0.0001)
    }

    // MARK: D5 — rows read without colour

    func testCompareRowsAreMarkedAndReadWithoutColour() {
        let same = TextDiff.Row(left: "a", right: "a", leftNumber: 1, rightNumber: 1)
        let moved = TextDiff.Row(left: "c", right: "c", leftNumber: 3, rightNumber: 4)
        let removedBlank = TextDiff.Row(left: "", right: nil, leftNumber: 2, rightNumber: nil)
        let added = TextDiff.Row(left: nil, right: "d", leftNumber: nil, rightNumber: 4)
        let changed = TextDiff.Row(left: "b", right: "x", leftNumber: 2, rightNumber: 2)

        XCTAssertEqual([same, removedBlank, added, changed].map(\.kind), [.same, .removed, .added, .modified])
        XCTAssertEqual([same, removedBlank, added, changed].map(FileCompareRows.leftMarker), ["", "−", "", "−"])
        XCTAssertEqual([same, removedBlank, added, changed].map(FileCompareRows.rightMarker), ["", "", "+", "+"])

        XCTAssertEqual(FileCompareRows.description(same), "Line 1, the same on both sides: “a”")
        XCTAssertEqual(FileCompareRows.description(moved), "Left line 3, right line 4, the same on both sides: “c”")
        XCTAssertEqual(FileCompareRows.description(removedBlank), "Removed: left line 2, a blank line; nothing on the right",
                       "a real blank line is not the same as no line")
        XCTAssertEqual(FileCompareRows.description(added), "Added: right line 4, “d”; nothing on the left")
        XCTAssertEqual(FileCompareRows.description(changed), "Changed: left line 2, “b”; right line 2, “x”")
    }

    // MARK: F2 — the two-pane browser reads folders off the main thread

    private func paneLister(_ gate: Gate) -> @Sendable (URL) -> Result<[FilesPaneModel.Item], Error> {
        { folder in
            gate.pass(folder.lastPathComponent)
            return .success([FilesPaneModel.Item(url: folder.appendingPathComponent("\(folder.lastPathComponent)-file"),
                                                 isFolder: false, size: 1, modified: nil)])
        }
    }

    func testTheBrowserEndsOnTheLastFolderAskedFor() async throws {
        let side = "aom737-\(UUID().uuidString)"
        defer { UserDefaults.standard.removeObject(forKey: "AOMFilesDualPane_\(side)") }
        let gate = Gate()
        let model = FilesPaneModel(side: side, lister: paneLister(gate))
        try await waitUntil("the first read") { !model.loading && model.listedFolder != nil }

        let root = URL(fileURLWithPath: "/tmp/aom737", isDirectory: true)
        let a = root.appendingPathComponent("A"), b = root.appendingPathComponent("B"), c = root.appendingPathComponent("C")
        model.open(a)
        try await waitUntil("A listed") { model.listedFolder?.path == a.path }
        let aItem = try XCTUnwrap(model.items.first)
        model.selection = [aItem.id]
        XCTAssertEqual(model.urls(for: aItem), [aItem.url])

        gate.hold("A", "B")
        model.open(a)
        XCTAssertTrue(model.items.isEmpty && model.selection.isEmpty, "the old list goes at once")
        XCTAssertEqual(model.urls(for: aItem), [], "no command acts on a list that isn't the folder's")
        model.open(b)
        model.open(c)
        try await waitUntil("C listed") { model.listedFolder?.path == c.path }
        XCTAssertEqual(model.items.map(\.url.lastPathComponent), ["C-file"])
        XCTAssertFalse(model.loading)

        gate.release() // A and B answer last
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(model.folder.path, c.path)
        XCTAssertEqual(model.listedFolder?.path, c.path)
        XCTAssertEqual(model.items.map(\.url.lastPathComponent), ["C-file"], "nothing of A or B lands")
        XCTAssertFalse(model.loading)
        XCTAssertEqual(gate.onMainThread, 0, "folders are never read on the main thread")
    }

    func testManyFinishedTransfersReadTheFolderOnceMore() async throws {
        let side = "aom737-\(UUID().uuidString)"
        defer { UserDefaults.standard.removeObject(forKey: "AOMFilesDualPane_\(side)") }
        let gate = Gate()
        let model = FilesPaneModel(side: side, lister: paneLister(gate))
        try await waitUntil("the first read") { !model.loading }
        let d = URL(fileURLWithPath: "/tmp/aom737/D", isDirectory: true)
        gate.hold("D")
        model.open(d)
        for _ in 0..<10 { model.reload() } // ten transfers finish while D is read
        gate.release()
        try await waitUntil("D listed") { model.listedFolder?.path == d.path && !model.loading }
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(gate.calls.filter { $0 == "D" }.count, 2, "the read, then one merged refresh")
        XCTAssertFalse(model.loading)
    }

    func testFolderListingsSortFoldersFirstAsFinderDoes() {
        let root = URL(fileURLWithPath: "/tmp/aom737", isDirectory: true)
        func item(_ name: String, _ folder: Bool) -> FilesPaneModel.Item {
            FilesPaneModel.Item(url: root.appendingPathComponent(name), isFolder: folder, size: 0, modified: nil)
        }
        let sorted = FilesPaneModel.sorted([item("b10.txt", false), item("Zeta", true), item("b2.txt", false), item("alpha", true)])
        XCTAssertEqual(sorted.map(\.url.lastPathComponent), ["alpha", "Zeta", "b2.txt", "b10.txt"])
    }

    // MARK: Archives — the list belongs to the archive shown

    func testAnArchiveReadLastDoesNotFillTheNewerArchivesList() async throws {
        let gate = Gate()
        gate.hold("one.zip")
        let model = ArchiveToolModel(lister: { url, _ in
            gate.pass(url.lastPathComponent)
            return AOMArchive.Listing(entries: [AOMArchive.Entry(path: "\(url.deletingPathExtension().lastPathComponent).txt",
                                                                 size: 1, isDirectory: false, encrypted: false)])
        })
        let one = URL(fileURLWithPath: "/tmp/aom737/one.zip"), two = URL(fileURLWithPath: "/tmp/aom737/two.zip")
        model.open(one)
        try await waitUntil("one started") { gate.calls.contains("one.zip") }
        XCTAssertTrue(model.canOpen, "another archive can be opened while one is only being read")
        model.open(two)
        try await waitUntil("two listed") { !model.busy }
        XCTAssertEqual(model.entries.map(\.path), ["two.txt"])

        gate.release()
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(model.archive, two)
        XCTAssertEqual(model.entries.map(\.path), ["two.txt"], "one's files never show under two's name")
        XCTAssertFalse(model.busy)
        XCTAssertFalse(model.listing)
    }

    // MARK: F4 — a burst of inputs, with the log empty and full

    func testABurstOfInputsIsOneChangeWhetherTheLogIsEmptyOrFull() {
        for prefill in [0, GestureStatistics.recentEventLimit] {
            let stats = GestureStatistics(defaults: nil)
            for _ in 0..<prefill { stats.recordDetection("warm") }
            let projection = WorkspaceValueProjection(statistics: stats)
            RunLoop.main.run(until: Date().addingTimeInterval(0.05)) // the prefill's change is delivered
            var changes = 0, rebuilt = 0
            let a = stats.objectWillChange.sink { changes += 1 }
            let b = projection.objectWillChange.sink { rebuilt += 1 }
            defer { a.cancel(); b.cancel() }
            let start = Date()
            for index in 0..<10_000 { stats.recordDetection("burst \(index % 7)") }
            let elapsed = Date().timeIntervalSince(start)
            print("AOM-F4 log \(prefill == 0 ? "empty" : "full"): 10,000 inputs in \(Int(elapsed * 1000)) ms, \(changes) change(s), \(rebuilt) Workspace rebuild(s)")
            XCTAssertEqual(changes, 1, "one change for the whole burst")
            XCTAssertEqual(rebuilt, 0, "detections alone never rebuild Workspace's activity")
            XCTAssertEqual(stats.events.count, GestureStatistics.recentEventLimit)
            XCTAssertEqual(stats.events.last?.gesture, "burst \(9_999 % 7)", "the newest input is last")
            XCTAssertEqual(stats.totalGestures, prefill + 10_000)
            XCTAssertLessThan(elapsed, 3, "a full log replaces its oldest event; it never moves the other 2,047")
        }
    }

    func testTheRingKeepsTheLatestInputsInOrder() {
        let stats = GestureStatistics(defaults: nil)
        let limit = GestureStatistics.recentEventLimit
        stats.recordFire("first run")
        for index in 0..<(limit + 5) { stats.recordDetection("d\(index)") }
        XCTAssertEqual(stats.events.count, limit)
        XCTAssertEqual(stats.events.first?.gesture, "d5")
        XCTAssertEqual(stats.events.last?.gesture, "d\(limit + 4)")
        XCTAssertFalse(stats.events.contains { $0.fired }, "the run was pushed out")
        XCTAssertNotNil(stats.lastFired("first run"), "the all-time summary keeps it")
    }

    func testBurstMeasurement() {
        let stats = GestureStatistics(defaults: nil)
        for _ in 0..<GestureStatistics.recentEventLimit { stats.recordDetection("warm") }
        measure(metrics: [XCTClockMetric(), XCTCPUMetric(), XCTMemoryMetric()]) {
            for index in 0..<10_000 { stats.recordDetection("burst \(index % 7)") }
        }
    }

    // MARK: D1 — a run belongs to its automation

    func testRunsAreAttributedByTriggerAndSharedOldRecordsShowTheInput() {
        let input = TriggerInput.keyboardShortcut(KeyboardShortcut(keyCode: 17, modifiers: .option))
        let first = Trigger(name: "Open Notes", input: input), second = Trigger(name: "Open Mail", input: input)
        let solo = Trigger(name: "Solo", input: .keyboardShortcut(KeyboardShortcut(keyCode: 18, modifiers: .option)))
        let triggers = [first, second, solo]
        let byID = Dictionary(uniqueKeysWithValues: triggers.map { ($0.id, $0) })
        let byInput = Dictionary(grouping: triggers, by: \.input.displayName)
        let now = Date()
        let named = GestureEvent(gesture: input.displayName, timestamp: now, fired: true, triggerID: second.id)
        let shared = GestureEvent(gesture: input.displayName, timestamp: now, fired: true)
        let legacySolo = GestureEvent(gesture: solo.input.displayName, timestamp: now, fired: true)
        let deleted = GestureEvent(gesture: "Gone", timestamp: now, fired: true, triggerID: UUID())

        XCTAssertEqual(WorkspaceRunAttribution.resolve(named, byID: byID, byInput: byInput).trigger?.id, second.id)
        XCTAssertNil(WorkspaceRunAttribution.resolve(shared, byID: byID, byInput: byInput).trigger,
                     "an older record on a shared input is no single automation's")
        XCTAssertEqual(WorkspaceRunAttribution.resolve(shared, byID: byID, byInput: byInput).groupKey, "run.input.\(input.displayName)")
        XCTAssertEqual(WorkspaceRunAttribution.resolve(legacySolo, byID: byID, byInput: byInput).trigger?.id, solo.id)
        XCTAssertNil(WorkspaceRunAttribution.resolve(deleted, byID: byID, byInput: byInput).trigger)
        XCTAssertEqual(WorkspaceRunAttribution.resolve(deleted, byID: byID, byInput: byInput).groupKey, "run.\(deleted.triggerID!.uuidString)")

        // Two automations with the same name stay two lines; two captures with the same title too.
        func line(_ title: String, _ key: String, _ module: AOMModule = .automation) -> WorkspaceActivity {
            WorkspaceActivity(id: UUID().uuidString, module: module, title: title, date: now, open: {}, groupKey: key)
        }
        let lines = WorkspaceActivity.grouped([line("Ran “Open”", "run.A"), line("Ran “Open”", "run.B"), line("Ran “Open”", "run.B"),
                                               line("Captured Screenshot", "capture.1", .capture), line("Captured Screenshot", "capture.2", .capture)])
        XCTAssertEqual(lines.map(\.count), [1, 2, 1, 1])
    }

    func testAutomationRowsDateTheirOwnRuns() {
        let stats = GestureStatistics(defaults: nil)
        let notes = UUID(), mail = UUID()
        stats.recordDetection("⌥W", triggerID: notes)
        stats.recordFire("⌥W", triggerID: notes)
        XCTAssertNotNil(stats.lastRun(of: notes, input: "⌥W", sharedInput: true))
        XCTAssertNil(stats.lastRun(of: mail, input: "⌥W", sharedInput: true), "a shared input's run is not every automation's")
        XCTAssertNotNil(stats.lastRun(of: mail, input: "⌥W", sharedInput: false), "an unshared input's older runs still count")
        // The trigger survives a save and a reload (encoded only when present).
        let data = try? JSONEncoder().encode(stats.events)
        let decoded = data.flatMap { try? JSONDecoder().decode([GestureEvent].self, from: $0) }
        XCTAssertEqual(decoded?.last?.triggerID, notes)
        let legacy = try? JSONDecoder().decode(GestureEvent.self, from: Data(#"{"gesture":"x","timestamp":0,"fired":true}"#.utf8))
        XCTAssertNotNil(legacy, "records written before 7.37 still read")
        XCTAssertNil(legacy?.triggerID)
    }

    // MARK: C3 — a panel's close ends its own showing

    func testClosingAPanelEndsItsShowingButNotANewerOne() {
        let coordinator = AOMOverlayCoordinator()
        var launcher = AOMOverlayCoordinator.Slot(), shelf = AOMOverlayCoordinator.Slot()
        coordinator.present(.launcher, dismiss: {}) { launcher.hold($0) }
        XCTAssertEqual(coordinator.activeSurface, .launcher)
        launcher.release(in: coordinator) // Esc
        XCTAssertNil(coordinator.activeSurface, "nothing is shown after Esc")
        XCTAssertNil(launcher.presentation)
        launcher.release(in: coordinator) // a second close changes nothing
        XCTAssertNil(coordinator.activeSurface)

        // A's close arrives after B took over: B stays.
        coordinator.present(.launcher, dismiss: {}) { launcher.hold($0) }
        var dismissedShelf = false
        coordinator.present(.clipboardShelf, dismiss: { dismissedShelf = true }) { shelf.hold($0) }
        launcher.release(in: coordinator)
        XCTAssertEqual(coordinator.activeSurface, .clipboardShelf, "a late close of A does not end B")
        // Reopened during its own fade: the same showing, which the fade's end must not drop.
        coordinator.present(.clipboardShelf, dismiss: {}) { shelf.hold($0) }
        XCTAssertEqual(coordinator.activeSurface, .clipboardShelf)
        shelf.release(in: coordinator)
        XCTAssertNil(coordinator.activeSurface)
        XCTAssertFalse(dismissedShelf, "a panel that closed itself is not asked to close again")
        // The next surface does not call the closed panel's dismiss.
        coordinator.present(.dropShelf, dismiss: {}) { _ in }
        XCTAssertFalse(dismissedShelf)
    }

    func testEveryPanelHoldsAndReleasesItsShowing() throws {
        let app = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("AllOfMacOS")
        for path in ["Views/AOMStatusPanelController.swift", "Views/WindowSwitcherOverlay.swift", "Views/AOMLauncherController.swift",
                     "Views/ClipboardPanel.swift", "Views/Files/FilesShelfPanel.swift"] {
            let source = try String(contentsOf: app.appendingPathComponent(path), encoding: .utf8)
            XCTAssertTrue(source.contains("AOMOverlayCoordinator.Slot()"), "\(path) keeps a slot")
            XCTAssertTrue(source.contains("overlay.hold($0)"), "\(path) holds the showing it is handed")
            XCTAssertTrue(source.contains("overlay.release()"), "\(path) releases it when the panel closes")
        }
    }

    // MARK: C1, C2 — orphans stay deleted

    func testDeletedOrphansStayDeleted() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let declarations = ["struct SystemInstrumentHeader", "struct AOMRingGauge", "static let gaugeValue",
                            "struct WorkspaceGridWidthKey", "func loadMemory()", "var saveMessage",
                            "previewRequested", "archive_read_has_encrypted_entries",
                            // Test-only contracts: moved onto the app's path or into the tests.
                            "func restoreSettings(", "func actionTarget<", "func passThrough(",
                            // Capture settings storage nothing on that page reads.
                            "private var ocrKeepsLineBreaks = true"]
        var found: [String] = []
        for folder in ["AllOfMacOS", "AOMCore", "AOMMenuBarNative"] {
            let base = root.appendingPathComponent(folder)
            guard let files = FileManager.default.enumerator(at: base, includingPropertiesForKeys: nil) else { continue }
            for case let file as URL in files where ["swift", "h", "m"].contains(file.pathExtension) {
                let source = try String(contentsOf: file, encoding: .utf8)
                for name in declarations where source.contains(name) { found.append("\(file.lastPathComponent): \(name)") }
            }
        }
        XCTAssertEqual(found, [], "deleted in 7.37 (C1, C2 and the test-only contracts): nothing in the app calls them")
    }

    // MARK: D3 — one appearance item

    func testAppearanceIsOneItemThatAnswersBothRowsSearches() throws {
        let items = SettingsCatalog.items(sheet: .constant(nil))
        XCTAssertEqual(items.filter { $0.id.hasPrefix("appearance") }.map(\.id), ["appearance"], "samples and picker are one item")
        for query in ["견본", "sample", "preview", "dark", "라이트", "theme", "테마", "appearance"] {
            let found = items.filter { SettingsSearch.matches(query: query, title: $0.title, subtitle: $0.subtitle, keywords: $0.keywords) }
            XCTAssertEqual(found.filter { $0.id.hasPrefix("appearance") }.map(\.id), ["appearance"], query)
        }
        let hub = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("AllOfMacOS/Views/SettingsHub.swift"), encoding: .utf8)
        XCTAssertFalse(hub.contains("key: \"AOMAppearance\""), "no second row writes the same key")
    }

    // MARK: D4 — the menu bar map from the keyboard

    func testTheMapCursorWalksTheBarLeftToRight() {
        func icon(_ ordinal: Int, x: CGFloat, _ section: MenuBarSection, locked: String? = nil) -> MenuBarLayoutItem {
            MenuBarLayoutItem(item: AOMMenuShelfItem(pid: 7, ownerBundleID: "com.example.vpn", ownerName: "VPN", title: "VPN",
                                                     axIdentifier: "", ordinal: ordinal, siblings: 4,
                                                     frame: CGRect(x: x, y: 0, width: 24, height: 24), axDescription: "VPN"),
                              section: section, lockedReason: locked)
        }
        let always = icon(0, x: 10, .alwaysHidden), hidden = icon(1, x: 40, .hidden)
        let shownA = icon(2, x: 80, .shown), shownB = icon(3, x: 110, .shown, locked: "macOS keeps it in the menu bar")
        let lanes = MenuBarLayoutPolicy.lanes([shownB, hidden, shownA, always])
        XCTAssertEqual(MenuBarMapCursor.order(lanes).map(\.id), [always.id, hidden.id, shownA.id, shownB.id],
                       "left to right, as in the menu bar")
        // Getting the keyboard: the selected icon, else the bar's right end.
        XCTAssertEqual(MenuBarMapCursor.landing(cursor: nil, selected: nil, in: lanes), shownB.id)
        XCTAssertEqual(MenuBarMapCursor.landing(cursor: nil, selected: hidden.id, in: lanes), hidden.id)
        XCTAssertEqual(MenuBarMapCursor.landing(cursor: "gone", selected: nil, in: lanes), shownB.id)
        // The arrows cross sections and stop at the ends; Home and End jump.
        XCTAssertEqual(MenuBarMapCursor.move(shownA.id, selected: nil, step: .left, in: lanes), hidden.id)
        XCTAssertEqual(MenuBarMapCursor.move(hidden.id, selected: nil, step: .left, in: lanes), always.id)
        XCTAssertEqual(MenuBarMapCursor.move(always.id, selected: nil, step: .left, in: lanes), always.id)
        XCTAssertEqual(MenuBarMapCursor.move(shownB.id, selected: nil, step: .right, in: lanes), shownB.id)
        XCTAssertEqual(MenuBarMapCursor.move(nil, selected: hidden.id, step: .right, in: lanes), hidden.id, "the first step lands")
        XCTAssertEqual(MenuBarMapCursor.move(shownA.id, selected: nil, step: .first, in: lanes), always.id)
        XCTAssertEqual(MenuBarMapCursor.move(always.id, selected: nil, step: .last, in: lanes), shownB.id)
        XCTAssertNil(MenuBarMapCursor.move(nil, selected: nil, step: .right, in: [:]))
        // Two icons with one name differ by section and place; a locked one says so.
        XCTAssertEqual(MenuBarMap.accessibilityName(shownA, in: lanes), "VPN, Shown, 1 of 2")
        XCTAssertEqual(MenuBarMap.accessibilityName(shownB, in: lanes), "VPN, Shown, 2 of 2, locked")
        XCTAssertEqual(MenuBarMap.accessibilityName(hidden, in: lanes), "VPN, Hidden, 1 of 1")
    }

    func testTheMapTakesTheKeyboardAndTheDetailGivesItBack() throws {
        let editor = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("AllOfMacOS/Views/MenuBar/MenuBarLayoutEditor.swift"), encoding: .utf8)
        for needle in [".focusable()", ".focused(focused)", ".onKeyPress(keys: [.leftArrow, .rightArrow, .home, .end])",
                       ".onKeyPress(keys: [.space, .return])", ".onKeyPress(.escape)", ".announcementRequested"] {
            XCTAssertTrue(editor.contains(needle), needle)
        }
        // Moving, renaming or deselecting in the selected item's panel ends back on the map.
        XCTAssertTrue(editor.contains("model.move(entry.id, to: section); returnToMap(entry.id)"))
        XCTAssertTrue(editor.contains("selectedID = nil; returnToMap(entry.id)"))
    }

    // MARK: R1 — the WebP codec and the app's minimum macOS

    func testTheWebPSelfTestRoundTripsSizeAndAlpha() throws {
        try XCTSkipUnless(WebPEncoder.isAvailable, "no libwebp here (tests use Homebrew's copy)")
        let report = WebPEncoder.selfTest()
        XCTAssertEqual(report["success"] as? Bool, true, "\(report)")
        XCTAssertEqual(report["width"] as? Int, 64)
        XCTAssertEqual(report["height"] as? Int, 48)
    }

    func testTheReleaseBuildsTheCodecForTheAppsMinimumMacOS() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let build = try String(contentsOf: root.appendingPathComponent("scripts/build-webp.sh"), encoding: .utf8)
        XCTAssertTrue(build.contains("shasum -a 256 -c"), "the source is checked against its digest")
        XCTAssertTrue(build.contains("-DCMAKE_OSX_DEPLOYMENT_TARGET=\"$target\""))
        let release = try String(contentsOf: root.appendingPathComponent(".github/workflows/release.yml"), encoding: .utf8)
        XCTAssertFalse(release.contains("brew install webp"), "Homebrew's bottle is built for the runner's macOS")
        XCTAssertTrue(release.contains("AOM_WEBP_BUILD_TARGET=$target"), "the release asks for the pinned codec")
        let sign = try String(contentsOf: root.appendingPathComponent("build-and-sign.sh"), encoding: .utf8)
        XCTAssertTrue(sign.contains("bash \"$PWD/scripts/build-webp.sh\""), "7.56: built beside the app's compile")
        XCTAssertTrue(release.contains("Binaries needing a newer macOS than the app's"), "a newer binary fails the release")
        XCTAssertTrue(release.contains("needs: [tests, signed-release, webp-oldest-macos]"), "publishing waits for the oldest macOS")
        // GitHub retired its macOS 14 runners: a job asking for one never starts, and publishing would wait forever.
        for workflow in ["release.yml", "tests.yml"] {
            let text = try String(contentsOf: root.appendingPathComponent(".github/workflows/\(workflow)"), encoding: .utf8)
            let asks = text.split(separator: "\n").filter { $0.contains("runs-on:") && $0.contains("macos-14") }
            XCTAssertEqual(asks, [], "\(workflow) asks for a retired runner")
        }
        let bundle = try String(contentsOf: root.appendingPathComponent("scripts/bundle-webp.sh"), encoding: .utf8)
        XCTAssertTrue(bundle.contains("loads libraries from outside the app"))
    }

    /// 7.37.0 was published with 7.36.0's build number (2026120202): its
    /// version commit raised only CFBundleShortVersionString. A new release
    /// now needs a build above the newest release's; a re-run that finds its
    /// own release only uploads what is missing.
    func testANewReleaseNeedsAHigherBuildThanTheLastOne() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let release = try String(contentsOf: root.appendingPathComponent(".github/workflows/release.yml"), encoding: .utf8)
        let exists = try XCTUnwrap(release.range(of: "if gh release view \"$TAG\""))
        let refusal = try XCTUnwrap(release.range(of: "is not above the latest release's"))
        let create = try XCTUnwrap(release.range(of: "gh release create \"$TAG\""))
        XCTAssertLessThan(exists.lowerBound, refusal.lowerBound, "a re-run of a published build is not refused")
        XCTAssertLessThan(refusal.lowerBound, create.lowerBound, "checked before a release is created")
        XCTAssertTrue(release.contains("[ \"$BUILD\" -le \"$latest_build\" ]"))
    }

    // MARK: D6 — wide snapshots are really wide

    func testA1320PointWindowHasRoomForEveryPane() {
        let page = 1320 - AOMSize.sidebarIdeal - 1
        // Folder Rules: the list (even at its widest), a 420 pt detail and the inspector.
        let rules = AOMWorkbenchArrangement.resolve(
            available: page, listMinimum: CGFloat(AOMSize.moduleListRange.lowerBound), detailMinimum: AOMSize.detailMinimum,
            inspectorMinimum: AOMSize.inspectorWidth.lowerBound, inspectorRequested: true, current: .listDetail,
            list: CGFloat(AOMSize.moduleListRange.upperBound))
        XCTAssertEqual(rules, .listDetailInspector)
        // Automation: the list and the steps side by side, the step inspector beside or under them.
        let automation = AOMWorkbenchArrangement.resolve(
            available: page, listMinimum: CGFloat(AOMSize.listColumnRange.lowerBound), detailMinimum: AOMSize.editorMinimum,
            inspectorMinimum: AOMSize.inspectorWidth.lowerBound, inspectorRequested: true, current: .listDetail,
            list: CGFloat(AOMSize.listColumnIdeal))
        XCTAssertNotEqual(automation, .drillIn)
        // 7.36's "1320×860" pictures were 1024×674: that is not the size asked for.
        XCTAssertFalse(AOMPreviewWindowFrame.reached(frame: CGSize(width: 1024, height: 674), requested: CGSize(width: 1320, height: 860)))
        XCTAssertTrue(AOMPreviewWindowFrame.reached(frame: CGSize(width: 1320, height: 860), requested: CGSize(width: 1320, height: 860)))
    }

    func testTheSnapshotMatrixRecordsSizesAndChecksTheWideLayout() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let matrix = try String(contentsOf: root.appendingPathComponent("scripts/ui-snapshot-matrix.sh"), encoding: .utf8)
        XCTAssertTrue(matrix.contains("unverified.txt"), "a smaller window leaves its size unverified")
        XCTAssertTrue(matrix.contains("check_wide \"automation-inspector-${mode}\" \"Automation\" list steps inspector"))
        XCTAssertTrue(matrix.contains("check_wide \"folderrules-inspector-${mode}\" \"Folder Rules\" list detail inspector"))
        let snapshot = try String(contentsOf: root.appendingPathComponent("AllOfMacOS/App/AOMPreviewSnapshot.swift"), encoding: .utf8)
        for key in ["\"requested\"", "\"frame\"", "\"contentLayoutRect\"", "\"backingScaleFactor\"", "\"png\"", "\"reached\""] {
            XCTAssertTrue(snapshot.contains(key), key)
        }
    }

    // MARK: Test-only contracts — on the app's path

    func testTheWeatherCardShowsTheNextHours() throws {
        let card = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("AllOfMacOS/Views/MenuBar/MenuBarWeather+Views.swift"), encoding: .utf8)
        XCTAssertTrue(card.contains("MenuBarWeather.trend(reading)"), "the hours every reading brings are drawn")
    }

    func testCodeHealthFailsWhenItsBuildFails() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let health = try String(contentsOf: root.appendingPathComponent(".github/workflows/code-health.yml"), encoding: .utf8)
        // Both builds end in a pipe to tail; the build's own status decides.
        XCTAssertEqual(health.components(separatedBy: "build=${PIPESTATUS[0]}").count - 1, 2)
        XCTAssertTrue(health.contains("analysis: failed (the build failed"))
    }

    // MARK: F3 — typing never waits for the disk

    func testTypingReadsTheLastSnapshotAndScansOnce() async throws {
        let savedScanner = PaletteApplications.scanner
        defer { PaletteApplications.scanner = savedScanner; PaletteApplications.reset() }
        try await waitUntil("an earlier scan to finish", timeout: 60) { !PaletteApplications.isRefreshing }
        let gate = Gate()
        // 500 apps in vendor folders, and a running app on an external volume.
        let apps = (0..<500).map {
            PaletteApplications.App(name: "App \($0)", url: URL(fileURLWithPath: "/Applications/Vendor \($0 / 50)/App \($0).app"))
        }
        PaletteApplications.scanner = { gate.pass("scan"); return apps }
        PaletteApplications.reset()
        let scansBefore = PaletteApplications.scans
        let running = [URL(fileURLWithPath: "/Volumes/External/Tool.app")]

        // "카카오톡" typed jamo by jamo while the first scan is held: every
        // keystroke answers at once with what runs, and one scan starts.
        gate.hold("scan")
        let start = Date()
        for _ in 0..<12 { XCTAssertEqual(PaletteApplications.listed(running: running).map(\.name), ["Tool"]) }
        XCTAssertLessThan(Date().timeIntervalSince(start), 1, "no keystroke waits for the folders")
        try await waitUntil("the scan to start") { gate.calls.count == 1 }
        gate.release()
        try await waitUntil("the scan to land") { PaletteApplications.scans == scansBefore + 1 && !PaletteApplications.isRefreshing }
        for _ in 0..<12 { _ = PaletteApplications.listed(running: running) }
        XCTAssertEqual(gate.calls, ["scan"], "one scan for the whole word")
        XCTAssertEqual(gate.onMainThread, 0, "the folders are never listed on the main thread")
        let listed = PaletteApplications.listed(running: running)
        XCTAssertEqual(listed.count, 501)
        XCTAssertEqual(listed.last?.name, "Tool", "the running app outside the folders, once")

        // Moved to the Trash: out of the results at once, before the rescan lands.
        gate.hold("scan")
        PaletteApplications.invalidate(removing: apps[0].url)
        XCTAssertFalse(PaletteApplications.listed(running: running).contains { $0.name == "App 0" })
        gate.release()
        try await waitUntil("the rescan to land") { !PaletteApplications.isRefreshing }
    }

    func testTheCompareFigureReadsAsASentence() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let view = try String(contentsOf: root.appendingPathComponent("AllOfMacOS/Views/Files/FileCompareView.swift"), encoding: .utf8)
        let scaffold = try String(contentsOf: root.appendingPathComponent("AllOfMacOS/Views/AOMToolScaffold.swift"), encoding: .utf8)
        // "−1  +2" on screen; VoiceOver reads the result's own sentence.
        XCTAssertTrue(view.contains("focusLabel: model.content == .text ? model.text?.summary : nil"))
        XCTAssertTrue(scaffold.contains(".accessibilityLabel(focusLabel ?? focus)"))
    }

    // MARK: Clipboard's first visit — classified before it (ledger §3)

    /// Once the history has loaded, its newest clips are classified in the
    /// background; a card the main thread classified meanwhile keeps that
    /// verdict, and showing the cards afterwards classifies nothing again.
    func testTheNewestClipsAreClassifiedOffTheMainThread() async throws {
        let intelligence = ClipboardIntelligence.shared
        let original = intelligence.classifier
        defer { intelligence.classifier = original }
        let gate = Gate()
        gate.hold("p737 clip 1")
        defer { gate.release() }
        // The main thread's verdict and the background's differ, to tell whose stayed.
        intelligence.classifier = { entry in
            if Thread.isMainThread { gate.pass("main " + entry.title); return .code }
            gate.pass(entry.title)
            return .other
        }
        let entries = (0..<4).map {
            ClipboardEntry(title: "p737 clip \($0)", items: [[NSPasteboard.PasteboardType.string.rawValue: Data("clip \($0)".utf8)]])
        }
        // Only this test's clips: another store's classifications may pass through too.
        let ours = { gate.calls.filter { $0.contains("p737 clip") } }
        XCTAssertEqual(intelligence.itemClass(entries[0]), .code, "a card shown before the history loaded")

        intelligence.prewarmClasses(entries)
        try await waitUntil("the background reaching clip 1") { ours().contains("p737 clip 1") }
        XCTAssertEqual(intelligence.itemClass(entries[1]), .code, "a card shown while the background holds clip 1")
        gate.release()
        try await waitUntil("the background finishing") { ours().contains("p737 clip 3") }
        try await Task.sleep(nanoseconds: 300_000_000) // its verdicts land on the main actor

        let classified = ours()
        XCTAssertEqual(entries.map { intelligence.itemClass($0) }, [.code, .code, .other, .other],
                       "the main thread's verdicts stay; the background's fill the rest")
        XCTAssertEqual(ours(), classified, "showing the cards classifies nothing again")
        XCTAssertEqual(classified, ["main p737 clip 0", "p737 clip 1", "main p737 clip 1", "p737 clip 2", "p737 clip 3"],
                       "clip 0 was classified already, so the background skipped it; nothing else ran on the main thread")
    }
}
