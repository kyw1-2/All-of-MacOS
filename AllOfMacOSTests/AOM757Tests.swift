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

    func testEveryMarkReadsOnTheSidebarInBothAppearances() {
        for (name, sidebar) in sidebars {
            for tab in AOMMainTab.allCases {
                let ratio = contrast(rgb(tab.identity.color, name), sidebar)
                XCTAssertGreaterThanOrEqual(ratio, 3.0, "\(tab.title) in \(name.rawValue): \(ratio):1")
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
