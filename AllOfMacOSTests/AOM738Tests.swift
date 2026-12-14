import AppKit
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 7.38: the code-and-design review of the 7.38 candidate — what splitting
/// the slowest SwiftUI bodies dropped, Compare's first change, the menu bar
/// sample, guide text contrast, Workspace's resume row, the snapshot frame
/// contract and the signed release's early check.
@MainActor
final class AOM738Tests: XCTestCase, AOMSourceReading {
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

    // MARK: CI — one debug cache per commit, saved by the suite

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

    func testFilesInspectorFoldsWhileNothingIsSelected() throws {
        let page = try source("AllOfMacOS/Views/Files/FilesPage.swift")
        XCTAssertTrue(page.contains("let inspectorURL = showsInspector ? selection?.url : nil"))
        XCTAssertFalse(page.contains("currentSelection"), "the samples no longer pick a favorite for a first visit")
        XCTAssertTrue(page.contains("close: { selection = nil }"), "Close Inspector clears the selection; the toolbar switch stays")
        XCTAssertTrue(page.contains(".onKeyPress(.escape)"))
        XCTAssertNil(FilesPageSamples.preselected, "only the files-inspector picture selects a path")
        XCTAssertTrue(try source("scripts/ui-snapshot-matrix.sh").contains("--aom-preview-files-selection"))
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

}
