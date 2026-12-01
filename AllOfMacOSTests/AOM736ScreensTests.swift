import AppKit
import SwiftUI
import XCTest
@testable import AllOfMacOS

/// 7.36: the screens of docs/AOM-7.33-Redesign-Spec-KO.md §14–§16 and the
/// Codex 7.35 screen items (Capture, Workspace, Clipboard, Audio) plus
/// UX-10, UX-11 and UX-12 of the 7.34 report.
@MainActor
final class AOM736ScreensTests: XCTestCase {
    private static let app = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("AllOfMacOS")

    /// Every app source with line comments removed, keyed by path.
    private func sources(under folder: String = "") throws -> [(String, String)] {
        let root = folder.isEmpty ? Self.app : Self.app.appendingPathComponent(folder)
        let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" } ?? []
        XCTAssertGreaterThan(files.count, 50)
        return try files.map { url in
            let text = try String(contentsOf: url, encoding: .utf8).components(separatedBy: .newlines).map { line in
                line.range(of: "//").map { String(line[..<$0.lowerBound]) } ?? line
            }.joined(separator: "\n")
            return (url.lastPathComponent, text)
        }
    }

    // MARK: §14 Settings

    func testGeneralOpensOnTheAppearanceSamples() {
        let general = SettingsCatalog.items(sheet: .constant(nil)).filter { $0.category == .general }
        XCTAssertEqual(general.first?.id, "appearanceSample")
        XCTAssertEqual(general.prefix(5).map(\.id), ["appearanceSample", "appearance", "translucentWindow", "translucentLevel", "accentColor"])
        XCTAssertTrue(general.prefix(5).allSatisfy { $0.group == "Appearance" })
    }

    func testTheSamplesSayTheGlassTheWindowHas() {
        XCTAssertEqual(AppearanceSampleRow.glassNote(userOn: true, level: .clear, reduceTransparency: false, increaseContrast: false),
                       "Clear glass over the desktop")
        XCTAssertEqual(AppearanceSampleRow.glassNote(userOn: true, level: .clear, reduceTransparency: true, increaseContrast: false),
                       "Solid while Reduce Transparency is on")
        XCTAssertEqual(AppearanceSampleRow.glassNote(userOn: true, level: .subtle, reduceTransparency: false, increaseContrast: true),
                       "Solid while Increase Contrast is on")
        XCTAssertEqual(AppearanceSampleRow.glassNote(userOn: false, level: .subtle, reduceTransparency: false, increaseContrast: false),
                       "Solid window")
        XCTAssertEqual(AppearanceSampleRow.summary(appearance: "dark", userOn: true, level: .balanced, forcedSolid: false, accent: "Blue"),
                       "Dark, balanced glass, blue highlight")
        XCTAssertEqual(AppearanceSampleRow.summary(appearance: "light", userOn: true, level: .balanced, forcedSolid: true, accent: "Pink"),
                       "Light, solid window, pink highlight")
        // The samples draw the window's own policy: solid under the accessibility settings.
        XCTAssertEqual(AOMTranslucency.pageAlpha(enabled: true, reduceTransparency: false, increaseContrast: true, dark: false, level: .clear), 1)
    }

    func testSearchResultsNameTheirWayThere() {
        XCTAssertEqual(SettingsSearchPath.title(.general, group: "Appearance"), "General › Appearance")
        XCTAssertEqual(SettingsSearchPath.title(.capture, group: nil), "Capture")
        XCTAssertEqual(SettingsSearchPath.title(.capture, group: ""), "Capture")
    }

    // MARK: §15 Launcher

    func testTheEmptyLauncherIsSmallAndTypingOpensIt() {
        XCTAssertEqual(QuickCommandPalette.shownHeight(full: 500, compact: true, rowHeight: 44), 380)
        XCTAssertEqual(QuickCommandPalette.shownHeight(full: 500, compact: false, rowHeight: 44), 500)
        XCTAssertEqual(QuickCommandPalette.shownHeight(full: 300, compact: true, rowHeight: 44), 300, "never taller than the panel")
        XCTAssertLessThan(QuickCommandPalette.shownHeight(full: 500, compact: true, rowHeight: 36),
                          QuickCommandPalette.shownHeight(full: 500, compact: true, rowHeight: 52))
    }

