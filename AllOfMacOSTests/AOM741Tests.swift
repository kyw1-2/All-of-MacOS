import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 7.41: the 7.40.2 UI/UX and accessibility review's first fixes (one
/// capture under the stage and the inspector, captures told apart, Return
/// that never sends a search away, guide text at 4.5:1, the shelf and the
/// apps before their settings, a retry beside "scan incomplete") and a
/// HomePod history that outlives the app.
@MainActor
final class AOM741Tests: XCTestCase {
    private func source(_ path: String) throws -> String {
        try String(contentsOf: AOMSourceTree.repository.appendingPathComponent(path), encoding: .utf8)
    }

    // MARK: Capture (C1, C2)

    func testCapturesOfOneKindAreToldApartByTimeAndSize() {
        let date = Date(timeIntervalSince1970: 1_796_000_000)
        let when = date.formatted(date: .abbreviated, time: .shortened)
        XCTAssertEqual(CaptureHistoryEntry.spokenName(name: "Area", kind: "Area", capturedAt: date, width: 816, height: 1170),
                       "Area capture, \(when), 816 × 1170")
        XCTAssertEqual(CaptureHistoryEntry.spokenName(name: "Safari", kind: "Window", capturedAt: date, width: 1440, height: 900),
                       "Safari, Window, \(when), 1440 × 900")
        XCTAssertEqual(CaptureHistoryEntry.spokenName(name: "Area", kind: "Area", capturedAt: date, width: 0, height: 0),
                       "Area capture, \(when)", "no size before the pixels are known")
        let later = date.addingTimeInterval(60)
        XCTAssertNotEqual(CaptureHistoryEntry.spokenName(name: "Area", kind: "Area", capturedAt: date, width: 816, height: 1170),
                          CaptureHistoryEntry.spokenName(name: "Area", kind: "Area", capturedAt: later, width: 816, height: 1170))
    }

