import AppKit
import XCTest
import AOMCore
@testable import AllOfMacOS

/// 7.56 (audit, 2026-12-14): what the windows do, not what their source
/// says — a closing window gives input back at once, scroll bars follow
/// "Show scroll bars: Always", a scroll chrome styles its own scroll view,
/// and the menu bar panel opens on the icon's display, under the icon.
@MainActor
final class AOM756Tests: XCTestCase {
    /// A window whose showing is tracked here, so the test needs no display.
    private final class ProbeWindow: NSWindow {
        var shown = false
        override var isVisible: Bool { shown }
        override func orderFrontRegardless() { shown = true }
        override func makeKeyAndOrderFront(_ sender: Any?) { shown = true }
        override func orderOut(_ sender: Any?) { shown = false }
    }

    private func probe() -> ProbeWindow {
        ProbeWindow(contentRect: NSRect(x: 0, y: 0, width: 120, height: 80), styleMask: [.borderless], backing: .buffered, defer: true)
    }

    private func settle(_ seconds: TimeInterval) {
        let over = expectation(description: "settled")
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { over.fulfill() }
        wait(for: [over], timeout: seconds + 2)
    }

    func testAClosingWindowLeavesAtOnceSoClicksAndKeysGoBack() {
        let window = probe()
        AOMHUDWindow.present(window, makeKey: true)
        XCTAssertTrue(window.isVisible)
        XCTAssertEqual(window.animationBehavior, .none, "our fade in, without the system's on top")
        AOMHUDWindow.dismiss(window)
        XCTAssertFalse(window.isVisible, "out of the screen list before any fade")
        XCTAssertEqual(window.animationBehavior, .utilityWindow, "the window server fades its last image")
    }

    func testCleanUpWaitsForTheFadeAndSkipsAWindowShownAgain() {
        let window = probe()
        AOMHUDWindow.present(window)
        var done = 0
        AOMHUDWindow.dismiss(window) { done += 1 }
        XCTAssertEqual(done, 0, "the image is still fading")
        settle(AOMHUDWindow.fadeOut + 0.15)
        XCTAssertEqual(done, 1)

        var again = 0
        AOMHUDWindow.dismiss(window) { again += 1 }
        XCTAssertEqual(again, 1, "not showing: at once")

        AOMHUDWindow.present(window)
        var reshown = 0
        AOMHUDWindow.dismiss(window) { reshown += 1 }
        AOMHUDWindow.present(window)
        settle(AOMHUDWindow.fadeOut + 0.15)
        XCTAssertEqual(reshown, 0, "shown again during the fade: its clean-up must not run")
        XCTAssertTrue(window.isVisible)
    }

    func testScrollBarsFollowTheAlwaysSetting() {
        XCTAssertTrue(AOMScrollBars.alwaysShown("Always"))
        XCTAssertFalse(AOMScrollBars.alwaysShown("WhenScrolling"))
        XCTAssertFalse(AOMScrollBars.alwaysShown("Automatic"))
        XCTAssertFalse(AOMScrollBars.alwaysShown(nil), "unset is Automatic")

        let quiet = NSScrollView()
        quiet.hasVerticalScroller = true
        quiet.scrollerStyle = .legacy
        AOMScrollBars.apply(to: quiet, hide: true, alwaysShown: false)
        XCTAssertEqual(quiet.scrollerStyle, .overlay)
        XCTAssertTrue(quiet.autohidesScrollers)
        XCTAssertFalse(quiet.hasVerticalScroller, "a strip without a scroller")

        let always = NSScrollView()
        always.hasVerticalScroller = true
        always.scrollerStyle = .overlay
        AOMScrollBars.apply(to: always, alwaysShown: true)
        XCTAssertEqual(always.scrollerStyle, NSScroller.preferredScrollerStyle, "the system's style, not a forced overlay")
        XCTAssertTrue(always.hasVerticalScroller, "\"Always\" keeps a list's scroller")

        let strip = NSScrollView()
        strip.hasHorizontalScroller = true
        AOMScrollBars.apply(to: strip, hide: true, alwaysShown: true)
        XCTAssertFalse(strip.hasHorizontalScroller, "a strip has no room for a bar, Always or not")
    }

    func testTheChromeStylesItsOwnScrollViewOnly() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 400), styleMask: [.borderless],
                              backing: .buffered, defer: true)
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 400))
        window.contentView = root
        func scroll() -> NSScrollView {
            let view = NSScrollView(frame: NSRect(x: 0, y: 0, width: 200, height: 200))
            view.hasVerticalScroller = true
            view.scrollerStyle = .legacy
            view.documentView = NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 600))
            return view
        }
        let outer = scroll(), inner = scroll(), neighbour = scroll()
        root.addSubview(outer)
        root.addSubview(neighbour)
        outer.documentView?.addSubview(inner)
        inner.documentView?.addSubview(NativeScrollChrome.ScrollChromeView(mode: .hidden))
        // Beside the scroll views, inside none: 7.55 styled the first one it found.
        root.addSubview(NativeScrollChrome.ScrollChromeView(mode: .hidden))
        settle(0.1)
        XCTAssertFalse(inner.hasVerticalScroller, "its own scroll view")
        for other in [outer, neighbour] {
            XCTAssertTrue(other.hasVerticalScroller, "not the one around it, nor a neighbour")
            XCTAssertEqual(other.scrollerStyle, .legacy)
        }
    }

    func testThePanelsRoomIsMeasuredFromTheIcon() {
        let icon = CGRect(x: 1300, y: 944, width: 30, height: 38)
        let menuBarShown = CGRect(x: 0, y: 0, width: 1512, height: 944)
        XCTAssertEqual(AOMStatusPanelController.maxHeight(visible: menuBarShown, under: icon), 930)
        // Menu bar hidden (full screen, auto-hide): the visible frame is the whole display.
        let menuBarHidden = CGRect(x: 0, y: 0, width: 1512, height: 982)
        XCTAssertEqual(AOMStatusPanelController.maxHeight(visible: menuBarHidden, under: icon), 930,
                       "still under the icon, never over the menu bar")
        XCTAssertEqual(AOMStatusPanelController.maxHeight(visible: menuBarHidden), 968, "no icon: the visible frame")
        XCTAssertEqual(AOMStatusPanelController.maxHeight(visible: .zero), 560, "no screen: the cap itself")
        XCTAssertEqual(AOMMenuBarCraftPanel.bodyLimit, AOMStatusPanelController.shared.heightLimit - 140,
                       "the body scrolls by the height the window is held to")
    }

    func testThePanelOpensOnTheIconsDisplay() throws {
        let screen = try XCTUnwrap(NSScreen.screens.first, "no display on this runner")
        let icon = CGRect(x: screen.frame.midX, y: screen.frame.maxY - 30, width: 24, height: 24)
        XCTAssertTrue(AOMStatusPanelController.iconScreen(nil, anchor: icon) === screen, "the display holding the icon")
        XCTAssertTrue(AOMStatusPanelController.iconScreen(nil, anchor: .null,
                                                         pointer: CGPoint(x: screen.frame.midX, y: screen.frame.midY)) === screen,
                      "no icon frame: the pointer's display")
        XCTAssertNil(AOMStatusPanelController.iconScreen(nil, anchor: icon, screens: []))
    }
}