    func testTheFooterSaysTheVerbAndItsTarget() {
        func subject(_ verb: String, _ target: String) -> [String] {
            let pair = QuickCommandPalette.footerSubject(verb: verb, target: target)
            return [pair.verb, pair.target]
        }
        XCTAssertEqual(subject("Open", "Safari"), ["Open", "Safari"])
        XCTAssertEqual(subject("Quit", "Quit Safari"), ["Quit Safari", ""])
        XCTAssertEqual(subject("Rename…", "notes.txt"), ["Rename", "notes.txt"])
        XCTAssertEqual(subject("Open Settings", "Settings"), ["Open Settings", ""])
        XCTAssertEqual(subject("", "Safari"), ["Safari", ""])
        XCTAssertEqual(subject("Paste", "first line\nsecond line"), ["Paste", "first line"])
    }

    func testTheEmptyLauncherLeadsWithRecentRows() {
        let order = QuickCommandPalette.Section.emptyOrder
        XCTAssertEqual(Array(order.prefix(5)), [.recent, .events, .clipboard, .captures, .recentFiles])
        XCTAssertEqual(Set(order), Set(QuickCommandPalette.Section.allCases))
        XCTAssertEqual(order.count, QuickCommandPalette.Section.allCases.count)
        let command = QuickCommandPalette.PaletteItem(id: "cmd", title: "Capture Area", subtitle: "", icon: "camera",
                                                      section: .commands, primary: .init(title: "Run") {})
        let file = QuickCommandPalette.PaletteItem(id: "files.recent.a", title: "a.pdf", subtitle: "", icon: "doc",
                                                   section: .recentFiles, primary: .init(title: "Open") {})
        XCTAssertEqual(QuickCommandPalette.PaletteSearch.results(for: [command, file], query: "").map(\.id), ["files.recent.a", "cmd"])
    }

