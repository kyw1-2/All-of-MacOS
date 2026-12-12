import AppKit
import SwiftUI
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 7.46 (DESIGN.md "Calm canvas, real objects"): the shared pieces of the new
/// look. The canvas is brighter, groups and objects separate by a step of
/// fill, the tool header is one line, the sidebar's mark has no tile, and
/// scope chips are text-only.
@MainActor
final class AOM746FoundationTests: XCTestCase {
    private func source(_ path: String) throws -> String {
        try String(contentsOf: AOMSourceTree.repository.appendingPathComponent(path), encoding: .utf8)
    }

    /// The colour a token draws in an appearance, as sRGB.
    private func resolved(_ color: Color, _ appearance: NSAppearance.Name) -> NSColor {
        var out = NSColor(color)
        NSAppearance(named: appearance)?.performAsCurrentDrawingAppearance {
            out = NSColor(color).usingColorSpace(.sRGB) ?? NSColor(color)
        }
        return out
    }

    private func luminance(_ c: NSColor) -> CGFloat {
        func lin(_ v: CGFloat) -> CGFloat { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(c.redComponent) + 0.7152 * lin(c.greenComponent) + 0.0722 * lin(c.blueComponent)
    }

    private func ratio(_ a: NSColor, _ b: NSColor) -> CGFloat {
        let la = luminance(a), lb = luminance(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    // MARK: Tokens

    func testTheCanvasIsBrighterInLightAndDeepInDark() {
        let light = resolved(AOMColor.canvas, .aqua)
        let dark = resolved(AOMColor.canvas, .darkAqua)
        XCTAssertGreaterThan(light.redComponent, 0.97, "about #FBFBFB")
        XCTAssertEqual(dark.redComponent, 30.0 / 255, accuracy: 0.01, "about #1E1E20")
        XCTAssertEqual(dark.blueComponent, 32.0 / 255, accuracy: 0.01)
    }

    /// A group and an object are one step apart from the canvas: visible,
    /// and quiet (no pair above 1.3:1 of luminance contrast).
    func testGroupsAndObjectsSeparateByAQuietStep() {
        for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let canvas = resolved(AOMColor.canvas, appearance)
            let group = resolved(AOMColor.group, appearance)
            let object = resolved(AOMColor.object, appearance)
            XCTAssertGreaterThan(ratio(group, canvas), 1.04, "\(name): a group reads against the canvas")
            XCTAssertLessThan(ratio(group, canvas), 1.3, "\(name): a group stays quiet")
            XCTAssertGreaterThan(ratio(object, group), 1.02, "\(name): an object reads against a group")
        }
    }

    func testObjectRadiusStaysFourteen() {
        XCTAssertEqual(AOMRadius.object, 14)
    }

    func testHoverIsTwelveHundredthsOfASecondEaseOut() throws {
        let tokens = try source("AllOfMacOS/Views/AOMTokens.swift")
        XCTAssertTrue(tokens.contains("static let hoverCurve = Animation.easeOut(duration: 0.12)"))
        XCTAssertTrue(tokens.contains("case quick, standard, hover"))
    }

    func testSectionTitlesAreASizeUpInTheLabelColour() throws {
        let tokens = try source("AllOfMacOS/Views/AOMTokens.swift")
        XCTAssertTrue(tokens.contains("static let section = Font.title3.weight(.semibold)"))
        let components = try source("AllOfMacOS/Views/AOMComponents.swift")
        let title = components.components(separatedBy: "struct AOMSectionTitle<")[1].components(separatedBy: "/// One section (e.2)")[0]
        XCTAssertTrue(title.contains(".font(AOMFont.section)\n            .foregroundStyle(AOMColor.text)"))
    }

    // MARK: Surfaces

    func testACardIsASoftGroupWithoutAnEdge() throws {
        let surfaces = try source("AllOfMacOS/Views/AOMSurfaces.swift")
        let paper = try XCTUnwrap(surfaces.components(separatedBy: "        case .paper:\n").dropFirst().first)
            .components(separatedBy: "        case .well:")[0]
        XCTAssertTrue(paper.contains("shape.fill(fill)"))
        XCTAssertTrue(paper.contains("AOMColor.group"), "a group is the soft fill")
        XCTAssertFalse(paper.contains("AOMColor.surface"), "no opaque white card")
        XCTAssertFalse(paper.contains("level.card"), "glass is chrome only")
        XCTAssertFalse(paper.contains("hairline.opacity"), "no hairline unless Increase Contrast or Show Borders")
    }

    func testAnObjectCardKeepsItsSelectionRingOutsideItsEdge() throws {
        let ring = try source("AllOfMacOS/Views/AOMFocusVisibility.swift")
        let object = try XCTUnwrap(ring.components(separatedBy: "struct AOMObjectCard").last)
        XCTAssertTrue(object.contains("AOMColor.object"))
        XCTAssertTrue(object.contains("lineWidth: 3"))
        XCTAssertTrue(object.contains(".padding(-4)"))
        XCTAssertFalse(object.contains("scaleEffect"), "no scale on hover")
    }

    // MARK: Header

    /// A tool page's header is one line: the name, its state, and the
    /// explanation behind ⓘ. The subtitle is never a sentence under the title.
    func testTheToolHeaderIsOneLineWithItsExplanationBehindInfo() throws {
        let components = try source("AllOfMacOS/Views/AOMComponents.swift")
        let header = try XCTUnwrap(components.components(separatedBy: "struct AOMPageHeader").dropFirst().first)
            .components(separatedBy: "// MARK: - Section")[0]
        let toolText = try XCTUnwrap(header.components(separatedBy: "private var toolText: some View {").dropFirst().first)
            .components(separatedBy: "/// The subtitle and the help")[0]
        XCTAssertTrue(toolText.contains("headline(font: AOMFont.pageTitle, info: explanation)"))
        XCTAssertFalse(toolText.contains("Text(subtitle)"), "no line under the title")
        XCTAssertTrue(header.contains("let parts = [shownSubtitle, help].compactMap { $0 }"))
        XCTAssertTrue(header.contains("if let text = info ?? help { AOMInfoButton(text, topic: title) }"))
    }

    // MARK: Sidebar

    func testTheSidebarMarkIsASymbolInTheToolsHueWithNoTile() throws {
        let identity = try source("AllOfMacOS/Views/AOMIdentity.swift")
        let glyph = try XCTUnwrap(identity.components(separatedBy: "struct AOMToolGlyph: View {").dropFirst().first)
            .components(separatedBy: "\n}\n")[0]
        XCTAssertTrue(glyph.contains(".symbolRenderingMode(.hierarchical)"))
        XCTAssertTrue(glyph.contains("self.init(tab.identity, active: active)"))
        let rendering = try XCTUnwrap(glyph.components(separatedBy: "var body: some View {").dropFirst().first)
        XCTAssertTrue(rendering.contains("prominence == .increased"), "use native selection prominence")
        XCTAssertTrue(rendering.contains("onSelection ? Color.white : (active ? identity.color"), "white on selection, tool hue otherwise")
        XCTAssertFalse(rendering.contains("AOMSquircle") || rendering.contains(".background"), "no tile behind the mark")
        let shell = try source("AllOfMacOS/Views/MainShell.swift")
        let navigation = try XCTUnwrap(shell.components(separatedBy: "private func navigationItem").dropFirst().first)
            .components(separatedBy: "// MARK: - Navigation history")[0]
        XCTAssertFalse(navigation.contains("style: .solid"))
        XCTAssertTrue(navigation.contains("AOMToolGlyph(tab"))
    }

    func testTheSidebarSearchIsAFieldNotAPill() throws {
        let shell = try source("AllOfMacOS/Views/MainShell.swift")
        let search = try XCTUnwrap(shell.components(separatedBy: "private struct AOMSidebarSearchButton: View {").dropFirst().first)
            .components(separatedBy: "/// A page's one-line context")[0]
        XCTAssertFalse(search.contains("in: Capsule()"))
        XCTAssertTrue(search.contains("Color.primary.opacity(hovering ? 0.10 : 0.06)"))
    }

    // MARK: Scope chips

    func testScopeChipsAreTextOnlyWithASoftSelectedFill() throws {
        let kit = try source("AllOfMacOS/Views/AOMDesignKit.swift")
        let chip = try XCTUnwrap(kit.components(separatedBy: "private struct AOMScopeChip<ID: Hashable>: View {").dropFirst().first)
        XCTAssertTrue(chip.contains("shape.fill(AOMColor.labelFill(scheme))"))
        XCTAssertFalse(chip.contains("AOMColor.surface"), "the selected chip has no opaque plate")
        XCTAssertTrue(chip.contains("if compact, let symbol = item.symbol"), "a glyph only when the chip has become one")
        XCTAssertFalse(chip.contains("} else if let symbol"), "text-only in a row with room")
    }

    // MARK: Row hover

    func testRowsHoverWithoutScaleOrAnEdge() throws {
        let surfaces = try source("AllOfMacOS/Views/AOMSurfaces.swift")
        let row = try XCTUnwrap(surfaces.components(separatedBy: "private struct AOMRowButtonBody: View {").dropFirst().first)
            .components(separatedBy: "\n}\n")[0]
        XCTAssertTrue(row.contains("Color.primary.opacity(configuration.isPressed ? 0.10 : (hovering && isEnabled ? 0.05 : 0))"))
        XCTAssertTrue(row.contains(".aomAnimation(.hover, value: hovering)"))
        XCTAssertFalse(row.contains("scaleEffect"))
    }
}
