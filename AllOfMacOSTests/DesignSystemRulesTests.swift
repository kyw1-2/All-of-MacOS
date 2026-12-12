import AppKit
import SwiftUI
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 7.32.2 design-system audit (docs/design-7.32.md §7): the type rules
/// AOMFont states — emphasis is medium or semibold, never bold; nothing in a
/// sentence is below 11 pt — and one token name per role. Text checks over
/// the view sources, not a Swift parser.
final class DesignSystemRulesTests: XCTestCase {
    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("AllOfMacOS")

    /// Every view source, line comments removed, keyed by its path under Views.
    private func viewSources() throws -> [(String, String)] {
        let files = AOMSourceTree.swiftFiles(under: "Views")
        XCTAssertGreaterThan(files.count, 100, "the view sources were found")
        let folders = AOMSourceTree.modules.map { $0.appendingPathComponent("Views").path + "/" }
        return try files.map { url in
            let text = try String(contentsOf: url, encoding: .utf8).components(separatedBy: .newlines).map { line in
                line.range(of: "//").map { String(line[..<$0.lowerBound]) } ?? line
            }.joined(separator: "\n")
            return (folders.reduce(url.path) { $0.replacingOccurrences(of: $1, with: "") }, text)
        }
    }

    /// Pure: the lines of `text` that break the type rule that stays — no
    /// secondary sentence at Caption (10 pt), since AOMFont.caption is 11.
    /// (7.34, DESIGN.md: the "never bold" rule was retired; a page title is
    /// bold at Large Title size and macOS sets sheet titles bold too.)
    static func typeProblems(_ text: String) -> [String] {
        text.components(separatedBy: .newlines).enumerated().compactMap { index, line in
            if line.range(of: #"\.font\(\.caption2?\)"#, options: .regularExpression) != nil,
               line.contains(".foregroundStyle(.secondary)") || line.contains("AOMColor.textSecondary"),
               !line.contains("Image(systemName") {
                return "\(index + 1): a 10 pt secondary sentence (use AOMFont.caption)"
            }
            return nil
        }
    }

    func testSentencesAreElevenPointOrMore() throws {
        var problems: [String] = []
        for (path, text) in try viewSources() {
            problems += Self.typeProblems(text).map { "\(path):\($0)" }
        }
        XCTAssertEqual(problems, [], problems.joined(separator: "\n"))
    }

    func testTheTypeRuleCatchesWhatItNames() {
        XCTAssertEqual(Self.typeProblems(#"Text("A note").font(.caption).foregroundStyle(.secondary)"#).count, 1)
        XCTAssertEqual(Self.typeProblems(#"Image(systemName: "pin.fill").font(.caption2).foregroundStyle(.secondary)"#), [],
                       "a glyph may be small")
        XCTAssertEqual(Self.typeProblems(#"Text("Save").font(AOMFont.title)"#), [])
        XCTAssertEqual(Self.typeProblems(#"Text("Clipboard").font(AOMFont.pageDisplay)"#), [], "7.34: a bold page title is the rule")
    }

    // MARK: 7.39 — colour is one meaning (Oracle design report §5.3, DESIGN.md)

    /// One large title per window: Workspace's hero. Tool pages start with
    /// their state at Title 2 and show no mark beside it.
    func testOnlyWorkspaceShowsTheHeroMark() {
        for tab in AOMMainTab.allCases {
            XCTAssertEqual(tab.headerShowsMark, tab == .home, "\(tab)")
        }
    }

    /// A tool's colour lives in its sidebar mark; pages draw no band, rail or
    /// stations, and an instrument plate is a surface like any card.
    func testColourStaysInTheSidebarMarks() throws {
        let views = Self.root.appendingPathComponent("Views")
        func read(_ name: String) throws -> String { try String(contentsOf: views.appendingPathComponent(name), encoding: .utf8) }
        // 7.46: the sidebar's mark is the tool's symbol in its hue, with no tile.
        XCTAssertTrue(try read("MainShell.swift").contains("AOMToolGlyph(tab, active:"))
        for (path, text) in try viewSources() {
            for retired in ["aomLineBand(", "aomLineColumn(", "AOMStation(", "AOMLineRail("] {
                XCTAssertFalse(text.contains(retired), "\(path): \(retired)")
            }
        }
        let components = try read("AOMComponents.swift")
        XCTAssertTrue(components.contains("headline(font: AOMFont.pageTitle)"), "tool pages start at Title 2")
        let plate = try read("AOMLineWorld.swift").components(separatedBy: "struct AOMDisplayPlate")[1]
        XCTAssertTrue(plate.contains(".aomCard(padding: 0)"))
        XCTAssertFalse(plate.contains(".environment(\\.colorScheme, .dark)"))
        XCTAssertTrue(try read("AudioWorkspaceView.swift").contains("AudioMasterLine(service: service, devicesShown: $devicesShown)"))
        XCTAssertTrue(try read("HomeDashboardView.swift").contains("AOMLauncherField()"))
    }

    /// docs/AOM-7.33-Redesign-Spec-KO.md §04 and §06, 7.48: Capture opens on
    /// its capture bar over the gallery, the stage and filmstrip a look at one
    /// capture (Space), and Audio on a master line over a bank of channel
    /// strips (rows on request or when fewer than three strips fit).
    func testCaptureAndAudioHaveTheirOwnStructures() throws {
        let views = Self.root.appendingPathComponent("Views")
        func read(_ name: String) throws -> String { try String(contentsOf: views.appendingPathComponent(name), encoding: .utf8) }
        let capture = try read("CaptureStudioView.swift")
        XCTAssertTrue(capture.contains("@State private var studioView = false"), "7.48: the page opens on the gallery")
        XCTAssertTrue(capture.contains("CaptureStage(entry: entry"))
        XCTAssertTrue(capture.contains("CaptureFilmstrip(entries: entries"))
        let audio = try read("AudioWorkspaceView.swift")
        XCTAssertTrue(audio.contains("channelBank(lists.favorites + lists.active + lists.other)"))
        XCTAssertTrue(audio.contains("AudioChannelFader("))
        // The fader shares the row slider's scale: 100 % sits 60 % up the track.
        XCTAssertEqual(AOMVolumeScale.position(for: 1), 0.6, accuracy: 0.0001)
        XCTAssertEqual(AOMVolumeScale.volume(for: 0.6), 1)
        XCTAssertEqual(AOMVolumeScale.volume(for: 1), 4, accuracy: 0.0001)
    }

    /// One name per role: the 3.x alias layers and the craft copies are gone.
    func testOneTokenNamePerRole() throws {
        let views = Self.root.appendingPathComponent("Views")
        let tokens = try String(contentsOf: views.appendingPathComponent("AOMTokens.swift"), encoding: .utf8)
        let surfaces = try String(contentsOf: views.appendingPathComponent("AOMSurfaces.swift"), encoding: .utf8)
        let feature = try String(contentsOf: views.appendingPathComponent("AOMFeatureKit.swift"), encoding: .utf8)
        for alias in ["static let bodyEmphasis", "static let heroSentence", "static let token ", "static let xs ", "static let tile "] {
            XCTAssertFalse(tokens.contains(alias), alias)
        }
        XCTAssertFalse(surfaces.contains("enum AOMTheme"))
        XCTAssertFalse(surfaces.contains("enum AOMType"))
        let craft = feature.components(separatedBy: "enum AOMCraftColor")[1].components(separatedBy: "enum AOMCraftMotion")[0]
        for copy in ["static let canvas", "static let surface ", "static let card:"] {
            XCTAssertFalse(craft.contains(copy), copy)
        }
    }

    // MARK: 7.33 — UI UX Pro Max and the agent design systems (docs/design-7.33.md)

    /// Every app source, line comments removed.
    private func appSources() throws -> [(String, String)] {
        let files = AOMSourceTree.swiftFiles()
        return try files.map { url in
            let text = try String(contentsOf: url, encoding: .utf8).components(separatedBy: .newlines).map { line in
                line.range(of: "//").map { String(line[..<$0.lowerBound]) } ?? line
            }.joined(separator: "\n")
            return (url.lastPathComponent, text)
        }
    }

    /// "One icon style per hierarchy level": the sidebar draws outline glyphs.
    func testSidebarGlyphsShareOneStyle() {
        for tab in AOMMainTab.allCases {
            let symbol = tab.identity.outlineSymbol
            XCTAssertFalse(symbol.contains(".fill"), "\(tab): \(symbol)")
            XCTAssertNotNil(NSImage(systemSymbolName: symbol, accessibilityDescription: nil), "\(tab): \(symbol) is not an SF Symbol")
        }
    }

    /// "Support Dynamic Type, no fixed font sizes": a literal size that is a
    /// macOS text style's size is written as that style.
    func testFixedSizesThatMatchATextStyleUseIt() throws {
        let regex = try NSRegularExpression(pattern: #"\.system\(size:\s*(10|11|12|13|15|17|22|26)(\.0)?\s*[,)]"#)
        var found: [String] = []
        for (name, text) in try appSources() {
            let count = regex.numberOfMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length))
            if count > 0 { found.append("\(name): \(count)") }
        }
        XCTAssertEqual(found, [])
    }

    /// No emoji as icons, and menus mark the current choice with the system
    /// checkmark (a Toggle) rather than "✓" appended to the title.
    func testNoEmojiIconsOrHandMadeCheckmarks() throws {
        var found: [String] = []
        // The emoji picker's own data is emoji by design.
        for (name, text) in try appSources() where name != "PaletteEmoji.swift" && name != "PaletteSymbols.swift" {
            for needle in ["⏳", "🔒", "\"  ✓\"", "\" ✓\""] where text.contains(needle) {
                found.append("\(name): \(needle)")
            }
        }
        XCTAssertEqual(found, [])
    }

    /// Page headers read as phrases: no "A · B" meta strings and no
    /// "Word — fragment" labels in their literal titles and subtitles.
    func testPageHeadersReadAsPhrases() throws {
        var found: [String] = []
        for (name, text) in try viewSources() {
            for line in text.components(separatedBy: "\n") where line.contains("AOMPageHeader(") {
                if line.contains(" · ") || line.contains(" — ") { found.append("\(name): \(line.trimmingCharacters(in: .whitespaces))") }
            }
        }
        XCTAssertEqual(found, [])
    }

    func testLabelsOnTheAccentKeepTheirContrast() {
        XCTAssertEqual(AOMColor.onAccent(Color(nsColor: .systemBlue)), .white)
        XCTAssertNotEqual(AOMColor.onAccent(Color(nsColor: NSColor(srgbRed: 1, green: 0.84, blue: 0, alpha: 1))), .white,
                          "a yellow accent takes a dark label")
    }
}
