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

    /// The toolbar's items that can be seen.
    @available(macOS 15.0, *)
    private func shown(_ window: NSWindow) -> [NSToolbarItem] { (window.toolbar?.items ?? []).filter { !$0.isHidden } }

    func testAKeptPageKeepsItsToolbarItems() throws {
        guard #available(macOS 15.0, *) else { throw XCTSkip("Items are hidden since macOS 15") }
        try withWindow { window, go in
            go(.files)
            let files = shown(window)
            go(.audio)
            let audio = shown(window)
            XCTAssertFalse(audio.isEmpty)
            XCTAssertNotEqual(files.map(ObjectIdentifier.init), audio.map(ObjectIdentifier.init), "each page has its own")
            go(.files)
            XCTAssertEqual(shown(window).map(ObjectIdentifier.init), files.map(ObjectIdentifier.init), "the same ones again, not new ones")
            go(.audio)
            XCTAssertEqual(shown(window).map(ObjectIdentifier.init), audio.map(ObjectIdentifier.init))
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

    /// Words go on into the page on screen, not into a search that left with its page.
    func testAKeptPagesSearchLetsGoOfTheKeys() throws {
        try withWindow { window, go in
            go(.tools)
            func fields(_ view: NSView) -> [NSView] { (view is AOMToolbarSearchField.Field ? [view] : []) + view.subviews.flatMap(fields) }
            let frame = try XCTUnwrap(window.contentView?.superview)
            let search = try XCTUnwrap(fields(frame).first { !$0.isHiddenOrHasHiddenAncestor }, "the page's search field")
            window.makeFirstResponder(search)
            turn(0.1)
            go(.home)
            if let editor = window.firstResponder as? NSText { XCTAssertFalse(editor.isFieldEditor, "still typing in \(String(describing: editor.delegate))") }
        }
    }
}
