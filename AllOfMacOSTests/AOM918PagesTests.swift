import AppKit
import SwiftUI
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.18 (AOM-PERF-02): going back to a page that is kept costs what showing it
/// costs, not what making it does.
@MainActor
final class AOM918PagesTests: XCTestCase {
    private func turn(_ seconds: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    /// Waits for what comes a frame or more after the press, on a slow Mac too.
    private func found<T>(within seconds: TimeInterval = 8, _ look: () -> T?) -> T? {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if let it = look() { return it }
            turn(0.05)
        }
        return look()
    }

    private func withWindow(_ work: (NSWindow, _ go: (AOMMainTab) -> Void) throws -> Void) throws {
        let defaults = UserDefaults.standard, seen = defaults.object(forKey: "AOMHasSeenTutorial")
        defaults.set(true, forKey: "AOMHasSeenTutorial")
        defer { defaults.set(seen, forKey: "AOMHasSeenTutorial") }
        let state = AppState()
        state.selectedMainTab = .home
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1_320, height: 860), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: MainWindow(appState: state).environmentObject(state))
        window.orderFrontRegardless()
        defer { window.contentView = nil; window.close() }
        turn(0.5)
        try work(window) { tab in
            state.selectedMainTab = tab
            turn(0.5)
        }
    }

    /// What stands in the toolbar, in order.
    private func items(_ window: NSWindow) -> [String] {
        (window.toolbar?.items ?? []).map { "\($0.itemIdentifier.rawValue) \($0.label)" }
    }

    /// The toolbar follows the page a moment later, and ends with the items of
    /// the page that is on screen, however quickly the pages were pressed.
    func testTheToolbarEndsWithThePageOnScreen() throws {
        try withWindow { window, go in
            let home = items(window)
            go(.files)
            XCTAssertNotNil(found { items(window) != home ? true : nil }, "Files brings its own")
            turn(0.3)
            let files = items(window)
            go(.audio)
            XCTAssertNotNil(found { items(window) != files ? true : nil }, "and Audio")
            turn(0.3)
            let audio = items(window)
            XCTAssertNotEqual(files.count, audio.count)
            for tab in [AOMMainTab.files, .tools, .audio, .files] { AOMNavigation.shared.selected = tab }
            turn(0.5)
            XCTAssertNotNil(found { items(window).count == files.count ? true : nil }, "\(items(window)) for \(files)")
            go(.audio)
            XCTAssertNotNil(found { items(window).count == audio.count ? true : nil }, "\(items(window)) for \(audio)")
        }
    }

    /// ⌥⌘I opens the inspector of the page on screen, never that of a kept one.
    func testAKeptPagesKeysDoNotAnswer() throws {
        let keys = ["AOMFilesInspector", "AOMCaptureInspector", "AOMAudioInspector"], defaults = UserDefaults.standard
        let before = keys.map { defaults.object(forKey: $0) }
        defer { for (key, value) in zip(keys, before) { defaults.set(value, forKey: key) } }
        try withWindow { window, go in
            for tab in [AOMMainTab.files, .capture, .audio, .home] { go(tab) }
            keys.forEach { defaults.set(true, forKey: $0) }
            turn(0.2)
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command, .option], timestamp: 0,
                                                       windowNumber: window.windowNumber, context: nil, characters: "i",
                                                       charactersIgnoringModifiers: "i", isARepeat: false, keyCode: 34))
            _ = window.performKeyEquivalent(with: event)
            turn(0.2)
            for key in keys { XCTAssertTrue(defaults.bool(forKey: key), "\(key) of a page that isn't on screen") }
        }
    }

    /// The keys don't stay in the search of a page that left.
    func testAKeptPagesSearchLetsGoOfTheKeys() throws {
        try withWindow { window, go in
            go(.tools)
            func fields(_ view: NSView) -> [NSView] { (view is AOMToolbarSearchField.Field ? [view] : []) + view.subviews.flatMap(fields) }
            let frame = try XCTUnwrap(window.contentView?.superview)
            let search = try XCTUnwrap(found { fields(frame).first { !$0.isHiddenOrHasHiddenAncestor } }, "the page's search field")
            window.makeFirstResponder(search)
            turn(0.1)
            XCTAssertTrue((window.firstResponder as? NSText)?.isFieldEditor == true, "typing in it")
            go(.home)
            XCTAssertNotNil(found { (window.firstResponder as? NSText)?.isFieldEditor == true ? nil : true }, "still typing in it")
        }
    }
}