    func testStageFilmstripAndInspectorShowOneCapture() throws {
        let capture = try source("AllOfMacOS/Views/CaptureStudioView.swift")
        XCTAssertTrue(capture.contains("studioView && !history.entries.isEmpty ? stageEntry : selectedEntry"))
        let inspector = capture.components(separatedBy: "private var captureInspector: some View {")[1]
            .components(separatedBy: "// MARK: - Library")[0]
        XCTAssertTrue(inspector.contains("if let entry = currentEntry {"), "the inspector reads what the stage shows")
        XCTAssertFalse(inspector.contains("if let entry = selectedEntry {"))
        XCTAssertTrue(capture.contains(".task(id: currentEntry?.fileURL)"))
        XCTAssertTrue(capture.contains("let currentID = currentEntry?.id"), "the keys act on the shown capture")
        XCTAssertTrue(capture.contains("guard modifiers.isEmpty, !studioView, selectedEntryID != nil else { return .ignored }"))
        let strip = capture.components(separatedBy: "private struct CaptureFilmstrip")[1]
            .components(separatedBy: "private struct CaptureStageCanvas")[0]
        XCTAssertTrue(strip.contains(".accessibilityLabel(entry.filmstripName)") &&
                      strip.contains(#".accessibilityValue("\(position) of \(entries.count)")"#),
                      "the frame’s name includes seconds; position distinguishes even same-second captures")
        XCTAssertFalse(strip.contains(".accessibilityLabel(entry.displayName)"), "13 frames were 13 “Area” buttons")
    }

    // MARK: Launcher (L1)

    func testNoMatchLeavesReturnOnThisMacAndTheAILast() {
        func item(_ id: String) -> QuickCommandPalette.PaletteItem {
            var item = QuickCommandPalette.PaletteItem(id: id, title: id, subtitle: "", icon: "x", section: .fallback,
                                                       primary: .init(title: "Run") {})
            item.placement = .fallback
            return item
        }
        let built = ["fallback.ai", "fallback.g", "fallback.n", "files.search"].map(item)
        XCTAssertEqual(QuickCommandPalette.fallbackOrder(built).map(\.id),
                       ["files.search", "fallback.g", "fallback.n", "fallback.ai"])
        XCTAssertEqual(QuickCommandPalette.fallbackOrder([item("fallback.ai")]).map(\.id), ["fallback.ai"])
        XCTAssertEqual(QuickCommandPalette.fallbackHeader(leadsResults: true, standard: "Search With"), "No Matches on This Mac")
        XCTAssertEqual(QuickCommandPalette.fallbackHeader(leadsResults: false, standard: "Search With"), "Search With")
        // Ranked rows come before the fallbacks, which keep this order.
        let ranked = QuickCommandPalette.PaletteItem(id: "app.zz", title: "zzqv91742 App", subtitle: "", icon: "x",
                                                     section: .applications, primary: .init(title: "Open") {})
        let results = QuickCommandPalette.PaletteSearch.results(for: [ranked] + QuickCommandPalette.fallbackOrder(built),
                                                                query: "zzqv91742")
        XCTAssertEqual(results.first?.id, "app.zz")
        let none = QuickCommandPalette.PaletteSearch.results(for: QuickCommandPalette.fallbackOrder(built), query: "zzqv91742")
        XCTAssertEqual(none.first?.id, "files.search", "Return searches this Mac; it never asks the AI")
    }

    func testTheAIRowNamesWhereTheTextGoes() throws {
        let search = try source("AllOfMacOS/Views/Launcher/QuickCommandPalette+Search.swift")
        XCTAssertTrue(search.contains("PaletteAction(title: \"Ask \\(ai.model.title)\""))
        XCTAssertTrue(search.contains("return Self.fallbackOrder(items)"))
    }

    // MARK: Guide text and hit areas

    func testStateSentencesAndRowDetailsUseGuideInk() throws {
        let components = try source("AllOfMacOS/Views/AOMComponents.swift")
        let header = components.components(separatedBy: "struct AOMPageHeader")[1].components(separatedBy: "// MARK: - Section")[0]
        // 7.46: the tool variant has no subtitle line (it sits behind ⓘ), so the
        // Workspace header and the compact sub-header keep the two.
        XCTAssertEqual(header.components(separatedBy: "Text(subtitle).font(AOMFont.callout).foregroundStyle(AOMColor.textGuide)").count - 1, 2)
        XCTAssertFalse(header.contains("Text(subtitle).font(AOMFont.callout).foregroundStyle(AOMColor.textSecondary)"))
        let row = components.components(separatedBy: "struct AOMSettingRow")[1].components(separatedBy: "enum AOMSettingRowText")[0]
        XCTAssertTrue(row.contains(".foregroundStyle(AOMColor.textGuide)\n                        .lineLimit(AOMSettingRowText.detailLines)"))
        let stage = try source("AllOfMacOS/Views/Focus/FocusStage.swift")
        XCTAssertTrue(stage.contains("Text(FocusSessionHeader.idleDetail(plan: plan))\n                    .font(AOMFont.callout).foregroundStyle(AOMColor.textGuide)"))
    }

    func testHelpAndPanelButtonsClickAcrossTheirFrame() throws {
        let components = try source("AllOfMacOS/Views/AOMComponents.swift")
        let info = components.components(separatedBy: "struct AOMInfoButton")[1].components(separatedBy: "// MARK: - Status pill")[0]
        XCTAssertTrue(info.contains(".frame(width: AOMIcon.hitArea, height: AOMIcon.hitArea)"))
        XCTAssertGreaterThanOrEqual(AOMIcon.hitArea, 20, "the HIG's smallest macOS control")
        let panel = try source("AllOfMacOS/Views/MenuBar/AOMMenuBarCraftPanel.swift")
        let squashed = panel.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        XCTAssertTrue(squashed.contains("Button(action: sound.onToggleMute) {"), "the mute button")
        XCTAssertTrue(squashed.contains(".frame(width: AOMIcon.hitArea, height: AOMIcon.hitArea) .contentShape(Rectangle())"))
        // 7.54: Arrange and Set Up are round header buttons, the whole circle the target.
        let menu = panel.components(separatedBy: "Button(\"Settings…\", action: onOpenSettings)").last ?? ""
        let label = menu.components(separatedBy: ".menuStyle(").first ?? ""
        XCTAssertTrue(label.contains("headerButton(\"gearshape\")"))
        XCTAssertTrue(squashed.contains(".frame(width: AOMMenuBarPanelStyle.headerButton, height: AOMMenuBarPanelStyle.headerButton) .background(AOMMenuBarPanelStyle.controlFill, in: Circle()) .contentShape(Circle())"))
        XCTAssertGreaterThanOrEqual(AOMMenuBarPanelStyle.headerButton, AOMIcon.hitArea)
    }

    // MARK: Menu Bar (M1)

    func testReadIconsAgainSitsBesideTheSentenceThatAsksForIt() throws {
        XCTAssertTrue(MenuBarReadAgain.shows(hidingOn: true, isSample: false, canRead: true, onMap: false, lastScanComplete: true),
                      "General and the other panes have no Refresh of their own")
        XCTAssertTrue(MenuBarReadAgain.shows(hidingOn: true, isSample: false, canRead: true, onMap: true, lastScanComplete: false))
        XCTAssertFalse(MenuBarReadAgain.shows(hidingOn: true, isSample: false, canRead: true, onMap: true, lastScanComplete: true),
                       "the map keeps its own Refresh")
        XCTAssertFalse(MenuBarReadAgain.shows(hidingOn: false, isSample: false, canRead: true, onMap: false, lastScanComplete: false))
        XCTAssertFalse(MenuBarReadAgain.shows(hidingOn: true, isSample: false, canRead: false, onMap: false, lastScanComplete: false),
                       "without Accessibility the page asks for that instead")
        XCTAssertFalse(MenuBarReadAgain.shows(hidingOn: true, isSample: true, canRead: true, onMap: false, lastScanComplete: false))
        let page = try source("AllOfMacOS/Views/MenuBar/MenuBarControlPage.swift")
        XCTAssertTrue(page.contains("if showsReadAgain { readAgainButton }"))
        XCTAssertTrue(page.contains("Read Icons Again retries the scan."))
        XCTAssertFalse(page.contains("checks every item."))
        XCTAssertFalse(page.contains("Refresh to check every item"))
    }

    // MARK: Files (F1) and Audio (A1)

    func testTheShelfComesBeforeHowItOpens() throws {
        let sections = try source("AllOfMacOS/Views/Files/FilesPageSections.swift")
        let body = sections.components(separatedBy: "struct FilesShelfSection")[1].components(separatedBy: "private var settingsCard")[0]
        let items = try XCTUnwrap(body.range(of: "itemsCard"))
        let settings = try XCTUnwrap(body.range(of: "settingsCard"))
        XCTAssertLessThan(items.lowerBound, settings.lowerBound)
        XCTAssertTrue(sections.contains("@AppStorage(\"AOMFilesShelfOpeningShown\") private var openingShown = false"),
                      "the ways to open it start folded")
        XCTAssertEqual(FilesShelfSection.openingSummary(shake: true, shift: true, edge: false, shortcut: "⌥⌘D"),
                       "Shake, ⇧ while dragging, ⌥⌘D")
        XCTAssertEqual(FilesShelfSection.openingSummary(shake: false, shift: false, edge: true, shortcut: nil), "screen edge")
        XCTAssertEqual(FilesShelfSection.openingSummary(shake: false, shift: false, edge: false, shortcut: ""),
                       "Only from Show Drop Shelf")
    }

    func testAudioDevicesOpenUnderTheApps() throws {
        let audio = try source("AllOfMacOS/Views/AudioWorkspaceView.swift")
        XCTAssertTrue(audio.contains(".id(Self.devicesAnchor)"))
        XCTAssertTrue(audio.contains("scroller.scrollTo(Self.devicesAnchor, anchor: .top)"), "Devices goes to what it opened")
    }

    // MARK: HomePod history

    private func record(_ kind: AudioHistoryRecord.Kind, _ seconds: TimeInterval, receiver: String = "rx-1",
                        lost: Double? = nil, pressure: Bool? = nil, version: String = "7.41.0") -> AudioHistoryRecord {
        AudioHistoryRecord(kind: kind, time: Date(timeIntervalSince1970: seconds), receiver: receiver, version: version,
                           detail: "", lostMS: lost, gaps: lost == nil ? nil : 1, memoryPressure: pressure)
    }

    func testHistoryKeepsFourteenDaysWithoutDuplicates() {
        let now = Date(timeIntervalSince1970: 2_000_000)
        let old = record(.overload, 2_000_000 - 15 * 86_400)
        let a = record(.incident, 1_990_000.1234, lost: 2.5)
        var grown = a
        grown.lostMS = 7.5
        let merged = AudioIncidentHistory.merged([old, a], adding: [grown, record(.overload, 1_995_000)], now: now)
        XCTAssertEqual(merged.count, 2, "past the retention goes; the same incident is one record")
        XCTAssertEqual(merged.first?.lostMS, 7.5, "a grown incident replaces its first reading")
        XCTAssertEqual(merged.map(\.kind), [.incident, .overload], "oldest first")
        let many = (0..<10).map { record(.overload, 1_999_000 + Double($0)) }
        XCTAssertEqual(AudioIncidentHistory.merged([], adding: many, now: now, limit: 4).map(\.time.timeIntervalSince1970),
                       [1_999_006, 1_999_007, 1_999_008, 1_999_009], "the newest stay")
    }

    func testRecordsReadBackKeepTheirKeys() throws {
        let original = record(.incident, 1_796_820_201.5870461, lost: 57.08, pressure: true)
        let data = try AudioIncidentHistory.encoder.encode([original])
        let decoded = try AudioIncidentHistory.decoder.decode([AudioHistoryRecord].self, from: data)
        XCTAssertEqual(decoded.first?.key, original.key, "milliseconds survive the file")
        XCTAssertEqual(AudioIncidentHistory.merged(decoded, adding: [original], now: original.time).count, 1)
    }

    func testAMarkerFromAnotherRunIsARunThatEndedWhileStreaming() throws {
        let started = Date(timeIntervalSince1970: 1_796_700_000)
        let marker = AudioStreamMarker(pid: 4208, version: "7.40.1", started: started, receivers: ["rx-d2f2da87"])
        XCTAssertNil(AudioIncidentHistory.endedWhileStreaming(nil, currentPID: 36104, now: started))
        XCTAssertNil(AudioIncidentHistory.endedWhileStreaming(marker, currentPID: 4208, now: started), "this run's own marker")
        let ended = try XCTUnwrap(AudioIncidentHistory.endedWhileStreaming(marker, currentPID: 36104, now: started.addingTimeInterval(3_600)))
        XCTAssertEqual(ended.kind, .endedWhileStreaming)
        XCTAssertEqual(ended.version, "7.40.1")
        XCTAssertEqual(ended.receiver, "rx-d2f2da87")
        XCTAssertTrue(ended.detail.contains("60 min after the stream began"), ended.detail)
    }

    func testTheCheckSummarisesTheLastFourteenDays() {
        let now = Date(timeIntervalSince1970: 2_000_000)
        XCTAssertNil(AudioIncidentHistory.summary([], now: now))
        XCTAssertNil(AudioIncidentHistory.summary([record(.proposal, 1_999_000)], now: now), "a proposal alone says nothing new")
        let records = [record(.overload, 1_999_000, pressure: true), record(.overload, 1_999_100, pressure: false),
                       record(.incident, 1_999_200, lost: 57.08)]
        XCTAssertEqual(AudioIncidentHistory.summary(records, now: now),
                       "In the last 14 days: 2 missed deadlines (1 while memory was short); 1 dropout (57 ms of audio); "
                       + "no interrupted stream was recorded.")
        let ended = record(.endedWhileStreaming, 1_999_300, version: "7.40.1")
        let text = AudioIncidentHistory.summary([ended], now: now) ?? ""
        let when = ended.time.formatted(date: .abbreviated, time: .shortened)
        XCTAssertEqual(text, "In the last 14 days: AOM ended while streaming once. "
                       + "Last stream started \(when) with AOM 7.40.1 (end time unknown).")
    }

    func testAStreamLeavesAMarkerUntilItStopsAndAQuitIsClean() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("AOM741History-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let marker = directory.appendingPathComponent(AudioIncidentHistory.markerName)
        let history = AudioIncidentHistory(directory: directory, version: "7.41.0")
        history.streamStarted(session: 1, receiver: "rx-a")
        history.streamStarted(session: 2, receiver: "rx-a")
        _ = history.snapshot()
        XCTAssertTrue(FileManager.default.fileExists(atPath: marker.path), "written while a stream plays")
        history.streamStopped(session: 1)
        _ = history.snapshot()
        XCTAssertTrue(FileManager.default.fileExists(atPath: marker.path), "one stream still plays")
        history.streamStopped(session: 2)
        _ = history.snapshot()
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path))
        history.streamStarted(session: 3, receiver: "rx-b")
        history.closeCleanly()
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path), "a quit is clean")

        // A marker another process left becomes one record at the next start.
        let left = AudioStreamMarker(pid: getpid() &+ 1, version: "7.40.1", started: Date(), receivers: ["rx-a"])
        try AudioIncidentHistory.encoder.encode(left).write(to: marker)
        let next = AudioIncidentHistory(directory: directory, version: "7.41.0")
        next.start(log: AudioEventLog(polls: false))
        XCTAssertEqual(next.snapshot().map(\.kind), [.endedWhileStreaming])
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path))
        let reread = AudioIncidentHistory(directory: directory, version: "7.41.0")
        XCTAssertEqual(reread.snapshot().map(\.version), ["7.40.1"], "kept on disk")
    }
}
