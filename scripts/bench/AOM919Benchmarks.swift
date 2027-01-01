import AppKit
import SwiftUI
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.19: the presses that follow a page's first visit, one line each, in
/// several orders. Like `AOM918Benchmarks` it has no threshold and isn't in the
/// test suite: the workflow copies it into `AllOfMacOSTests` of both versions.
/// Times are of the main thread, in milliseconds.
@MainActor
final class AOM919Benchmarks: XCTestCase {
    private func busy() -> Double {
        var time = timespec()
        clock_gettime(CLOCK_THREAD_CPUTIME_ID, &time)
        return Double(time.tv_sec) * 1_000 + Double(time.tv_nsec) / 1e6
    }

    private func wall() -> Double { Double(DispatchTime.now().uptimeNanoseconds) / 1e6 }
    private func turn(_ seconds: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    /// A new main window, and the presses in it.
    /// `styled`: with the thin scroll bars `AOMScrollChromePolicy` gives a window in
    /// use a tenth of a second after a click; the tests' windows aren't in use.
    private func press(_ name: String, _ tabs: [AOMMainTab], styled: Bool = false, before: ((Int) -> Void)? = nil) {
        let seen = UserDefaults.standard.object(forKey: "AOMHasSeenTutorial")
        UserDefaults.standard.set(true, forKey: "AOMHasSeenTutorial")
        defer { UserDefaults.standard.set(seen, forKey: "AOMHasSeenTutorial") }
        let state = AppState()
        state.selectedMainTab = tabs[0]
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
        for _ in 0..<20 { settle() }
        turn(0.5)
        var line: [String] = [], whole: [Double] = []
        for (index, tab) in tabs.enumerated().dropFirst() {
            before?(index)
            let start = wall(), worked = busy()
            state.selectedMainTab = tab
            settle()
            let answer = wall() - start
            for _ in 0..<5 { settle() }
            whole.append(wall() - start)
            turn(0.1)
            if styled, let content = window.contentView { AOMScrollChromePolicy.shared.attach(in: content) }
            turn(0.15)
            line.append("\(tab):\(Int(answer))/\(Int(whole.last!))/\(Int(busy() - worked))")
        }
        let sorted = whole.sorted()
        print("PRESS \(name) whole p50=\(Int(sorted[sorted.count / 2])) max=\(Int(sorted.last!)) | answer/whole/busy \(line.joined(separator: " "))")
        window.contentView = nil
        window.close()
        turn(0.3)
    }

    private var all: [AOMMainTab] { AOMMainTab.allCases }
    private var others: [AOMMainTab] { [.gestures, .snapping, .capture, .clipboard, .audio, .tools, .insights, .folderRules] }

    /// The first window of the process: all pages, and round them again.
    func testTheFirstWindow() {
        press("first-window", all + all)
        press("second-window", all + all)
    }

    /// The same with one page left out: which one do the next presses wait for?
    func testTheFirstWindowWithoutTheMenuBarPage() {
        let tabs = all.filter { $0 != .menuBar }
        press("first-window-without-menuBar", tabs + tabs)
    }

    /// The Menu Bar page second, and what comes after it.
    func testTheMenuBarPageSecond() {
        press("menuBar-second", [.home, .menuBar] + others + others)
    }

    /// The same with thin scroll bars, as in the app unless they always show.
    func testAsInTheApp() {
        press("menuBar-second-thin-bars", [.home, .menuBar] + others + others, styled: true)
    }

    /// The page's first instance, or the window's? Built again in the same
    /// window, and built first in a second window.
    func testTheMenuBarPageTwice() {
        press("menuBar-twice", [.home, .menuBar] + others + [.menuBar] + others)
    }

    func testTheMenuBarPageInASecondWindow() {
        press("first-window-without-menuBar", [.home] + others)
        press("menuBar-in-second-window", [.home, .menuBar] + others)
    }

    /// Where the time of the presses after the page goes: `sample` runs beside
    /// them. It needs a few seconds to begin, the first time more.
    func testWhereItGoesAfterTheMenuBarPage() throws {
        func sampler(_ seconds: Int, _ file: String) -> Process {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/sudo")
            process.arguments = ["-n", "sample", "\(ProcessInfo.processInfo.processIdentifier)", "\(seconds)", "1", "-mayDie", "-file", file]
            process.standardOutput = FileHandle.nullDevice; process.standardError = FileHandle.nullDevice
            return process
        }
        func wait(for process: Process) {
            let end = Date().addingTimeInterval(120)
            while process.isRunning, Date() < end { turn(0.1) }
        }
        let first = sampler(1, "/tmp/first-sample.txt")
        try first.run()
        wait(for: first)
        let second = sampler(20, "/tmp/where-after-menuBar.txt")
        press("sampled", [.home, .menuBar] + others) { index in
            guard index == 2 else { return }
            try? second.run()
            self.turn(3)
        }
        wait(for: second)
    }
}
