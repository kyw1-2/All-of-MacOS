import AppKit
import SwiftUI
import XCTest
@testable import AOMCore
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
        let files = AOMSourceTree.swiftFiles(under: folder)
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
        // 7.37 (D3): one appearance item, samples or a picker by width.
        XCTAssertEqual(general.first?.id, "appearance")
        XCTAssertEqual(general.prefix(4).map(\.id), ["appearance", "translucentWindow", "translucentLevel", "accentColor"])
        XCTAssertTrue(general.prefix(4).allSatisfy { $0.group == "Appearance" })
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
        let start = try XCTUnwrap(presentation.range(of: ".onKeyPress(.return, phases: .down)"))
        let end = try XCTUnwrap(presentation[start.upperBound...].range(of: ".sheet(isPresented:"))
        let handler = presentation[start.upperBound..<end.lowerBound]
        let guardLine = try XCTUnwrap(handler.range(of: "hasMarkedText() == true { return .ignored }"))
        for action in ["Self.blocksRepeatedReturn(on: navigation.current)", "askAI(trimmed)",
                       "perform(action, of: item)", "perform(item.secondaries.first, of: item)",
                       "perform(item.primary, of: item)"] {
            let dispatch = try XCTUnwrap(handler.range(of: action), "missing Return path: \(action)")
            XCTAssertLessThan(guardLine.lowerBound, dispatch.lowerBound, "commit marked text before \(action)")
        }
        XCTAssertTrue(QuickCommandPalette.blocksRepeatedReturn(on: .killProcess))
    }

    private func rootTab(_ query: String = "지금 날씨", atRoot: Bool = true, focused: Bool = true,
                         actions: Bool = false, native: Bool = false, modifiers: NSEvent.ModifierFlags = [],
                         composing: Bool = false, isRepeat: Bool = false) -> QuickCommandPalette.RootTabAction {
        QuickCommandPalette.rootTabAction(query: query, atRoot: atRoot, fieldFocused: focused, actionsVisible: actions,
                                          nativeNavigation: native, modifiers: modifiers, composing: composing,
                                          isRepeat: isRepeat)
    }

    func testPlainTabOpensOneDraftFromTheRootSearchEvenWhenEmpty() {
        XCTAssertEqual(rootTab(), .draft)
        XCTAssertEqual(rootTab("  @clip 질문  ", modifiers: .capsLock), .draft)
        XCTAssertEqual(rootTab(isRepeat: true), .consumeRepeat)
        // 7.53.2 (Astra's review, Raycast's Quick AI): an empty, ready search
        // opens an empty draft too; it is still only a draft.
        XCTAssertEqual(rootTab(""), .draft)
        XCTAssertEqual(rootTab("  \t\n "), .draft)
        XCTAssertEqual(rootTab("", isRepeat: true), .consumeRepeat)
        XCTAssertEqual(rootTab("", focused: false), .focus, "not the ready search field")
        XCTAssertEqual(rootTab("", modifiers: .shift), .focus, "Shift-Tab keeps moving focus")
        XCTAssertEqual(rootTab("", native: true), .focus, "Full Keyboard Access, VoiceOver, Switch Control")
    }

    func testDraftShortcutDoesNotStealFocusOrComposition() {
        XCTAssertEqual(rootTab(atRoot: false), .focus)
        XCTAssertEqual(rootTab(focused: false), .focus)
        XCTAssertEqual(rootTab(actions: true), .focus)
        XCTAssertEqual(rootTab(native: true), .focus)
        XCTAssertEqual(rootTab(composing: true), .focus)
        XCTAssertEqual(rootTab("ᄀ", composing: true, isRepeat: true), .focus)
    }

    func testModifiedTabNeverOpensTheComposer() {
        let flags: [NSEvent.ModifierFlags] = [.shift, .control, [.control, .shift], .option, .command, .function]
        for flag in flags { XCTAssertEqual(rootTab(modifiers: flag), .focus) }
    }

    func testEscapeFromDraftRestoresTheRootSearchAndSelection() {
        var navigation = PaletteNavigation()
        let original = "  원래 질문  "
        navigation.push(.ai, query: original, selection: "app.notes")
        XCTAssertEqual(navigation.current, .ai)
        XCTAssertEqual(QuickCommandPalette.PaletteSearch.escapeOutcome(query: "다른 초안", depth: navigation.depth), .pop)
        let frame = navigation.pop()
        XCTAssertEqual(frame?.returnQuery, original)
        XCTAssertEqual(frame?.returnSelection, "app.notes")
        XCTAssertTrue(navigation.isRoot)
    }

    func testRootSearchTabAndButtonUseTheSameDraftWithoutSending() throws {
        let launcher = Self.app.appendingPathComponent("Views/Launcher")
        let keys = try String(contentsOf: launcher.appendingPathComponent("QuickCommandPalette+Interaction.swift"), encoding: .utf8)
        let ai = try String(contentsOf: launcher.appendingPathComponent("QuickCommandPalette+AI.swift"), encoding: .utf8)
        let rows = try String(contentsOf: launcher.appendingPathComponent("QuickCommandPalette+Rows.swift"), encoding: .utf8)
        XCTAssertTrue(keys.contains("event.keyCode == 48, !navigation.isRoot"))
        XCTAssertTrue(keys.contains("switch rootTabAction(for: event)"))
        XCTAssertTrue(keys.contains("case .draft: draftAI(); return true"))
        XCTAssertTrue(rows.contains("Button { draftAI() }") && rows.contains("rootTabAction() == .draft"))
        XCTAssertFalse(keys.contains("askAI(") || keys.contains("ai.ask(") || keys.contains("quickAsk("))
        let start = try XCTUnwrap(ai.range(of: "func draftAI()"))
        let end = try XCTUnwrap(ai[start.upperBound...].range(of: "func nextModel()"))
        let draft = ai[start.upperBound..<end.lowerBound]
        XCTAssertTrue(draft.contains("push(.ai)") && draft.contains("query = draft"))
        XCTAssertFalse(draft.contains("askAI(") || draft.contains("ai.ask("))
        let present = try String(contentsOf: launcher.appendingPathComponent("QuickCommandPalette+Presentation.swift"), encoding: .utf8)
        XCTAssertTrue(present.contains("navigation.current == .ai, !trimmed.isEmpty, !showsActions"))
        XCTAssertTrue(present.contains("guard isFieldFocused, press.modifiers.intersection"))
    }

    func testDraftNavigationNeverRunsScreenEffectsEvenWithAnEmptyInitialRoute() throws {
        var effects: [PaletteRoute] = []
        func spy(_ route: PaletteRoute) { effects.append(route) }
        for query in ["", "  오늘 날씨  ", "@screen @clip"] {
            var stack = PaletteNavigation()
            for route in [PaletteRoute.ai, .aiModels, .aiRecords] {
                stack.push(route, query: query, selection: nil)
                route.runScreenEffect(spy)
                XCTAssertEqual(stack.current, route)
            }
            while !stack.isRoot {
                XCTAssertEqual(QuickCommandPalette.PaletteSearch.escapeOutcome(query: query, depth: stack.depth), .pop)
                let frame = try XCTUnwrap(stack.pop())
                frame.route.runScreenEffect(spy)
                XCTAssertEqual(frame.returnQuery, query)
            }
        }
        XCTAssertTrue(effects.isEmpty, "Entering or leaving a draft must not start a provider or probe a URL")
        PaletteRoute.battery.runScreenEffect(spy)
        XCTAssertEqual(effects, [.battery], "Other screens still start their own work")
    }

    func testDraftEntryAndExitCannotStartAProviderBehindTheShortcut() throws {
        let launcher = Self.app.appendingPathComponent("Views/Launcher")
        func source(_ name: String) throws -> String {
            try String(contentsOf: launcher.appendingPathComponent("QuickCommandPalette+\(name).swift"), encoding: .utf8)
        }
        let routes = try source("Routes")
        XCTAssertTrue(routes.contains("route.runScreenEffect { enter($0) }"))
        XCTAssertTrue(routes.contains("frame.route.runScreenEffect { leave($0) }"))
        let presentation = try source("Presentation")
        XCTAssertTrue(presentation.contains("if let initialRoute, navigation.isRoot { push(initialRoute) }"))
        let ai = try source("AI")
        for file in [routes, presentation, ai, try source("Interaction"), try source("Rows")] {
            for call in ["ai.prewarm(", "probeLocalProxy(", "AOMLocalProxy.ensureRunning(", "agentSession.start(", "AOMAIClient.stream("] {
                XCTAssertFalse(file.contains(call), "A draft must not invoke " + call)
            }
        }
        XCTAssertFalse(routes.contains("ai.ask(") || routes.contains("askAI("))
        XCTAssertTrue(ai.contains("ai.ask(question)"), "Explicit Ask must still dispatch")
        let chat = try String(contentsOf: Self.app.appendingPathComponent("Services/Palette/PaletteAI/PaletteAIChat.swift"),
                              encoding: .utf8)
        let answer = try XCTUnwrap(chat.range(of: "private func answer("))
        let start = try XCTUnwrap(chat.range(of: "agentSession.start("))
        let send = try XCTUnwrap(chat.range(of: "agentSession.send("))
        XCTAssertLessThan(answer.lowerBound, start.lowerBound)
        XCTAssertLessThan(start.lowerBound, send.lowerBound)
        XCTAssertTrue(chat[answer.upperBound...].contains("AOMAIClient.stream("))
    }

    func testLauncherDensityAndPreviewEligibility() {
        for (base, idle) in [(36, 30), (44, 36), (52, 44)] {
            XCTAssertEqual(QuickCommandPalette.resultHeight(rowHeight: CGFloat(base), browsing: true), CGFloat(idle))
            XCTAssertEqual(QuickCommandPalette.resultHeight(rowHeight: CGFloat(base), browsing: false), CGFloat(base))
        }
        XCTAssertFalse(QuickCommandPalette.supportsRootPreview(width: 599, first: .commands))
        XCTAssertTrue(QuickCommandPalette.supportsRootPreview(width: 600, first: .commands))
        XCTAssertFalse(QuickCommandPalette.supportsRootPreview(width: 760, first: nil))
        XCTAssertFalse(QuickCommandPalette.supportsRootPreview(width: 760, first: .calculator))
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
        XCTAssertEqual(clip, ["Getting ready", "Saving copies", "Locked, Try Again", "2 expire in 1 h"])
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

    /// White under a tone wash of `amount` (12 % normally, 22 % with Increase Contrast).
    private func washed(_ tone: NSColor, _ amount: CGFloat) -> NSColor {
        let rgb = tone.usingColorSpace(.sRGB) ?? tone
        return NSColor(srgbRed: 1 - amount * (1 - rgb.redComponent), green: 1 - amount * (1 - rgb.greenComponent),
                       blue: 1 - amount * (1 - rgb.blueComponent), alpha: 1)
    }

    func testStatusTextKeepsItsContrastWithIncreaseContrast() {
        let white = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
        // The light system tones (#34C759, #FF9500, #FF3B30, #007AFF) as the washes draw them.
        let inks: [(String, (light: NSColor, highContrast: NSColor), NSColor)] = [
            ("success", AOMStatusInk.success, NSColor(srgbRed: 0.204, green: 0.780, blue: 0.349, alpha: 1)),
            ("warning", AOMStatusInk.warning, NSColor(srgbRed: 1, green: 0.584, blue: 0, alpha: 1)),
            ("danger", AOMStatusInk.danger, NSColor(srgbRed: 1, green: 0.231, blue: 0.188, alpha: 1)),
            ("blue", AOMStatusInk.blue, NSColor(srgbRed: 0, green: 0.478, blue: 1, alpha: 1))]
        for (name, ink, tone) in inks {
            XCTAssertGreaterThanOrEqual(contrast(ink.light, white), 4.5, "\(name) on white")
            XCTAssertGreaterThanOrEqual(contrast(ink.light, washed(tone, 0.12)), 4.5, "\(name) on its 12 % wash")
            XCTAssertLessThan(luminance(ink.highContrast), luminance(ink.light), "\(name) is darker with Increase Contrast")
            XCTAssertGreaterThanOrEqual(contrast(ink.highContrast, washed(tone, 0.22)), 4.5, "\(name) on its 22 % wash")
        }
        // The provider hands Increase Contrast its own variant.
        let (light, dark, high) = (AOMStatusInk.success.light, NSColor.systemGreen, AOMStatusInk.success.highContrast)
        XCTAssertEqual(AOMColorVariant.pick(.accessibilityHighContrastAqua, light: light, dark: dark,
                                            highContrastLight: high, highContrastDark: nil), high)
        XCTAssertEqual(AOMColorVariant.pick(.aqua, light: light, dark: dark, highContrastLight: high, highContrastDark: nil), light)
        XCTAssertEqual(AOMColorVariant.pick(.accessibilityHighContrastDarkAqua, light: light, dark: dark,
                                            highContrastLight: high, highContrastDark: nil), dark, "dark keeps the system colour")
    }

    // MARK: Review P2-02 — the largest files split by feature

    func testTheLargestFilesAreSplitByFeature() throws {
        func lines(_ path: String) throws -> Int {
            try String(contentsOf: Self.app.appendingPathComponent(path), encoding: .utf8).components(separatedBy: "\n").count
        }
        for path in ["Services/TitleBarWindowSnap.swift", "Views/HomeDashboardView.swift", "Services/AppAudioEngine.swift"] {
            XCTAssertLessThan(try lines(path), 2_000, path)
        }
        let gestures = try String(contentsOf: Self.app.appendingPathComponent("Services/TitleBarWindowSnap+Gestures.swift"), encoding: .utf8)
        XCTAssertTrue(gestures.contains("func handleHotKey(keyCode: UInt16, modifiers flags: NSEvent.ModifierFlags, secureInput: Bool = false) -> Bool"),
                      "the hotkey entry point keeps its signature")
        XCTAssertTrue(gestures.contains("func displaysWillChange()"))
        let workspace = try String(contentsOf: Self.app.appendingPathComponent("Views/Workspace/WorkspaceCards.swift"), encoding: .utf8)
        XCTAssertTrue(workspace.contains("static func grouped(_ events: [WorkspaceActivity]) -> [WorkspaceActivity]"))
    }

    // MARK: Steps 4–5 screens

    func testTheTilingMapGrowsWithTheWindow() {
        XCTAssertEqual(ModernWindowSnappingView.mapHeight(for: 400), 240, "never below 240 pt")
        XCTAssertGreaterThan(ModernWindowSnappingView.mapHeight(for: 900), ModernWindowSnappingView.mapHeight(for: 700))
    }

    func testTheMetricPanelPlotsReadingsBackFromNow() {
        // 7.37 (D2): by the time each reading was measured, not 2 s per index.
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func sample(_ endAgo: Double, _ percent: Double, length: Double = 2) -> SystemStatusMonitor.CPUSample {
            SystemStatusMonitor.CPUSample(start: now.addingTimeInterval(-endAgo - length), end: now.addingTimeInterval(-endAgo), percent: percent)
        }
        let points = SystemCPUChart.points([sample(4, 10), sample(2, 120), sample(0, -5)], now: now)
        XCTAssertEqual(points.map(\.secondsAgo), [-4, -2, 0])
        XCTAssertEqual(points.map(\.percent), [10, 100, 0], "readings stay within 0–100 %")
        XCTAssertEqual(Set(points.map(\.run)).count, 1)
    }

    func testARecentFileNamesItsFolderFromHome() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        XCTAssertEqual(FilesRecentRow.location(home.appendingPathComponent("Downloads/a.pdf")), "~/Downloads")
    }
    // MARK: System Tools (Codex 7.35 screen P2)

    func testTheCachesScanListsWhatItWouldMoveAndNamesWhatItCouldNotRead() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("aom-caches-\(UUID().uuidString)", isDirectory: true)
        let locked = root.appendingPathComponent("com.example.locked", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer {
            try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path)
            try? fm.removeItem(at: root)
        }
        func folder(_ name: String, bytes: Int) throws {
            let url = root.appendingPathComponent(name, isDirectory: true)
            try fm.createDirectory(at: url, withIntermediateDirectories: true)
            if bytes > 0 { try Data(repeating: 7, count: bytes).write(to: url.appendingPathComponent("blob")) }
        }
        try folder("com.example.big", bytes: 256_000)
        try folder("com.example.small", bytes: 8_000)
        try folder("com.kyw.allofmacos", bytes: 64_000)
        try folder("com.example.empty", bytes: 0)
        try folder("com.example.locked", bytes: 4_000)
        try Data([1]).write(to: root.appendingPathComponent(".DS_Store"))
        try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
        // Root can read anything; the private-folder half needs a normal user.
        let lockedIsReadable = (try? fm.contentsOfDirectory(atPath: locked.path)) != nil

        let scan = CleanupTools.caches(in: root, appName: { _ in nil })
        XCTAssertFalse(scan.rootUnreadable)
        XCTAssertEqual(scan.candidates.map { $0.url.lastPathComponent },
                       ["com.example.big", "com.example.small"] + (lockedIsReadable ? ["com.example.locked"] : []),
                       "largest first; AOM's own cache, empty and hidden entries are not listed")
        XCTAssertGreaterThan(scan.candidates[0].size, scan.candidates[1].size)
        XCTAssertEqual(Set(scan.candidates.map(\.note)), ["Cache"])
        if !lockedIsReadable {
            XCTAssertEqual(scan.unreadable, ["com.example.locked"])
            XCTAssertEqual(scan.skippedNote, "1 folder macOS keeps private wasn't read")
        }
        XCTAssertTrue(fm.fileExists(atPath: root.appendingPathComponent("com.example.big/blob").path), "a scan changes nothing")
    }

    func testNothingToClearReadsApartFromNotAllowedToLook() {
        XCTAssertEqual(CleanupTools.CacheScan().emptyResult, "No caches to clear")
        XCTAssertNil(CleanupTools.CacheScan().skippedNote)
        XCTAssertEqual(CleanupTools.CacheScan(unreadable: ["a", "b"]).emptyResult,
                       "Nothing to clear; 2 folders macOS keeps private weren't read")
        XCTAssertEqual(CleanupTools.CacheScan(rootUnreadable: true).emptyResult, "Couldn't read ~/Library/Caches")
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("aom-no-such-\(UUID().uuidString)")
        XCTAssertTrue(CleanupTools.caches(in: missing, appName: { _ in nil }).rootUnreadable)
        XCTAssertTrue(CleanupTools.isOwnCache("com.kyw.allofmacos"))
    }

    func testCachesAreReviewedBeforeAnythingMoves() throws {
        let model = try String(contentsOf: Self.app.appendingPathComponent("Views/SystemToolsModel.swift"), encoding: .utf8)
        XCTAssertTrue(model.contains("case .cache: scanCaches()"))
        XCTAssertFalse(model.contains("clearDiskCache"), "no permanent delete path for caches")
        XCTAssertFalse(SystemToolsModel.CleanupScan.cache.help.contains("Deletes"))
        let sheet = try String(contentsOf: Self.app.appendingPathComponent("Views/SystemToolsFreeUpSpace.swift"), encoding: .utf8)
        XCTAssertTrue(sheet.contains("model.cleanupNotice"), "a scan with nothing to review says so beside Start Scan")
    }
}