    func testAnEventShowsOnlyWhenItIsAboutToStart() {
        let calendar = Calendar(identifier: .gregorian)
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: 10))!
        func event(_ id: String, start minutes: Double, length: Double = 30, allDay: Bool = false) -> PaletteSchedule.Event {
            PaletteSchedule.Event(id: id, title: id, start: now.addingTimeInterval(minutes * 60),
                                  end: now.addingTimeInterval((minutes + length) * 60), isAllDay: allDay,
                                  calendar: "Work", location: nil, meetingLink: nil)
        }
        let events = [event("on now", start: -10), event("soon", start: 30), event("later", start: 120),
                      event("all day", start: -600, length: 1440, allDay: true), event("also soon", start: 50)]
        XCTAssertEqual(QuickCommandPalette.upNext(events, now: now, calendar: calendar).map(\.id), ["on now", "soon"])
        XCTAssertEqual(QuickCommandPalette.upNext([event("later", start: 120)], now: now, calendar: calendar).count, 0,
                       "My Schedule keeps the rest")
    }

    func testTheSummaryListsTheKeysLast() {
        let fields = QuickCommandPalette.summaryFields(kind: "Applications", about: "/Applications", primary: "Open",
                                                      secondary: "Show in Finder", keys: "⌥⌘S")
        XCTAssertEqual(fields.map(\.0), ["Kind", "About", "Return", "⌘ Return", "Shortcut"])
        XCTAssertEqual(QuickCommandPalette.summaryFields(kind: "Commands", about: "", primary: "Run", secondary: nil, keys: nil).map(\.0),
                       ["Kind", "Return"])
    }

    func testReturnWhileComposingOnlyCommits() throws {
        let presentation = try String(contentsOf: Self.app.appendingPathComponent("Views/Launcher/QuickCommandPalette+Presentation.swift"),
                                      encoding: .utf8)
        let returnHandler = try XCTUnwrap(presentation.components(separatedBy: ".onKeyPress(.return, phases: .down)").last)
        let guardLine = try XCTUnwrap(returnHandler.range(of: "hasMarkedText() == true { return .ignored }"))
        let killProcess = try XCTUnwrap(returnHandler.range(of: "navigation.current == .killProcess"))
        XCTAssertLessThan(guardLine.lowerBound, killProcess.lowerBound, "the marked-text check comes first, on every screen")
    }

    // MARK: §16 Menu Bar Panel

    func testPanelTilesTellReadyRunningAndPermissionApart() {
        let snap = [AOMPanelTileState.snap(engineOn: true, trusted: false, on: true),
                    AOMPanelTileState.snap(engineOn: false, trusted: true, on: true),
                    AOMPanelTileState.snap(engineOn: true, trusted: true, on: true)]
        XCTAssertEqual(snap, ["Needs Accessibility", "AOM paused", "On"])
        let clip = [AOMPanelTileState.clipboard(on: true, loading: true, locked: false, expiring: 0),
                    AOMPanelTileState.clipboard(on: true, loading: false, locked: false, expiring: 0),
                    AOMPanelTileState.clipboard(on: true, loading: true, locked: true, expiring: 0),
                    AOMPanelTileState.clipboard(on: true, loading: false, locked: false, expiring: 2)]
        XCTAssertEqual(clip, ["Getting ready", "Saving copies", "Locked, allow the key", "2 expire in 1 h"])
        XCTAssertEqual(Set(clip).count, clip.count, "each state in its own words")
    }

    // MARK: Capture (Codex Capture P1)

    func testTheStageZoomsAndPansFromTheKeyboard() {
        XCTAssertEqual(CaptureStageKeys.zoom(for: "=", key: "=", modifiers: [], actualSize: false), true)
        XCTAssertEqual(CaptureStageKeys.zoom(for: "+", key: "+", modifiers: .shift, actualSize: false), true)
        XCTAssertEqual(CaptureStageKeys.zoom(for: "0", key: "0", modifiers: .command, actualSize: false), true)
        XCTAssertEqual(CaptureStageKeys.zoom(for: "-", key: "-", modifiers: [], actualSize: true), false)
        XCTAssertEqual(CaptureStageKeys.zoom(for: "9", key: "9", modifiers: .command, actualSize: true), false)
        XCTAssertEqual(CaptureStageKeys.zoom(for: "", key: .escape, modifiers: [], actualSize: true), false)
        XCTAssertNil(CaptureStageKeys.zoom(for: "", key: .escape, modifiers: [], actualSize: false), "Esc in Fit is left to the page")
        XCTAssertNil(CaptureStageKeys.zoom(for: "0", key: "0", modifiers: [], actualSize: false))
        XCTAssertNil(CaptureStageKeys.zoom(for: "c", key: "c", modifiers: .command, actualSize: true))
        XCTAssertEqual(CaptureStageKeys.pan(for: .rightArrow, modifiers: []), CGSize(width: -64, height: 0))
        XCTAssertEqual(CaptureStageKeys.pan(for: .upArrow, modifiers: .shift), CGSize(width: 0, height: 256))
        XCTAssertNil(CaptureStageKeys.pan(for: .leftArrow, modifiers: .command))
        XCTAssertNil(CaptureStageKeys.pan(for: .return, modifiers: []))
        // The keys' steps stay inside the capture (the canvas clamps them).
        XCTAssertEqual(CaptureStageGeometry.clamped(CGSize(width: -9_999, height: 0), content: CGSize(width: 2000, height: 1000),
                                                    mat: CGSize(width: 800, height: 600)), CGSize(width: -600, height: 0))
    }

    func testAfterADeleteTheKeyboardStaysWithTheCaptures() {
        XCTAssertEqual(CaptureStageKeys.focusAfterDelete(remaining: 3), .captures)
        XCTAssertEqual(CaptureStageKeys.focusAfterDelete(remaining: 0), .emptyAction)
    }

    // MARK: Workspace (Codex Workspace P2)

    func testRepeatedRunsAreOneLineWithTheirCount() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func run(_ title: String, _ minutesAgo: Double, _ module: AOMModule = .automation) -> WorkspaceActivity {
            WorkspaceActivity(id: "\(title).\(minutesAgo)", module: module, title: title,
                              date: now.addingTimeInterval(-minutesAgo * 60), open: {})
        }
        let events = [run("Ran “Button 4”", 1), run("Ran “Button 4”", 2), run("Ran “Button 4”", 3), run("Ran “Button 4”", 4),
                      run("Ran “Button 4”", 5), run("Copied “x”", 6, .clipboard), run("Ran “Button 4”", 7)]
        let lines = WorkspaceActivity.grouped(events)
        XCTAssertEqual(lines.map(\.title), ["Ran “Button 4”", "Copied “x”", "Ran “Button 4”"], "only neighbours join")
        XCTAssertEqual(lines.map(\.count), [5, 1, 1])
        XCTAssertEqual(lines[0].date, now.addingTimeInterval(-60), "the line keeps the latest time")
        XCTAssertEqual(lines[0].dates.count, 5, "and lists all five on request")
        XCTAssertEqual(lines[0].dates.last, now.addingTimeInterval(-300))
    }

    // MARK: UX-10 — middle dots

    func testAMetadataLineHasAtMostTwoDots() {
        XCTAssertEqual(AOMMeta.line(["PDF", "", "2 MB", "Yesterday", "Desktop"]), "PDF · 2 MB · Yesterday")
        XCTAssertEqual(["a", " b "].aomMetaLine(), "a · b")
        XCTAssertEqual(AOMMeta.line([]), "")
    }

    func testViewsKeepDotsForMetadata() throws {
        var joins: [String] = [], literals: [String] = [], fragments: [String] = []
        let threeDots = try NSRegularExpression(pattern: #""[^"\n]*·[^"\n]*·[^"\n]*·[^"\n]*""#)
        let wordFragment = try NSRegularExpression(pattern: #"(Text|Label)\("[A-Z][a-z]+ — "#)
        for (name, text) in try sources(under: "Views") {
            if text.contains(#".joined(separator: " · ")"#) { joins.append(name) }
            let range = NSRange(location: 0, length: (text as NSString).length)
            if threeDots.firstMatch(in: text, range: range) != nil { literals.append(name) }
            if wordFragment.firstMatch(in: text, range: range) != nil { fragments.append(name) }
        }
        XCTAssertEqual(joins, [], "dotted lines go through AOMMeta (three parts at most)")
        XCTAssertEqual(literals, [], "no line of text with three middle dots")
        XCTAssertEqual(fragments, [], "no “Word — fragment” labels")
    }

    // MARK: UX-11 — text styles

    func testNoFixedNumericFontSizes() throws {
        let literal = try NSRegularExpression(pattern: #"\.system\(size:\s*[0-9]"#)
        var found: [String] = []
        for (name, text) in try sources() {
            let count = literal.numberOfMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length))
            if count > 0 { found.append("\(name): \(count)") }
        }
        XCTAssertEqual(found, [], "sizes above Large Title are named in AOMDisplaySize")
        XCTAssertGreaterThan(AOMDisplaySize.focusStage, 26)
    }

    // MARK: UX-12 — Increase Contrast

    private func resolved(_ color: Color, _ name: NSAppearance.Name) -> NSColor {
        let dynamic = NSColor(color)
        var result = dynamic
        NSAppearance(named: name)?.performAsCurrentDrawingAppearance { result = dynamic.usingColorSpace(.sRGB) ?? dynamic }
        return result
    }

    private func luminance(_ color: NSColor) -> Double {
        func channel(_ value: CGFloat) -> Double {
            let v = Double(value)
            return v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(color.redComponent) + 0.7152 * channel(color.greenComponent) + 0.0722 * channel(color.blueComponent)
    }

    private func contrast(_ a: NSColor, _ b: NSColor) -> Double {
        let (x, y) = (luminance(a), luminance(b))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    func testStatusTextKeepsItsContrastWithIncreaseContrast() {
        let white = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
        for (name, color, wash) in [("success", AOMColor.successText, NSColor.systemGreen),
                                    ("warning", AOMColor.warningText, NSColor.systemOrange),
                                    ("danger", AOMColor.dangerText, NSColor.systemRed),
                                    ("blue", AOMColor.blueText, NSColor.systemBlue)] {
            let normal = resolved(color, .aqua), high = resolved(color, .accessibilityHighContrastAqua)
            XCTAssertGreaterThanOrEqual(contrast(normal, white), 4.5, name)
            XCTAssertLessThan(luminance(high), luminance(normal), "\(name) is darker with Increase Contrast")
            // On the stronger (22 %) tone wash that mode draws behind pills.
            let tone = wash.usingColorSpace(.sRGB) ?? wash
            let washed = NSColor(srgbRed: 1 - 0.22 * (1 - tone.redComponent), green: 1 - 0.22 * (1 - tone.greenComponent),
                                 blue: 1 - 0.22 * (1 - tone.blueComponent), alpha: 1)
            XCTAssertGreaterThanOrEqual(contrast(high, washed), 4.5, "\(name) on its wash")
        }
        XCTAssertGreaterThan(AOMLine.railOpacity(increasedContrast: true), AOMLine.railOpacity(increasedContrast: false))
    }

    // MARK: Steps 4–5 screens

    func testTheTilingMapGrowsWithTheWindow() {
        XCTAssertEqual(ModernWindowSnappingView.mapHeight(for: 400), 240, "never below 240 pt")
        XCTAssertGreaterThan(ModernWindowSnappingView.mapHeight(for: 900), ModernWindowSnappingView.mapHeight(for: 700))
    }

    func testTheMetricPanelPlotsReadingsBackFromNow() {
        let points = SystemMetricPanel.points([10, 120, -5], every: 2)
        XCTAssertEqual(points.map(\.secondsAgo), [-4, -2, 0])
        XCTAssertEqual(points.map(\.percent), [10, 100, 0], "readings stay within 0–100 %")
    }

    func testARecentFileNamesItsFolderFromHome() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        XCTAssertEqual(FilesRecentRow.location(home.appendingPathComponent("Downloads/a.pdf")), "~/Downloads")
    }
}
