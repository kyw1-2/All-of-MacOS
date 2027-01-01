import AppKit
import SwiftUI
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.16 (the UI/UX specification, part 13): the same work on two versions of
/// AOM, for a before and an after on one machine. It uses only what both
/// versions have, prints the middle and the 95th percentile, and has no
/// threshold: a shared runner's load isn't AOM's. Runs when `AOM_BENCH` is set.
@MainActor
final class AOM916Benchmarks: XCTestCase {
    override func setUp() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["AOM_BENCH"] != nil, "only when asked for")
    }

    private func timed(_ work: () -> Void) -> Double {
        let start = DispatchTime.now().uptimeNanoseconds
        work()
        return Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
    }

    private func report(_ label: String, _ values: [Double]) {
        let sorted = values.sorted(), machine = ProcessInfo.processInfo
        func at(_ share: Double) -> String { String(format: "%.2f", sorted[min(sorted.count - 1, Int((Double(sorted.count) * share).rounded(.up)) - 1)]) }
        print("BENCH \(label) n=\(values.count) p50=\(at(0.5)) p95=\(at(0.95)) ms os=\(machine.operatingSystemVersionString) cores=\(machine.processorCount)")
    }

    func testMachine() {
        // The same arithmetic everywhere: how the runner itself varies.
        var sum = 0.0
        report("machine-alone", (0..<40).map { _ in timed { for i in 1...400_000 { sum += Double(i).squareRoot() } } })
        XCTAssertGreaterThan(sum, 0)
    }

    func testSearchOfALongClipboardHistory() {
        let words = ["회의록 정리", "invoice December", "https://example.com/guide", "서울 출장 정산", "func makeBody()", "The quick brown fox", "주간 계획", "논문 초고 3장"]
        let entries = (0..<10_000).map { i in
            let text = "\(words[i % words.count]) \(i) " + String(repeating: words[(i / 7) % words.count] + " ", count: 6)
            return ClipboardEntry.captured(items: [[NSPasteboard.PasteboardType.string.rawValue: Data(text.utf8)]], sourceName: i.isMultiple(of: 3) ? "Notes" : "Safari",
                                           sourceBundleID: "com.example.\(i % 3)", at: Date(timeIntervalSince1970: Double(i)))
        }
        let queries = ["회의", "invoice", "9999", "출장 정산", "from:Notes 계획", "nothing at all", "quick fox", "example.com", "논문 초고", "make"]
        for query in queries { _ = entries.filter { ClipboardSearchQuery(query).matches($0, boards: []) } }
        var times: [Double] = []
        for _ in 0..<6 {
            for query in queries {
                let wanted = ClipboardSearchQuery(query)
                times.append(timed { _ = entries.filter { wanted.matches($0, boards: []) }.count })
            }
        }
        report("clipboard-search entries=10000", times)
    }

    func testTypingInTheLauncher() {
        let items = (0..<2_000).map { i in
            QuickCommandPalette.PaletteItem(id: "item.\(i)", title: ["Open Settings", "Capture Area", "화면 켜기", "Move Window Left", "Notes"][i % 5] + " \(i)", subtitle: "", icon: "circle",
                                            section: .commands, primary: .init(title: "Run") {})
        }
        var times: [Double] = []
        for _ in 0..<5 {
            for word in ["capture area 1", "화면 켜", "window left"] {
                for end in 1...word.count { times.append(timed { _ = QuickCommandPalette.PaletteSearch.results(for: items, query: String(word.prefix(end))) }) }
            }
        }
        report("launcher-key items=2000", times)
    }

    /// One press in the sidebar, until the page is laid out and drawn.
    func testGoingFromPageToPage() {
        let seen = UserDefaults.standard.object(forKey: "AOMHasSeenTutorial")
        UserDefaults.standard.set(true, forKey: "AOMHasSeenTutorial")
        defer { UserDefaults.standard.set(seen, forKey: "AOMHasSeenTutorial") }
        let state = AppState()
        state.selectedMainTab = .home
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1_320, height: 860), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: MainWindow(appState: state).environmentObject(state))
        func settle() {
            window.contentView?.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            CATransaction.flush()
            RunLoop.main.run(until: Date().addingTimeInterval(0.001))
        }
        for _ in 0..<20 { settle() }
        var first: [Double] = [], again: [Double] = []
        for round in 0..<5 {
            for tab in AOMMainTab.allCases {
                let took = timed {
                    state.selectedMainTab = tab
                    for _ in 0..<3 { settle() }
                }
                if round == 0 { first.append(took) } else { again.append(took) }
                for _ in 0..<5 { settle() }
            }
        }
        report("page-first-visit pages=\(AOMMainTab.allCases.count)", first)
        report("page-return pages=\(AOMMainTab.allCases.count)", again)
        window.contentView = nil
        window.close()
    }
}
