import OSLog
import SwiftUI
import XCTest
@testable import AllOfMacOS

/// 9.16: the log of 9.15.1 had "Publishing changes from within view updates is
/// not allowed" six times for one visit to Folder Rules. The list's own look
/// was set while SwiftUI was drawing, and the table selected its row again.
@MainActor
final class AOM916ListUpdateTests: XCTestCase {
    private final class Model: ObservableObject {
        @Published var selection: Int? = 3
    }

    private struct Rows: View {
        @ObservedObject var model: Model

        var body: some View {
            List(selection: .after(model, \.selection)) {
                ForEach(0..<4) { section in
                    Section("Folder \(section)") { ForEach(0..<5) { row in Text("Rule \(row)").tag(section * 5 + row) } }
                }
            }
            .listStyle(.inset(alternatesRowBackgrounds: false))
            .scrollContentBackground(.hidden)
            .aomSoftSelection()
        }
    }

    private struct Choices: View {
        @ObservedObject var model: Model

        var body: some View {
            AOMSegmented("List", selection: .after(model, \.selection)) { ForEach(0..<4) { Text("Tab \($0)").tag(Optional($0)) } }.labelsHidden()
        }
    }

    /// What macOS itself logs of this process since then.
    private func warnings(since: Date) throws -> Int {
        let store = try OSLogStore(scope: .currentProcessIdentifier)
        return try store.getEntries(at: store.position(date: since), matching: NSPredicate(format: "subsystem == 'com.apple.runtime-issues'"))
            .filter { $0.date >= since && $0.composedMessage.contains("Publishing changes from within view updates") }.count
    }

    private func segments(in view: NSView?) -> NSSegmentedControl? {
        guard let view else { return nil }
        return view as? NSSegmentedControl ?? view.subviews.lazy.compactMap { self.segments(in: $0) }.first
    }

    func testAPressedSegmentIsWrittenDownAfterTheUpdate() async throws {
        let model = Model(), before = Date()
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 320, height: 80), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.contentView = nil; window.close() }
        window.contentView = NSHostingView(rootView: Choices(model: model))
        window.contentView?.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        let control = try XCTUnwrap(segments(in: window.contentView))
        XCTAssertEqual(control.selectedSegment, 3)
        for index in [1, 2, 0] {
            control.selectedSegment = index
            control.sendAction(control.action, to: control.target)
            try await Task.sleep(nanoseconds: 80_000_000)
            XCTAssertEqual(model.selection, index)
            XCTAssertEqual(control.selectedSegment, index)
        }
        model.selection = 3
        try await Task.sleep(nanoseconds: 80_000_000)
        XCTAssertEqual(control.selectedSegment, 3, "a choice made elsewhere shows")
        let count = try warnings(since: before)
        print("PROBE segment-warnings \(count)")
        XCTAssertEqual(count, 0)
    }

    private func table(in view: NSView?) -> NSTableView? {
        guard let view else { return nil }
        return view as? NSTableView ?? view.subviews.lazy.compactMap { self.table(in: $0) }.first
    }

    func testAListTakesItsLookWithoutPublishingWhileItIsDrawn() async throws {
        let model = Model(), before = Date()
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 320, height: 420), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.contentView = nil; window.close() }
        for _ in 0..<3 {
            // Away and back, as from page to page.
            window.contentView = NSHostingView(rootView: Rows(model: model))
            window.contentView?.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            try await Task.sleep(nanoseconds: 120_000_000)
            let list = try XCTUnwrap(table(in: window.contentView))
            XCTAssertEqual(list.selectionHighlightStyle, .none, "AOM draws the selected row itself")
            XCTAssertFalse(list.floatsGroupRows)
            XCTAssertEqual(model.selection, 3, "what was selected stays selected")
            list.selectRowIndexes([2], byExtendingSelection: false)
            try await Task.sleep(nanoseconds: 120_000_000)
            XCTAssertEqual(model.selection, 1, "a press picks a row")
            XCTAssertEqual(list.selectedRow, 2)
            // As when the page comes back: the same table takes its look anew.
            list.floatsGroupRows = true
            list.superview?.superview?.superview?.needsLayout = true
            window.contentView?.layoutSubtreeIfNeeded()
            list.floatsGroupRows = false
            try await Task.sleep(nanoseconds: 120_000_000)
            model.selection = 3
            try await Task.sleep(nanoseconds: 80_000_000)
        }
        let count = try warnings(since: before)
        print("PROBE list-update-warnings \(count)")
        XCTAssertEqual(count, 0)
    }
}
