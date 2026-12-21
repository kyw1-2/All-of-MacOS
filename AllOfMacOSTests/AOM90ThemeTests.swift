import AOMCore
@testable import AllOfMacOS
import AppKit
import XCTest

/// 9.0-a: the theme engine and the tokens built on it (redesign spec,
/// "토큰과 테마" and its acceptance criteria).
final class AOM90ThemeTests: XCTestCase {
    func testDefaultThemeIsTheSpecsValues() {
        let theme = AOMTheme.standard
        let expected: [(AOMTheme.Role, String, String)] = [
            (.canvas, "#FBFAF7", "#16171A"),
            (.sidebarWash, "#F2F0EC", "#121315"),
            (.group, "#F5F3F0", "#1F2023"),
            (.object, "#FFFFFF", "#28292C"),
            (.overlay, "#FFFFFF", "#313337"),
            (.text, "#1A1A1D", "#F3F2EF"),
            (.textGuide, "#5C5D61", "#A6A4A1"),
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

    /// Surfaces step only in lightness: canvas, wash, group and object keep
    /// their order in both appearances, and more contrast spreads them.
    func testSurfacesStepOnlyInLightness() {
        for contrast in [0.0, 30, 100] {
            let theme = AOMTheme(contrast: contrast)
            let light = theme.oklch(.canvas, dark: false)
            XCTAssertEqual(theme.oklch(.group, dark: false).h, light.h)
            XCTAssertLessThan(theme.oklch(.sidebarWash, dark: false).l, theme.oklch(.group, dark: false).l)
            XCTAssertLessThan(theme.oklch(.group, dark: false).l, light.l)
            XCTAssertLessThan(theme.oklch(.sidebarWash, dark: true).l, theme.oklch(.canvas, dark: true).l)
            XCTAssertLessThan(theme.oklch(.canvas, dark: true).l, theme.oklch(.group, dark: true).l)
            XCTAssertLessThan(theme.oklch(.group, dark: true).l, theme.oklch(.object, dark: true).l)
            XCTAssertLessThan(theme.oklch(.object, dark: true).l, theme.oklch(.overlay, dark: true).l)
        }
        let soft = AOMTheme(contrast: 0), strong = AOMTheme(contrast: 100)
        let gap = { (t: AOMTheme) in t.oklch(.canvas, dark: true).l - t.oklch(.sidebarWash, dark: true).l }
        XCTAssertGreaterThan(gap(strong), gap(soft))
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

    /// The context colour appears in three places and nowhere under
    /// Increase Contrast.
    func testContextAlphaPerPlace() {
        XCTAssertEqual(AOMContextKind.alpha(.sidebar, increaseContrast: false), 0.08)
        XCTAssertEqual(AOMContextKind.alpha(.islandRim, increaseContrast: false), 0.6)
        XCTAssertEqual(AOMContextKind.alpha(.menuDot, increaseContrast: false), 1)
        for place in [AOMContextKind.Place.sidebar, .islandRim, .menuDot] {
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
        XCTAssertEqual(canvasLight.usingColorSpace(.sRGB).map(Self.hex), "#FBFAF7")
        let textDark = AOMThemePalette.resolved(.text, dark: true, increased: false)
        XCTAssertEqual(textDark.usingColorSpace(.sRGB).map(Self.hex), "#F3F2EF")
        let guideIncreased = AOMThemePalette.resolved(.textGuide, dark: false, increased: true)
        let canvasIncreased = AOMThemePalette.resolved(.canvas, dark: false, increased: true)
        let ratio = AOMColorMath.contrast(Self.rgb(guideIncreased), Self.rgb(canvasIncreased))
        XCTAssertGreaterThanOrEqual(ratio, 7)
        let hover = AOMThemePalette.resolved(.group, step: 1, dark: false, increased: false)
        XCTAssertLessThan(Self.rgb(hover).r, Self.rgb(AOMThemePalette.resolved(.group, dark: false, increased: false)).r)
    }

    /// 9.0 type: the big titles and figures are SF Pro Expanded; page
    /// margins and section gaps grow; panels round to 22.
    func testNineOhSpacingAndRadii() {
        XCTAssertEqual(AOMSpace.pageMargin, 28)
        XCTAssertEqual(AOMSpace.sectionGap, 32)
        XCTAssertEqual(AOMRadius.panel, 22)
        XCTAssertEqual(AOMRadius.tile, 16)
        XCTAssertEqual(AOMRadius.islandExpanded, 28)
        XCTAssertEqual(AOMSize.launcherRowIcon, 20)
        XCTAssertEqual(AOMSize.windowMinWidth, 980)
        XCTAssertEqual(AOMMotion.islandTransientSeconds, 1.6)
    }

    private static func rgb(_ color: NSColor) -> AOMRGB {
        let c = color.usingColorSpace(.sRGB) ?? color
        return AOMRGB(Double(c.redComponent), Double(c.greenComponent), Double(c.blueComponent))
    }

    private static func hex(_ color: NSColor) -> String { rgb(color).hex }
}
