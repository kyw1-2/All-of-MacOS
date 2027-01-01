import AppKit
import SwiftUI
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.18 (the stutter): the same work on two versions of AOM, for a before and
/// an after on one machine. Like `AOM916Benchmarks` it uses only what both
/// have, has no threshold and isn't in the test suite: the workflow copies it
/// into `AllOfMacOSTests` of both versions. Times are of the main thread, in
/// milliseconds: what it was busy with is what a person feels.
@MainActor
final class AOM918Benchmarks: XCTestCase {
    /// What the main thread itself has worked, without what it waited for.
    private func busy() -> Double {
        var time = timespec()
        clock_gettime(CLOCK_THREAD_CPUTIME_ID, &time)
        return Double(time.tv_sec) * 1_000 + Double(time.tv_nsec) / 1e6
    }

    private func wall() -> Double { Double(DispatchTime.now().uptimeNanoseconds) / 1e6 }

    private func report(_ label: String, _ values: [Double]) {
        let sorted = values.sorted()
        guard !sorted.isEmpty else { return }
        func at(_ share: Double) -> String { String(format: "%.1f", sorted[min(sorted.count - 1, Int((Double(sorted.count) * share).rounded(.up)) - 1)]) }
        print("BENCH \(label) n=\(values.count) p50=\(at(0.5)) p95=\(at(0.95)) max=\(at(1))")
    }

    /// What the process holds, in megabytes, as Activity Monitor counts it.
    private func held() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let read = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return read == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : 0
    }

    private func turn(_ seconds: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    func testAMachine() {
        var sum = 0.0
        report("machine-alone", (0..<40).map { _ in
            let start = busy()
            for i in 1...400_000 { sum += Double(i).squareRoot() }
            return busy() - start
        })
        XCTAssertGreaterThan(sum, 0)
    }

    /// One press in the sidebar: the first visits, going to and fro between two
    /// pages, and round all of them, where a page may have been let go.
    func testGoingFromPageToPage() {
        let seen = UserDefaults.standard.object(forKey: "AOMHasSeenTutorial")
        UserDefaults.standard.set(true, forKey: "AOMHasSeenTutorial")
        defer { UserDefaults.standard.set(seen, forKey: "AOMHasSeenTutorial") }
        let state = AppState()
        state.selectedMainTab = .home
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1_320, height: 860), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: MainWindow(appState: state).environmentObject(state))
        window.orderFrontRegardless()
        func settle() {
            window.contentView?.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            CATransaction.flush()
            turn(0.001)
        }
        /// Until the press shows something, and until the page stands whole.
        func go(to tab: AOMMainTab) -> (answer: Double, whole: Double, busy: Double) {
            let start = wall(), worked = busy()
            state.selectedMainTab = tab
            settle()
            let answer = wall() - start
            for _ in 0..<5 { settle() }
            let whole = wall() - start
            turn(0.25)
            return (answer, whole, busy() - worked)
        }
        for _ in 0..<20 { settle() }
        var first: [(Double, Double, Double)] = []
        for tab in AOMMainTab.allCases {
            let took = go(to: tab)
            first.append((took.answer, took.whole, took.busy))
            print("PAGE first \(tab) answer=\(Int(took.answer)) whole=\(Int(took.whole)) busy=\(Int(took.busy))")
        }
        report("page-first answer", first.map(\.0)); report("page-first whole", first.map(\.1)); report("page-first busy", first.map(\.2))
        var fro: [(Double, Double, Double)] = []
        for pair in [(AOMMainTab.home, AOMMainTab.clipboard), (.capture, .audio), (.tools, .menuBar)] {
            _ = go(to: pair.0); _ = go(to: pair.1)
            for _ in 0..<4 {
                for tab in [pair.0, pair.1] { let took = go(to: tab); fro.append((took.answer, took.whole, took.busy)) }
            }
        }
        report("page-to-and-fro answer", fro.map(\.0)); report("page-to-and-fro whole", fro.map(\.1)); report("page-to-and-fro busy", fro.map(\.2))
        var round: [(Double, Double, Double)] = []
        for _ in 0..<3 {
            for tab in AOMMainTab.allCases { let took = go(to: tab); round.append((took.answer, took.whole, took.busy)) }
        }
        turn(2)
        report("page-round held-MB", [held()])
        // The window taken away and shown again, as from the menu bar.
        var back: [Double] = []
        for _ in 0..<8 {
            window.orderOut(nil)
            turn(0.3)
            let start = busy()
            window.orderFrontRegardless()
            for _ in 0..<6 { settle() }
            back.append(busy() - start)
        }
        report("window-again busy", back)
        report("page-round answer", round.map(\.0)); report("page-round whole", round.map(\.1)); report("page-round busy", round.map(\.2))
        window.contentView = nil
        window.close()
    }

    /// A click on AOM's icon: until the panel is on the screen, and all the main
    /// thread does in the second after the click.
    func testOpeningThePanel() throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        defer { NSStatusBar.system.removeStatusItem(item) }
        item.button?.title = "AOM"
        turn(0.3)
        let button = try XCTUnwrap(item.button)
        let state = AppState(), controller = AOMStatusPanelController.shared
        for page in AOMPanelPage.allCases {
            var shown: [Double] = [], worked: [Double] = [], fits: [Double] = []
            for _ in 0..<12 {
                var asked = 0.0
                let start = wall(), before = busy()
                let model = AOMMenuBarPanelModel(appState: state)
                let actions = AOMMenuBarPanelActions(openWindow: {}, openSettings: {}, showAllCommands: {}, quit: {}, close: { controller.close() },
                                                     resized: { asked += 1; controller.fitToContent() })
                controller.show(AOMMenuBarPanel(model: model, actions: actions, startPage: page), under: button)
                CATransaction.flush()
                shown.append(wall() - start)
                turn(1)
                worked.append(busy() - before)
                fits.append(asked)
                controller.close()
                turn(0.3)
            }
            report("panel-open \(page) shown", shown); report("panel-open \(page) busy-1s", worked); report("panel-open \(page) fits", fits)
        }
    }

    /// The words beside AOM's icon, where a reading moves and the rings stand.
    func testAReadingBesideTheIcon() throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        defer { NSStatusBar.system.removeStatusItem(item) }
        let button = try XCTUnwrap(item.button), font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
        button.font = font
        let rings = [AgentRing(agent: .claude, percent: 41), AgentRing(agent: .codex, percent: 12), AgentRing(agent: .antigravity, percent: 3)]
        turn(0.3)
        var compose: [Double] = [], whole: [Double] = []
        for i in 0..<120 {
            let start = busy()
            let text = AOMAgentRings.compose(live: nil, tokens: [(.agentLimits, AOMAgentRings.mark)], pinned: "\(10 + i % 80)%", count: rings.count, font: font).text
            let title = AOMAgentRings.title(text, rings: rings, font: font)
            compose.append(busy() - start)
            button.attributedTitle = title
            turn(0.05)
            whole.append(busy() - start)
        }
        report("icon-words made", compose); report("icon-words made and drawn", whole)
    }
}
