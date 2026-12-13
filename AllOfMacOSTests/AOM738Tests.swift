import AppKit
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 7.38: the code-and-design review of the 7.38 candidate — what splitting
/// the slowest SwiftUI bodies dropped, Compare's first change, the menu bar
/// sample, guide text contrast, Workspace's resume row, the snapshot frame
/// contract and the signed release's early check.
@MainActor
final class AOM738Tests: XCTestCase {
    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()

    private func source(_ path: String) throws -> String {
        try String(contentsOf: Self.root.appendingPathComponent(path), encoding: .utf8)
    }

    // MARK: Files — one VoiceOver stop per recent file

    func testRecentFileRowsAreOneVoiceOverElementAgain() throws {
        let files = try source("AllOfMacOS/Views/Files/FilesPageSections.swift")
        let row = files.components(separatedBy: "struct FilesRecentRow: View {")[1]
            .components(separatedBy: "private var interactiveRow: some View {")[0]
        let body = row.components(separatedBy: "var body: some View {")[1]
        let combine = try XCTUnwrap(body.range(of: ".accessibilityElement(children: .combine)"),
                                    "the row's name, detail and thumbnail are one element (lost when the body was split)")
        let label = try XCTUnwrap(body.range(of: ".accessibilityLabel(file.name)"))
        XCTAssertLessThan(combine.lowerBound, label.lowerBound, "the element first, then its label and actions")
        for action in ["Open", "Quick Look", "Show in Finder", "Move to Trash"] {
            XCTAssertTrue(body.contains("accessibilityAction(named: \"\(action)\""), action)
        }
    }

    // MARK: Compare Files — open at the first change, once per result

    func testCompareOpensAFewLinesAboveTheFirstChangeOncePerResult() throws {
        // The snapshot's sample: line 40 changed, 80–82 removed, a line added after 120.
        let old = (1...160).map { "let value = \($0)" }
        var new = old
        new[39] = "let value = 40 // changed"
        new.removeSubrange(79...81)
        new.insert("let added = true", at: 117)
        let lines = try XCTUnwrap(TextDiff.diff(old, new))
        let result = FileCompareModel.textResult(lines)
        XCTAssertEqual(result.firstChange, 39, "line 40 is the first change")
        XCTAssertEqual(FileCompareModel.scrollTarget(firstChange: 39), 36, "it opens with three lines above it")
        XCTAssertEqual(FileCompareModel.scrollTarget(firstChange: 1), 0)
        let view = try source("AllOfMacOS/Views/Files/FileCompareView.swift")
        XCTAssertTrue(view.contains(".task(id: model.generation) { await scrollToFirstChange(proxy) }"))
        XCTAssertFalse(view.contains("DispatchQueue.main.async { proxy.scrollTo"),
                       "a scroll asked for before the list has rows is dropped")
        XCTAssertTrue(view.contains("guard scrolledGeneration != generation"), "once per result: a list you scrolled stays")
        XCTAssertTrue(view.contains("AOMPreviewLayoutReport.note(\"Compare\""), "the snapshot check reads where it opened")
    }

    // MARK: Menu Bar — the sample stays the sample

    func testTheMenuBarSampleIsNineSixThreeAndNothingIsReading() {
        let model = MenuBarLayoutModel.shared
        model.loadSample()
        let lanes = model.lanes
        XCTAssertEqual([lanes[.shown]?.count, lanes[.hidden]?.count, lanes[.alwaysHidden]?.count], [9, 6, 3])
        XCTAssertFalse(model.busy, "a read still running is dropped, so nothing is busy")
        XCTAssertTrue(model.isSample)
        // Outside an isolated preview the sample flag means nothing.
        XCTAssertFalse(MenuBarLayoutModel.showsSample)
        let before = model.items.map(\.id)
        model.refresh()
        XCTAssertEqual(model.items.map(\.id), before, "a refresh never replaces the sample")
    }

