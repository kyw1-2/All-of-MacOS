import AOMCore
@testable import AllOfMacOS
import AppKit
import SwiftUI
import XCTest

/// 9.0-a: the theme engine and the tokens built on it (redesign spec,
/// "토큰과 테마" and its acceptance criteria).
final class AOM90ThemeTests: XCTestCase {
    /// White cards on macOS's own neutral grey; lighter cards on near-black.
    func testDefaultThemeIsWhiteCardsOnNeutralGrey() {
        let theme = AOMTheme.standard
        let expected: [(AOMTheme.Role, String, String)] = [
            (.canvas, "#F4F4F7", "#1C1C1E"),
            (.sidebarWash, "#EBEBEF", "#18181A"),
            (.group, "#FFFFFF", "#29292C"),
            (.object, "#FFFFFF", "#2D2D31"),
            (.overlay, "#FFFFFF", "#39393D"),
            (.text, "#1D1D1F", "#F5F5F6"),
            (.textGuide, "#636367", "#A2A2A8"),
        ]
        for (role, light, dark) in expected {
            XCTAssertEqual(theme.rgb(role, dark: false).hex, light, "\(role) light")
            XCTAssertEqual(theme.rgb(role, dark: true).hex, dark, "\(role) dark")
        }
    }

    func testContextColoursAreTheSpecsValues() {
        XCTAssertEqual(AOMContextKind.classwork.rgb.hex, "#488ACB")
        XCTAssertEqual(AOMContextKind.build.rgb.hex, "#44A781")
        XCTAssertEqual(AOMContextKind.everyday.rgb.hex, "#DB9152")
    }

    /// Body and caption text (text and textGuide) keep 4.5:1 on every ground
    /// at every contrast and hue a person can choose.
    func testTextKeepsFourAndAHalfToOneEverywhere() {
        for contrast in stride(from: 0.0, through: 100, by: 10) {
            for hue in stride(from: 0.0, to: 360, by: 30) {
                let theme = AOMTheme(baseHue: hue, contrast: contrast)
                for dark in [false, true] {
                    XCTAssertGreaterThanOrEqual(theme.minimumContrast(of: .text, dark: dark), 4.5,
                                                "text, contrast \(contrast), hue \(hue), dark \(dark)")
                    XCTAssertGreaterThanOrEqual(theme.minimumContrast(of: .textGuide, dark: dark), 4.5,
                                                "guide, contrast \(contrast), hue \(hue), dark \(dark)")
                }
            }
        }
    }

    /// Contrast 100 — what Increase Contrast uses — reaches 7:1 for both.
    func testFullContrastReachesSevenToOne() {
        for hue in stride(from: 0.0, to: 360, by: 45) {
            let theme = AOMTheme(baseHue: hue, contrast: 30).increased
            XCTAssertEqual(theme.contrast, 100)
            for dark in [false, true] {
                XCTAssertGreaterThanOrEqual(theme.minimumContrast(of: .text, dark: dark), 7, "text hue \(hue) dark \(dark)")
                XCTAssertGreaterThanOrEqual(theme.minimumContrast(of: .textGuide, dark: dark), 7, "guide hue \(hue) dark \(dark)")
            }
        }
    }

    /// Surfaces step only in lightness: a card stands above the page in both
    /// appearances, the wash below it, and more contrast spreads them.
    func testSurfacesStepOnlyInLightness() {
        for contrast in [0.0, 30, 100] {
            let theme = AOMTheme(contrast: contrast)
            let light = theme.oklch(.canvas, dark: false)
            XCTAssertEqual(theme.oklch(.group, dark: false).h, light.h)
            XCTAssertLessThan(theme.oklch(.sidebarWash, dark: false).l, light.l)
            XCTAssertLessThan(light.l, theme.oklch(.group, dark: false).l)
            XCTAssertLessThan(theme.oklch(.sidebarWash, dark: true).l, theme.oklch(.canvas, dark: true).l)
            XCTAssertLessThan(theme.oklch(.canvas, dark: true).l, theme.oklch(.group, dark: true).l)
            XCTAssertLessThan(theme.oklch(.group, dark: true).l, theme.oklch(.object, dark: true).l)
            XCTAssertLessThan(theme.oklch(.object, dark: true).l, theme.oklch(.overlay, dark: true).l)
        }
        let soft = AOMTheme(contrast: 0), strong = AOMTheme(contrast: 100)
        let gap = { (t: AOMTheme) in t.oklch(.canvas, dark: true).l - t.oklch(.sidebarWash, dark: true).l }
        XCTAssertGreaterThan(gap(strong), gap(soft))
        // Light: more contrast darkens the page behind the white cards.
        XCTAssertLessThan(strong.oklch(.canvas, dark: false).l, soft.oklch(.canvas, dark: false).l)
    }

