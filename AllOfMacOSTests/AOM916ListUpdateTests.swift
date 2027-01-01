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
            List(selection: $model.selection) {
                ForEach(0..<4) { section in
                    Section("Folder \(section)") { ForEach(0..<5) { row in Text("Rule \(row)").tag(section * 5 + row) } }
                }
            }
            .listStyle(.inset(alternatesRowBackgrounds: false))
            .scrollContentBackground(.hidden)
            .aomSoftSelection()
        }
    }

    /// What macOS itself logs of this process since then.
    private func warnings(since: Date) throws -> Int {
        let store = try OSLogStore(scope: .currentProcessIdentifier)
        return try store.getEntries(at: store.position(date: since), matching: NSPredicate(format: "subsystem == 'com.apple.runtime-issues'"))
            .filter { $0.composedMessage.contains("Publishing changes from within view updates") }.count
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
        }
        let count = try warnings(since: before)
        print("PROBE list-update-warnings \(count)")
        XCTAssertEqual(count, 0)
    }
}
