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
    /// 9.0-n (N004, N010, N419): a colour of AOM's own has a form for Light,
    /// for Dark and for each with Increase Contrast. Code keeps 4.5:1 on every
    /// ground, a weather symbol 3:1 on a card, and so does the white symbol on
    /// an AI provider's tile; with more contrast each goes a step further.
    func testFixedColoursReadInEveryAppearance() {
        func rgb(_ value: UInt32) -> AOMRGB {
            AOMRGB(Double(value >> 16 & 0xFF) / 255, Double(value >> 8 & 0xFF) / 255, Double(value & 0xFF) / 255)
        }
        func least(_ ink: AOMInk, on roles: [AOMTheme.Role], increased: Bool) -> Double {
            let theme = increased ? AOMTheme.standard.increased : .standard
            return [(increased ? ink.contrastLight : ink.light, false), (increased ? ink.contrastDark : ink.dark, true)].flatMap { value, dark in
                roles.map { AOMColorMath.contrast(rgb(value), theme.rgb($0, dark: dark)) }
            }.min() ?? 0
        }
        for ink in [AOMCodeInk.keyword, AOMCodeInk.string, AOMCodeInk.number] {
            XCTAssertGreaterThanOrEqual(least(ink, on: [.canvas, .object, .overlay], increased: false), 4.5)
            XCTAssertGreaterThanOrEqual(least(ink, on: [.canvas, .object, .overlay], increased: true), 6)
        }
        for code in [0, 2, 3, 45, 61, 73, 95] {
            for isDay in [true, false] {
                let ink = WeatherGlyph.ink(code: code, isDay: isDay)
                XCTAssertGreaterThanOrEqual(least(ink, on: [.object, .overlay], increased: false), 3, "weather \(code)")
                XCTAssertGreaterThanOrEqual(least(ink, on: [.object, .overlay], increased: true), 4.5, "weather \(code)")
            }
        }
        for provider in AOMAIProvider.allCases {
            let white = AOMRGB(1, 1, 1), ink = provider.ink
            for value in [ink.light, ink.dark] { XCTAssertGreaterThanOrEqual(AOMColorMath.contrast(white, rgb(value)), 3, provider.rawValue) }
            for value in [ink.contrastLight, ink.contrastDark] { XCTAssertGreaterThanOrEqual(AOMColorMath.contrast(white, rgb(value)), 4.5, provider.rawValue) }
        }
    }

    /// An app's colour as a mark on a card reads whatever the app's colour is.
    func testSourceColoursReadAsMarks() {
        let sources: [NSColor] = [.white, .black, .init(srgbRed: 0.97, green: 0.81, blue: 0.02, alpha: 1),
                                  .init(srgbRed: 0, green: 0.48, blue: 0.98, alpha: 1), .init(srgbRed: 0.51, green: 0.51, blue: 0.51, alpha: 1),
                                  .init(srgbRed: 0.32, green: 0.10, blue: 0.32, alpha: 1)]
        for source in sources {
            for dark in [false, true] {
                let ground = ClipboardBannerStyle.luminance(AOMThemePalette.resolved(.object, dark: dark, increased: false)) + 0.05
                for target in [3, 4.5] {
                    let mark = ClipboardBannerStyle.luminance(ClipboardBannerStyle.reading(source, dark: dark, target: target)) + 0.05
                    XCTAssertGreaterThanOrEqual(max(mark, ground) / min(mark, ground), target, "\(source) dark \(dark)")
                }
            }
        }
        let blue = NSColor(srgbRed: 0, green: 0.48, blue: 0.98, alpha: 1)
        XCTAssertEqual(ClipboardBannerStyle.luminance(ClipboardBannerStyle.reading(blue, dark: false, target: 3)),
                       ClipboardBannerStyle.luminance(blue), accuracy: 0.002, "a colour that reads is kept")
    }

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

    /// Shared workspace rhythm. Four corners, each concentric with
    /// the next; the one filled button is a capsule and no other is (9.0-o).
    func testNineOhSpacingAndRadii() {
        XCTAssertEqual(AOMSpace.pageMargin, 24)
        XCTAssertEqual(AOMSpace.pageTop, 16)
        XCTAssertEqual(AOMSpace.sectionGap, 20)
        XCTAssertEqual(AOMSpace.titleGap, 8)
        XCTAssertEqual(AOMButtonMetrics.height(.mini), 24)
        XCTAssertEqual(AOMButtonMetrics.height(.small), 28)
        XCTAssertEqual(AOMRadius.steps, [8, 12, 18, 26])
        for size in [ControlSize.mini, .small, .regular, .large, .extraLarge] {
            XCTAssertEqual(AOMButtonMetrics.radius(size, prominent: true), AOMButtonMetrics.height(size) / 2)
            XCTAssertEqual(AOMButtonMetrics.radius(size, prominent: false), AOMRadius.control)
        }
        XCTAssertGreaterThanOrEqual(AOMSpace.rowInset, 16, "nothing in a row reaches into a card's round corner")
        // What sits inside a corner takes the next step down, never a fifth radius.
        XCTAssertEqual(AOMRadius.concentric(AOMRadius.panel, inset: 8), AOMRadius.card)
        XCTAssertEqual(AOMRadius.concentric(AOMRadius.card, inset: 4), AOMRadius.well)
        XCTAssertEqual(AOMRadius.concentric(AOMRadius.control, inset: 4), AOMRadius.control)
        XCTAssertEqual(AOMSize.windowMinWidth, 980)
        XCTAssertEqual(AOMMotion.islandTransientSeconds, 1.6)
    }

    /// Every tool has its own flat tile, its white symbol is 3:1 on it (WCAG
    /// 1.4.11), and no two are close enough to mix up at 22 pt.
    func testIconTilesAreDistinctAndTheirSymbolsRead() {
        let tints = AOMMainTab.allCases.compactMap(\.identity.tint)
        XCTAssertEqual(tints.count, AOMMainTab.allCases.count)
        // The tile of a tool that is off (9.2: it was drawn at 70 %, 2.6:1).
        let off = AOMTint.graphite.bottom
        XCTAssertGreaterThanOrEqual(AOMColorMath.contrast(AOMRGB(1, 1, 1), AOMRGB(Double(off >> 16 & 0xFF) / 255, Double(off >> 8 & 0xFF) / 255, Double(off & 0xFF) / 255)), 3)
        func rgb(_ value: UInt32) -> AOMRGB {
            AOMRGB(Double(value >> 16 & 0xFF) / 255, Double(value >> 8 & 0xFF) / 255, Double(value & 0xFF) / 255)
        }
        for (index, tint) in tints.enumerated() {
            XCTAssertGreaterThanOrEqual(AOMColorMath.contrast(AOMRGB(1, 1, 1), rgb(tint.bottom)), 3, String(tint.bottom, radix: 16))
            XCTAssertGreaterThan(AOMColorMath.luminance(rgb(tint.top)), AOMColorMath.luminance(rgb(tint.bottom)))
            for other in tints[(index + 1)...] {
                XCTAssertGreaterThanOrEqual(AOMColorMath.distance(rgb(tint.bottom), rgb(other.bottom)), 0.08,
                                            "\(String(tint.bottom, radix: 16)) and \(String(other.bottom, radix: 16))")
            }
        }
    }

    private static func rgb(_ color: NSColor) -> AOMRGB {
        let c = color.usingColorSpace(.sRGB) ?? color
        return AOMRGB(Double(c.redComponent), Double(c.greenComponent), Double(c.blueComponent))
    }

    private static func hex(_ color: NSColor) -> String { rgb(color).hex }
}