    func testAReadTheSampleReplacedChangesNothingWhenItFinishes() throws {
        let layout = try source("AllOfMacOS/Services/MenuBar/MenuBarLayout.swift")
        let sample = layout.components(separatedBy: "func loadSample() {")[1].components(separatedBy: "let entries")[0]
        XCTAssertTrue(sample.contains("generation &+= 1"), "the sample starts a generation of its own")
        XCTAssertTrue(layout.contains("guard !isSample, !busy, !Self.showsSample else { return }"),
                      "a preview showing the sample never reads the real menu bar")
        XCTAssertFalse(layout.contains("done(); return"), "every completion says whether it is the current read")
        XCTAssertTrue(layout.contains("guard current else { return }"))
    }

    // MARK: Guide text — 4.5:1

    private func luminance(_ color: NSColor) -> Double {
        let rgb = color.usingColorSpace(.sRGB) ?? color
        func channel(_ value: CGFloat) -> Double {
            let v = Double(value)
            return v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(rgb.redComponent) + 0.7152 * channel(rgb.greenComponent) + 0.0722 * channel(rgb.blueComponent)
    }

    private func contrast(_ a: NSColor, _ b: NSColor) -> Double {
        let (x, y) = (luminance(a), luminance(b))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    /// `top` drawn over the opaque `bottom`.
    private func over(_ top: NSColor, _ bottom: NSColor) -> NSColor {
        let t = top.usingColorSpace(.sRGB) ?? top, b = bottom.usingColorSpace(.sRGB) ?? bottom
        let a = t.alphaComponent
        return NSColor(srgbRed: t.redComponent * a + b.redComponent * (1 - a),
                       green: t.greenComponent * a + b.greenComponent * (1 - a),
                       blue: t.blueComponent * a + b.blueComponent * (1 - a), alpha: 1)
    }

    private func resolved(_ color: NSColor, _ appearance: NSAppearance.Name) -> NSColor {
        var out = color
        NSAppearance(named: appearance)?.performAsCurrentDrawingAppearance { out = color.usingColorSpace(.sRGB) ?? color }
        return out
    }

    func testGuideTextHoldsFourAndAHalfToOneOnWellsCardsAndThePage() {
        let looks: [(String, NSAppearance.Name, NSColor, [NSColor])] = [
            ("light", .aqua, AOMGuideInk.light,
             [.white, NSColor(srgbRed: 0.984, green: 0.984, blue: 0.984, alpha: 1), NSColor(srgbRed: 0.950, green: 0.950, blue: 0.950, alpha: 1)]),
            // 7.46: the group (soft fill) and the canvas are the grounds read on.
            ("dark", .darkAqua, AOMGuideInk.dark,
             [NSColor(srgbRed: 0.166, green: 0.166, blue: 0.174, alpha: 1), NSColor(srgbRed: 0.118, green: 0.118, blue: 0.125, alpha: 1)]),
        ]
        for (look, appearance, ink, grounds) in looks {
            let fill = resolved(.tertiarySystemFill, appearance)
            for ground in grounds + grounds.map({ over(fill, $0) }) {
                XCTAssertGreaterThanOrEqual(contrast(over(ink, ground), ground), 4.5, "\(look) guide text on \(ground)")
            }
        }
        XCTAssertGreaterThan(AOMGuideInk.highContrastLight.alphaComponent, AOMGuideInk.light.alphaComponent)
        XCTAssertGreaterThan(AOMGuideInk.highContrastDark.alphaComponent, AOMGuideInk.dark.alphaComponent)
        let editor = try? source("AllOfMacOS/Views/MenuBar/MenuBarLayoutEditor.swift")
        // 7.42 (U-02, U-03): the pane's other captions read in guide ink too,
        // so the two 7.38 sentences are the least, not the count.
        XCTAssertGreaterThanOrEqual((editor?.components(separatedBy: "foregroundStyle(AOMColor.textGuide)").count ?? 0) - 1, 2,
                                    "the lane's condition and its empty-lane hint")
    }

    // MARK: Workspace — no empty activity card beside a long column

    func testWorkspaceRecentActivityIsAsTallAsItsRecords() throws {
        let home = try source("AllOfMacOS/Views/HomeDashboardView.swift")
        XCTAssertTrue(home.contains("AOMSectionCard(\"Recent Activity\", contentPadding: 0"), "no fillsHeight")
        let body = home.components(separatedBy: "var body: some View {")[1]
        let wide = body.components(separatedBy: "} else if usesRail {")[1].components(separatedBy: "} else {")[0]
        let recent = try XCTUnwrap(wide.range(of: "recentActivity(snapshot.recent)"))
        let tools = try XCTUnwrap(wide.range(of: "mainColumn(snapshot)"))
        XCTAssertLessThan(recent.lowerBound, tools.lowerBound, "the next section comes up under the last record")
        let actions = try XCTUnwrap(wide.range(of: "quickActions"))
        let rail = try XCTUnwrap(wide.range(of: "overviewRail(snapshot)"))
        XCTAssertLessThan(actions.lowerBound, rail.lowerBound, "the quick actions head the rail")
        let tiles = home.components(separatedBy: "private var quickActions: some View {")[1]
        // The featured row takes a prefix of each collection. Overflow
        // resumes at those exact offsets and must also put pins first.
        let firstPin = try XCTUnwrap(tiles.range(of: "ForEach(pins.prefix(firstPins))"))
        let firstAction = try XCTUnwrap(tiles.range(of: "ForEach(kinds.prefix(firstKinds))"))
        let more = try XCTUnwrap(tiles.range(of: "if visible > count {"))
        let morePins = try XCTUnwrap(tiles.range(of: "ForEach(pins.dropFirst(firstPins))"))
        let moreActions = try XCTUnwrap(tiles.range(of: "ForEach(kinds.dropFirst(firstKinds))"))
        XCTAssertLessThan(firstPin.lowerBound, firstAction.lowerBound, "your pinned automations first")
        XCTAssertLessThan(firstAction.lowerBound, more.lowerBound)
        XCTAssertLessThan(more.lowerBound, morePins.lowerBound)
        XCTAssertLessThan(morePins.lowerBound, moreActions.lowerBound, "overflow pins precede built-ins too")
    }

    // MARK: Snapshots name the frame they have

    func testSnapshotsNameTheFrameTheyReallyHave() throws {
        let asked = CGSize(width: 980, height: 600)
        XCTAssertFalse(AOMPreviewWindowFrame.reached(frame: CGSize(width: 980, height: 652), requested: asked),
                       "a window held at its minimum is not the size asked for")
        XCTAssertEqual(AOMPreviewWindowFrame.fit(frame: CGSize(width: 980, height: 652), requested: asked), .minimum)
        XCTAssertEqual(AOMPreviewWindowFrame.fit(frame: CGSize(width: 1024, height: 674),
                                                 requested: CGSize(width: 1320, height: 860)), .smaller)
        XCTAssertEqual(AOMPreviewWindowFrame.fit(frame: CGSize(width: 1320, height: 860.2),
                                                 requested: CGSize(width: 1320, height: 860)), .asked)
        let matrix = try source("scripts/ui-snapshot-matrix.sh")
        XCTAssertTrue(matrix.contains("SIZES=\"${3:-980x652 1320x860}\""), "the default asks for frames the window can have")
        XCTAssertTrue(matrix.contains("sizes.txt"), "the size asked is kept beside a renamed picture")
        XCTAssertTrue(matrix.contains("check_compare \"tool-compare-${mode}\""))
        XCTAssertTrue(matrix.contains("check_menubar_sample \"$mode\""))
        let snapshot = try source("AllOfMacOS/App/AOMPreviewSnapshot.swift")
        for key in ["\"contract\": \"frame\"", "\"fit\"", "\"tables\"", "\"menuBarSample\""] {
            XCTAssertTrue(snapshot.contains(key), key)
        }
        let workflow = try source(".github/workflows/ui-snapshots.yml")
        XCTAssertFalse(workflow.contains("980x600"), "a frame below the window's minimum is not asked for")
    }

    // MARK: CI — helper checks gate publishing alongside the signed build

    func testTheSignedReleaseRequiresHelperChecksBeforePublishing() throws {
        let release = try source(".github/workflows/release.yml")
        let check = try XCTUnwrap(release.range(of: "run: bash scripts/typecheck-external-builds.sh"))
        let build = try XCTUnwrap(release.range(of: "  signed-release:"))
        XCTAssertTrue(release.contains("needs: [tests, signed-release, webp-oldest-macos]"))
        XCTAssertLessThan(check.lowerBound, build.lowerBound)
        let kind = try source("scripts/ci-change-kind.sh")
        XCTAssertTrue(kind.contains("scripts/ci-change-kind.sh|scripts/typecheck-external-builds.sh)"),
                      "changing the check alone runs the tests, not a release")
    }

    // MARK: CI — one debug cache per commit, saved by the suite

    func testOnlyTheSuiteSavesTheDebugBuild() throws {
        // The snapshot jobs, a test run and a live check of one commit raced to
        // save one key; a snapshot job's build (no test products) could win it.
        for workflow in ["ui-snapshots", "live-checks"] {
            let text = try source(".github/workflows/\(workflow).yml")
            XCTAssertTrue(text.contains("uses: actions/cache/restore@v4"), workflow)
            XCTAssertFalse(text.contains("uses: actions/cache@v4"), "\(workflow) restores the tests' build and never saves it")
        }
        for workflow in ["tests", "release"] {
            XCTAssertTrue(try source(".github/workflows/\(workflow).yml").contains("uses: actions/cache@v4"), workflow)
        }
        let bench = try source(".github/workflows/perf-bench.yml")
        XCTAssertFalse(bench.contains("uses: actions/cache@v4"))
        let condition = try XCTUnwrap(bench.range(of: "env.CONFIGURATION == 'release' && steps.build-cache.outputs.cache-hit != 'true'"))
        let save = try XCTUnwrap(bench.range(of: "uses: actions/cache/save@v4"))
        XCTAssertLessThan(condition.lowerBound, save.lowerBound, "only an optimised bench build is saved, under its own family")
        let health = try source(".github/workflows/code-health.yml")
        XCTAssertTrue(health.contains("compiler-warnings.txt"), "a clean build counts the compiler's warnings")
    }

    // MARK: Design review — six screens

    func testTheEmptyMapHoldsTheStarterSets() throws {
        let canvas = try source("AllOfMacOS/Views/AOMMonitorCanvas.swift")
        XCTAssertTrue(canvas.contains("starterOffer(in: placed[index].visibleFrame)"),
                      "on the selected display, outside the display's one VoiceOver element")
        XCTAssertTrue(canvas.contains("Menu(\"Add Zones\")"), "a display too small for three buttons offers one menu")
        XCTAssertEqual(SnapZoneStarters.sets, [.essentials, .corners, .complete])
        XCTAssertEqual(AOMMonitorCanvas.ghostZones(.corners).count,
                       CustomSnapZone.Collection.corners.layouts.filter { $0 != .nextDisplay }.count)
    }

    @available(macOS 14.2, *)
    func testAudioStripsNameThePathThatPlays() {
        XCTAssertEqual(AudioChannelStrip.routing(error: nil, soundEnabled: false, status: "Processing audio", outputIsAirPlay: false),
                       "System output")
        XCTAssertEqual(AudioChannelStrip.routing(error: nil, soundEnabled: false, status: "Processing audio", outputIsAirPlay: true),
                       "AirPlay by macOS", "App Audio off: macOS's own AirPlay carries it")
        XCTAssertEqual(AudioChannelStrip.routing(error: nil, soundEnabled: true, status: "Queued stream → HomePod", outputIsAirPlay: true),
                       "Queued stream → HomePod")
        XCTAssertEqual(AudioChannelStrip.routing(error: "Can't reach the output device", soundEnabled: false, status: "",
                                                 outputIsAirPlay: false), "System output")
        XCTAssertEqual(AudioChannelStrip.routing(error: "Can't reach the output device", soundEnabled: true, status: "",
                                                 outputIsAirPlay: false), "Can't reach the output device")
        XCTAssertEqual(AppAudioEngine.airPlayPath(direct: true), "Direct stream → HomePod")
        XCTAssertEqual(AppAudioEngine.airPlayPath(direct: false), "Queued stream → HomePod")
    }

    func testAudioStripsMarkSavedValuesWhileAppAudioIsOff() throws {
        let view = try source("AllOfMacOS/Views/AudioWorkspaceView.swift")
        XCTAssertTrue(view.contains("Text(\"Saved\")"))
        XCTAssertTrue(view.contains("muted || !live ? AOMColor.textTertiary"), "a quiet fader")
        XCTAssertEqual(view.components(separatedBy: "app.isPlaying && service.soundEnabled) && !app.muted").count - 1, 2,
                       "no preview meter on a strip or a row while App Audio is off (nor is there one for real)")
    }

    func testFilesInspectorFoldsWhileNothingIsSelected() throws {
        let page = try source("AllOfMacOS/Views/Files/FilesPage.swift")
        XCTAssertTrue(page.contains("let inspectorURL = showsInspector ? selection?.url : nil"))
        XCTAssertFalse(page.contains("currentSelection"), "the samples no longer pick a favorite for a first visit")
        XCTAssertTrue(page.contains("close: { selection = nil }"), "Close Inspector clears the selection; the toolbar switch stays")
        XCTAssertTrue(page.contains(".onKeyPress(.escape)"))
        XCTAssertNil(FilesPageSamples.preselected, "only the files-inspector picture selects a path")
        XCTAssertTrue(try source("scripts/ui-snapshot-matrix.sh").contains("--aom-preview-files-selection"))
    }

    func testCompactScopeBarsNameEveryChoice() throws {
        let kit = try source("AllOfMacOS/Views/AOMDesignKit.swift")
        let bar = kit.components(separatedBy: "struct AOMScopeBar<ID: Hashable>: View {")[1]
            .components(separatedBy: "private struct AOMScopeChip")[0]
        XCTAssertEqual(bar.components(separatedBy: "namesMenu\n").count - 1, 2, "after the glyph row and after the scrolling row")
        XCTAssertTrue(bar.contains("Picker(accessibilityLabel, selection: $selection)"))
    }

    func testActivityToolbarHoldsOnlyItsTwoChoices() throws {
        let view = try source("AllOfMacOS/Views/StatisticsView.swift")
        let toolbar = view.components(separatedBy: ".aomPageToolbar {")[1].components(separatedBy: ".confirmationDialog(")[0]
        XCTAssertTrue(toolbar.contains("Picker(\"Show\""))
        XCTAssertTrue(toolbar.contains("Picker(\"Period\""))
        XCTAssertFalse(toolbar.contains("Button"), "Reset Statistics is under Totals")
        XCTAssertTrue(view.contains("Button(\"Reset Statistics…\") { confirmingReset = true }"))
    }

    func testTextActionsDimsTheRowsNotTheirExplanation() throws {
        let details = try source("AllOfMacOS/Views/TextActions/TextActionsDetails.swift")
        let section = details.components(separatedBy: "AOMSection(\"Show the Bar When\"")[1]
            .components(separatedBy: "AOMSection(\"Timing and Position\")")[0]
        XCTAssertTrue(section.contains("footer: settings.isOn ? nil :"))
        XCTAssertTrue(section.contains("                }\n                .aomDependentRows(enabled: settings.isOn)\n            }"),
                      "inside the section, so the title and the footer keep full contrast")
    }

    // MARK: AOMCore — the mixer's gain ramp across the module boundary

    func testTheGainRampReachesItsTargetIn240EvenSteps() {
        var ramp = AudioGainRamp(0)
        ramp.setTarget(1)
        var previous: Float = 0
        for step in 1...240 {
            let value = ramp.next()
            XCTAssertEqual(value - previous, 1 / 240, accuracy: 1e-5, "step \(step)")
            previous = value
        }
        XCTAssertEqual(ramp.current, 1, accuracy: 1e-5)
        XCTAssertEqual(ramp.next(), ramp.current, "holds once it arrives")
        ramp.setTarget(1)
        XCTAssertEqual(ramp.next(), ramp.current, "the same target starts no ramp")
    }

    func testTheMixersRampStaysInlinedFromAOMCore() throws {
        // The app's mixer calls next() three times a frame on the render
        // thread; across a module boundary only @inlinable code is inlined.
        let ramp = try source("AOMCore/Services/AppAudioEngine/AudioGainRamp.swift")
        XCTAssertTrue(ramp.contains("@inlinable\n    public mutating func next() -> Float {"))
        XCTAssertTrue(try source("AllOfMacOS/Services/AppAudioEngine/Mixer.swift").contains("let gain = box.gainRamp.next()"))
    }
}
