import AppKit
@testable import AOMCore
@testable import AllOfMacOS
import SwiftUI
import XCTest

/// 9.19: with a mouse attached macOS's scroll bar is 17 pt wide and takes them
/// from the page. A page about as high as its window became narrower with the
/// bar, its lazy column guessed a lower height, the bar went, and so on without
/// an end: every press in the main window took seconds once the Menu Bar page
/// had been opened. These pages are looked at with the wide bar (GitHub's
/// machines have it, a Mac with only a trackpad doesn't).
@MainActor
final class AOM919PageWidthTests: XCTestCase {
    private struct Mark: NSViewRepresentable {
        final class View: NSView {}
        func makeNSView(context: Context) -> View { View() }
        func updateNSView(_ view: View, context: Context) {}
    }

    /// A page of sections this high, the first with words that break anew when
    /// the page becomes narrower.
    private struct Page: View {
        let heights: [CGFloat]
        var body: some View {
            AOMPage(spacing: AOMSpace.x4) {
                Text(String(repeating: "A section's words, as long as a page's are. ", count: 8)).background(Mark())
                ForEach(heights.indices, id: \.self) { index in
                    Color.gray.frame(maxWidth: .infinity).frame(height: heights[index])
                }
            }
        }
    }

    private func turn(_ seconds: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    private func show(_ page: some View, _ body: (NSWindow, NSScrollView) throws -> Void) throws {
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1_024, height: 900), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: page)
        window.orderFrontRegardless()
        defer { window.contentView = nil; window.close() }
        window.contentView?.layoutSubtreeIfNeeded()
        turn(0.1)
        try body(window, try XCTUnwrap(first(NSScrollView.self, in: window.contentView)))
    }

    private func first<V: NSView>(_ kind: V.Type, in view: NSView?) -> V? {
        guard let view else { return nil }
        if let found = view as? V { return found }
        return view.subviews.lazy.compactMap { self.first(kind, in: $0) }.first
    }

    private func set(_ window: NSWindow, _ height: CGFloat) {
        window.setContentSize(CGSize(width: 1_024, height: height))
        for _ in 0..<3 { window.contentView?.layoutSubtreeIfNeeded(); window.displayIfNeeded(); turn(0.005) }
    }

    /// Every window height around the page's own: the page takes its place and stays there.
    func testAPageAsHighAsItsWindowComesToRest() throws {
        for heights in [[24, 32, 460], [460, 24, 32], [60, 200, 300, 40], [30, 30, 30, 30, 420]] as [[CGFloat]] {
            try show(Page(heights: heights)) { window, scroll in
                let document = try XCTUnwrap(scroll.documentView)
                set(window, 300)
                scroll.contentView.scroll(to: CGPoint(x: 0, y: 10_000))
                set(window, 301)
                let whole = document.frame.height
                var changes = 0
                let tokens = [document, scroll.contentView].map { view in
                    view.postsFrameChangedNotifications = true
                    return NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: view, queue: nil) { _ in changes += 1 }
                }
                defer { tokens.forEach(NotificationCenter.default.removeObserver) }
                var line: [String] = [], worst = 0
                for height in stride(from: whole + 12, through: whole - 160, by: -4) {
                    changes = 0
                    set(window, height)
                    worst = max(worst, changes)
                    line.append("\(Int(height)):\(changes)")
                }
                print("REST \(heights.map { Int($0) }) whole=\(Int(whole)) style=\(scroll.scrollerStyle.rawValue) \(line.joined(separator: " "))")
                XCTAssertLessThanOrEqual(worst, 12, "the page \(heights) is laid out again and again")
            }
        }
    }

    /// The same width and place with the bar and without, and the bar over the margin.
    func testAPageIsAsWideWithAScrollBarAsWithout() throws {
        try show(Page(heights: [200, 200])) { window, scroll in
            let words = try XCTUnwrap(first(Mark.View.self, in: window.contentView))
            set(window, 900)
            let without = words.convert(words.bounds, to: nil)
            XCTAssertNotEqual(scroll.verticalScroller?.isHidden, false, "the page fits")
            set(window, 300)
            let with = words.convert(words.bounds, to: nil)
            XCTAssertEqual(with.minX, without.minX, accuracy: 0.5)
            XCTAssertEqual(with.width, without.width, accuracy: 0.5)
            if scroll.scrollerStyle == .legacy { XCTAssertLessThan(scroll.contentView.frame.width, 1_020, "the bar is there") }
            XCTAssertGreaterThan(scroll.documentView?.frame.height ?? 0, 400, "and the page scrolls")
        }
        XCTAssertGreaterThanOrEqual(AOMSpace.pageMargin, NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy),
                                    "the bar lies over the margin, never over the page's words")
    }

    /// "Show scroll bars: Always": the bar has its room from the start.
    func testTheBarThatAlwaysShowsHasItsOwnRoom() throws {
        struct Strip: View {
            let alwaysShown: Bool
            var body: some View {
                GeometryReader { room in
                    ScrollView { Color.gray.background(Mark()).frame(height: 600).aomSteadyWidth(in: room.size.width, alwaysShown: alwaysShown) }
                }
            }
        }
        let bar = NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy)
        for (always, width) in [(false, 1_024), (true, 1_024 - bar)] {
            try show(Strip(alwaysShown: always)) { window, _ in
                let mark = try XCTUnwrap(first(Mark.View.self, in: window.contentView))
                for height in [900, 300] as [CGFloat] {
                    set(window, height)
                    let frame = mark.convert(mark.bounds, to: nil)
                    XCTAssertEqual(frame.minX, 0, accuracy: 0.5)
                    XCTAssertEqual(frame.width, width, accuracy: 0.5)
                }
            }
        }
    }
}