    func testThemeIsStoredClamped() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "AOM90ThemeTests"))
        defaults.removePersistentDomain(forName: "AOM90ThemeTests")
        XCTAssertEqual(AOMTheme.load(defaults), .standard)
        AOMTheme(baseHue: -30, contrast: 180).save(defaults)
        let loaded = AOMTheme.load(defaults)
        XCTAssertEqual(loaded.baseHue, 330)
        XCTAssertEqual(loaded.contrast, 100)
        defaults.removePersistentDomain(forName: "AOM90ThemeTests")
    }

    /// The context colour appears on the island's rim and AOM's menu bar
    /// icon, and nowhere under Increase Contrast.
    func testContextAlphaPerPlace() {
        XCTAssertEqual(AOMContextKind.alpha(.islandRim, increaseContrast: false), 0.6)
        XCTAssertEqual(AOMContextKind.alpha(.menuDot, increaseContrast: false), 1)
        for place in [AOMContextKind.Place.islandRim, .menuDot] {
            XCTAssertEqual(AOMContextKind.alpha(place, increaseContrast: true), 0)
        }
    }

    func testContextGuessAndShortcuts() {
        XCTAssertEqual(AOMContextState.guess(classSoon: true, developerToolFront: true), .classwork)
        XCTAssertEqual(AOMContextState.guess(classSoon: false, developerToolFront: true), .build)
        XCTAssertEqual(AOMContextState.guess(classSoon: false, developerToolFront: false), .everyday)
        XCTAssertEqual(AOMContextKind.allCases.map(\.shortcutDigit), [1, 2, 3])
        let state = AOMContextState(manual: nil, auto: .build)
        XCTAssertTrue(state.isAuto)
        XCTAssertEqual(state.current, .build)
        XCTAssertEqual(AOMContextState(manual: .classwork, auto: .build).current, .classwork)
    }

    /// The palette resolves the theme per appearance and uses the
    /// contrast-100 theme for both Increase Contrast forms.
    func testPaletteResolvesPerAppearance() {
        AOMThemePalette.use(.standard)
        let canvasLight = AOMThemePalette.resolved(.canvas, dark: false, increased: false)
        XCTAssertEqual(canvasLight.usingColorSpace(.sRGB).map(Self.hex), "#F4F4F7")
        let textDark = AOMThemePalette.resolved(.text, dark: true, increased: false)
        XCTAssertEqual(textDark.usingColorSpace(.sRGB).map(Self.hex), "#F5F5F6")
        let guideIncreased = AOMThemePalette.resolved(.textGuide, dark: false, increased: true)
        let canvasIncreased = AOMThemePalette.resolved(.canvas, dark: false, increased: true)
        let ratio = AOMColorMath.contrast(Self.rgb(guideIncreased), Self.rgb(canvasIncreased))
        XCTAssertGreaterThanOrEqual(ratio, 7)
        let hover = AOMThemePalette.resolved(.group, step: 1, dark: false, increased: false)
        XCTAssertLessThan(Self.rgb(hover).r, Self.rgb(AOMThemePalette.resolved(.group, dark: false, increased: false)).r)
    }

    /// Page margins and section gaps grow; every button and field is a
    /// capsule and a card is rounder than anything inside it.
    func testNineOhSpacingAndRadii() {
        XCTAssertEqual(AOMSpace.pageMargin, 28)
        XCTAssertEqual(AOMSpace.sectionGap, 28)
        for size in [ControlSize.mini, .small, .regular, .large, .extraLarge] {
            XCTAssertEqual(AOMButtonMetrics.radius(size), AOMButtonMetrics.height(size) / 2)
        }
        let steps = [AOMRadius.keycap, AOMRadius.control, AOMRadius.well, AOMRadius.dropZone, AOMRadius.object, AOMRadius.card, AOMRadius.hero]
        XCTAssertEqual(steps, steps.sorted())
        XCTAssertGreaterThanOrEqual(AOMRadius.card, 20)
        XCTAssertGreaterThanOrEqual(AOMSpace.rowInset, 16, "nothing in a row reaches into a card's round corner")
        XCTAssertEqual(AOMRadius.concentric(AOMRadius.card, inset: 4), AOMRadius.card - 4)
        XCTAssertEqual(AOMSize.windowMinWidth, 980)
        XCTAssertEqual(AOMMotion.islandTransientSeconds, 1.6)
    }

    /// Guide text keeps 4.5:1 on every page's own light, where the header
    /// starts under the toolbar, in Light and Dark.
    func testTextReadsOnEveryPagesWash() {
        AOMThemePalette.use(.standard)
        // The toolbar and the page's top margin are above the first words.
        let down = Double((52 + AOMSpace.pageTop) / AOMTint.washHeight)
        for dark in [false, true] {
            let ground = Self.rgb(AOMThemePalette.resolved(.canvas, dark: dark, increased: false))
            let ink = Self.rgb(AOMThemePalette.resolved(.textGuide, dark: dark, increased: false))
            let alpha = AOMTint.washAlpha(dark: dark) * (1 - down)
            for tint in AOMMainTab.allCases.compactMap(\.identity.tint) + AOMDaySky.Phase.allCases.map(AOMTint.daylight) {
                let light = dark ? tint.bottom : tint.top
                func mixed(_ base: Double, _ shift: UInt32) -> Double { base + (Double(light >> shift & 0xFF) / 255 - base) * alpha }
                let page = AOMRGB(mixed(ground.r, 16), mixed(ground.g, 8), mixed(ground.b, 0))
                XCTAssertGreaterThanOrEqual(AOMColorMath.contrast(ink, page), 4.5, "\(String(light, radix: 16)) dark: \(dark)")
            }
        }
    }

    /// Every tool has its own tile, and a tile's light comes from above.
    func testIconTilesAreDistinctAndLitFromAbove() {
        let tints = AOMMainTab.allCases.compactMap(\.identity.tint)
        XCTAssertEqual(tints.count, AOMMainTab.allCases.count)
        XCTAssertEqual(Set(tints).count, tints.count, "two tools share a tile")
        func luminance(_ value: UInt32) -> Double {
            AOMColorMath.luminance(AOMRGB(Double(value >> 16 & 0xFF) / 255, Double(value >> 8 & 0xFF) / 255, Double(value & 0xFF) / 255))
        }
        for tint in tints { XCTAssertGreaterThan(luminance(tint.top), luminance(tint.bottom)) }
    }

    private static func rgb(_ color: NSColor) -> AOMRGB {
        let c = color.usingColorSpace(.sRGB) ?? color
        return AOMRGB(Double(c.redComponent), Double(c.greenComponent), Double(c.blueComponent))
    }

    private static func hex(_ color: NSColor) -> String { rgb(color).hex }
}
