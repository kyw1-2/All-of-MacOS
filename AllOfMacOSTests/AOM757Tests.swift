import AppKit
import SwiftUI
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 7.57: the tools' colours are one family. Every mark reads on the sidebar in both appearances (3:1, the bar for
/// graphics), the tools share one lightness, sidebar neighbours stay apart, and no tool wears a status colour.
/// The colours are resolved as macOS draws them, not read from source.
@MainActor
final class AOM757Tests: XCTestCase {
    private typealias RGB = (r: Double, g: Double, b: Double)

    /// The sidebar as CI's snapshots draw it: #F6F6F6 in Light, #383838 in Dark.
    private let sidebars: [(NSAppearance.Name, RGB)] = [(.aqua, (0.965, 0.965, 0.965)), (.darkAqua, (0.220, 0.220, 0.220))]

    private func rgb(_ color: Color, _ appearance: NSAppearance.Name) -> RGB {
        var out: RGB = (0, 0, 0)
        NSAppearance(named: appearance)?.performAsCurrentDrawingAppearance {
            let c = NSColor(color).usingColorSpace(.sRGB) ?? .black
            out = (Double(c.redComponent), Double(c.greenComponent), Double(c.blueComponent))
        }
        return out
    }

    private func linear(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }

    private func contrast(_ x: RGB, _ y: RGB) -> Double {
        func luminance(_ c: RGB) -> Double { 0.2126 * linear(c.r) + 0.7152 * linear(c.g) + 0.0722 * linear(c.b) }
        let a = luminance(x), b = luminance(y)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    /// OKLab, where a distance is how different two colours look.
    private func oklab(_ c: RGB) -> [Double] {
        let r = linear(c.r), g = linear(c.g), b = linear(c.b)
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        return [0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
                1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
                0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s]
    }

    private func distance(_ x: RGB, _ y: RGB) -> Double {
        zip(oklab(x), oklab(y)).map { ($0 - $1) * ($0 - $1) }.reduce(0, +).squareRoot()
    }

    func testEveryMarkReadsOnTheSidebarInBothAppearances() {
        for (name, sidebar) in sidebars {
            for tab in AOMMainTab.allCases {
                let ratio = contrast(rgb(tab.identity.color, name), sidebar)
                XCTAssertGreaterThanOrEqual(ratio, 3.0, "\(tab.title) in \(name.rawValue): \(ratio):1")
            }
        }
    }

    func testTheToolsShareOneLightness() {
        for (name, _) in sidebars {
            let lightness = AOMModule.allCases.map { oklab(rgb($0.hue, name))[0] }
            XCTAssertLessThanOrEqual(lightness.max()! - lightness.min()!, 0.06, "\(name.rawValue): \(lightness)")
        }
    }

    func testSidebarNeighboursStayApartAndNoToolWearsAStatusColour() {
        let order: [AOMMainTab] = [.home] + AOMFeatureGroup.allCases.flatMap(\.tabs)
        XCTAssertEqual(Set(order), Set(AOMMainTab.allCases), "every page has its place in the sidebar")
        for (name, _) in sidebars {
            let marks = order.map { ($0.title, rgb($0.identity.color, name)) }
            for (above, below) in zip(marks, marks.dropFirst()) {
                XCTAssertGreaterThan(distance(above.1, below.1), 0.1, "\(above.0) and \(below.0) in \(name.rawValue)")
            }
            let status = [("success", AOMColor.success), ("warning", AOMColor.warning), ("danger", AOMColor.danger)]
            for module in AOMModule.allCases {
                for (tone, color) in status {
                    XCTAssertGreaterThan(distance(rgb(module.hue, name), rgb(color, name)), 0.07,
                                         "\(module.title) reads as \(tone) in \(name.rawValue)")
                }
            }
        }
    }

    /// Audit F05: the menu bar panel is never wider than its screen, so it never starts left of it.
    func testTheMenuBarPanelFitsANarrowScreenAndCentresWithoutOne() {
        let narrow = CGRect(x: 1440, y: 0, width: 300, height: 875)
        let icon = CGRect(x: 1600, y: 875, width: 30, height: 24)
        let frame = AOMStatusPanelController.frame(size: CGSize(width: 382, height: 420), under: icon, visible: narrow)
        XCTAssertEqual(frame.width, 284)
        XCTAssertEqual(frame.minX, narrow.minX + 8)
        XCTAssertEqual(frame.maxX, narrow.maxX - 8)
        let unknown = AOMStatusPanelController.frame(size: CGSize(width: 382, height: 420), under: icon, visible: .infinite)
        XCTAssertEqual(unknown.width, 382)
        XCTAssertEqual(unknown.midX, icon.midX, accuracy: 1, "no screen: centred under the icon")
        XCTAssertEqual(unknown.maxY, icon.minY - 6, accuracy: 1)
    }
}
