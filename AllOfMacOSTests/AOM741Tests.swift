import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 7.41: the 7.40.2 UI/UX and accessibility review's first fixes (one
/// capture under the stage and the inspector, captures told apart, Return
/// that never sends a search away, guide text at 4.5:1, the shelf and the
/// apps before their settings, a retry beside "scan incomplete") and a
/// HomePod history that outlives the app.
@MainActor
final class AOM741Tests: XCTestCase {
    // MARK: Capture (C1, C2)

    func testCapturesOfOneKindAreToldApartByTimeAndSize() {
        let date = Date(timeIntervalSince1970: 1_796_000_000)
        let when = date.formatted(date: .abbreviated, time: .shortened)
        XCTAssertEqual(CaptureHistoryEntry.spokenName(name: "Area", kind: "Area", capturedAt: date, width: 816, height: 1170),
                       "Area capture, \(when), 816 × 1170")
        XCTAssertEqual(CaptureHistoryEntry.spokenName(name: "Safari", kind: "Window", capturedAt: date, width: 1440, height: 900),
                       "Safari, Window, \(when), 1440 × 900")
        XCTAssertEqual(CaptureHistoryEntry.spokenName(name: "Area", kind: "Area", capturedAt: date, width: 0, height: 0),
                       "Area capture, \(when)", "no size before the pixels are known")
        let later = date.addingTimeInterval(60)
        XCTAssertNotEqual(CaptureHistoryEntry.spokenName(name: "Area", kind: "Area", capturedAt: date, width: 816, height: 1170),
                          CaptureHistoryEntry.spokenName(name: "Area", kind: "Area", capturedAt: later, width: 816, height: 1170))
    }

    // MARK: Launcher (L1)

    func testNoMatchLeavesReturnOnThisMacAndTheAILast() {
        func item(_ id: String) -> QuickCommandPalette.PaletteItem {
            var item = QuickCommandPalette.PaletteItem(id: id, title: id, subtitle: "", icon: "x", section: .fallback,
                                                       primary: .init(title: "Run") {})
            item.placement = .fallback
            return item
        }
        let built = ["fallback.ai", "fallback.g", "fallback.n", "files.search"].map(item)
        XCTAssertEqual(QuickCommandPalette.fallbackOrder(built).map(\.id),
                       ["files.search", "fallback.g", "fallback.n", "fallback.ai"])
        XCTAssertEqual(QuickCommandPalette.fallbackOrder([item("fallback.ai")]).map(\.id), ["fallback.ai"])
        XCTAssertEqual(QuickCommandPalette.fallbackHeader(leadsResults: true, standard: "Search With"), "No Matches on This Mac")
        XCTAssertEqual(QuickCommandPalette.fallbackHeader(leadsResults: false, standard: "Search With"), "Search With")
        // Ranked rows come before the fallbacks, which keep this order.
        let ranked = QuickCommandPalette.PaletteItem(id: "app.zz", title: "zzqv91742 App", subtitle: "", icon: "x",
                                                     section: .applications, primary: .init(title: "Open") {})
        let results = QuickCommandPalette.PaletteSearch.results(for: [ranked] + QuickCommandPalette.fallbackOrder(built),
                                                                query: "zzqv91742")
        XCTAssertEqual(results.first?.id, "app.zz")
        let none = QuickCommandPalette.PaletteSearch.results(for: QuickCommandPalette.fallbackOrder(built), query: "zzqv91742")
        XCTAssertEqual(none.first?.id, "files.search", "Return searches this Mac; it never asks the AI")
    }

    // MARK: HomePod history

}
