import AppKit
@testable import AOMCore
@testable import AllOfMacOS
import SwiftUI
import XCTest

/// 9.18 (the person's report of January 1): pressing Codex in the menu bar
/// panel drew a scroll bar beside the page and broke its proportions. The real
/// panel is opened here, a list unfolds in it, and every step of its growth is
/// looked at, as with a mouse attached (macOS's wide scroll bar).
@MainActor
final class AOM918PanelGrowthTests: XCTestCase {
    private final class Model: ObservableObject {
        @Published var rows = 0
        /// The coding agents' line, whose list a press opens.
        var cells: [AOMAgentUsage.Cell] = []
    }

    /// Where a part of the panel stands.
    private struct Mark: NSViewRepresentable {
        final class View: NSView { var name = "" }
        let name: String
        func makeNSView(context: Context) -> View { let view = View(); view.name = name; return view }
        func updateNSView(_ view: View, context: Context) {}
    }

    private struct Panel: View {
        @ObservedObject var model: Model
        let resized: () -> Void

        var body: some View {
            AOMPanelColumn(limit: AOMStatusPanelController.shared.heightLimit - AOMSpace.x3 * 2) {
                Color.clear.frame(height: 30).background(Mark(name: "bar"))
                AOMPanelScroll {
                    VStack(spacing: AOMSpace.x3) {
                        Color.gray.frame(height: 200).background(Mark(name: "tile"))
                        if !model.cells.isEmpty {
                            AOMAgentUsageLine(cells: model.cells, open: {}, refresh: {}, resized: resized)
                        }
                        ForEach(0..<model.rows, id: \.self) { _ in Color.gray.frame(height: 60).transition(.opacity) }
                        Color.gray.frame(height: 40)
                    }
                }
                Color.clear.frame(height: 24).background(Mark(name: "foot"))
            }
            .padding(AOMSpace.x3)
            .frame(width: AOMSize.menuPanelWidth, alignment: .topLeading)
            .onChange(of: model.rows) { _, _ in resized() }
        }
    }

    private struct Step { let window: CGFloat, bar: CGRect, tile: CGRect, foot: CGRect, hasScroller: Bool, takesRoom: Bool }

    override func setUp() async throws { AOMStatusPanelController.moves = { true } }
    override func tearDown() async throws { AOMStatusPanelController.moves = { !AOMMotion.systemReduceMotion } }

    private func turn(_ seconds: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    private func step(_ window: NSWindow) throws -> Step {
        let content = try XCTUnwrap(window.contentView)
        var marks: [String: CGRect] = [:], scroll: NSScrollView?
        func walk(_ view: NSView) {
            if let mark = view as? Mark.View { marks[mark.name] = mark.convert(mark.bounds, to: nil) }
            if let found = view as? NSScrollView { scroll = scroll ?? found }
            view.subviews.forEach(walk)
        }
        walk(content)
        let top = window.frame.height
        // Measured from the window's top, as it stands under the menu bar.
        func place(_ name: String) throws -> CGRect {
            let rect = try XCTUnwrap(marks[name], name)
            return CGRect(x: rect.minX, y: top - rect.maxY, width: rect.width, height: rect.height)
        }
        let view = try XCTUnwrap(scroll)
        return Step(window: top, bar: try place("bar"), tile: try place("tile"), foot: try place("foot"),
                    hasScroller: view.hasVerticalScroller && view.verticalScroller?.isHidden == false,
                    takesRoom: view.hasVerticalScroller && view.scrollerStyle == .legacy && view.contentView.frame.width < view.frame.width - 1)
    }

    /// The steps of half a second after `press`.
    private func grow(cells: [AOMAgentUsage.Cell] = [], after press: (Model) -> Void) throws -> (steps: [Step], limit: CGFloat) {
        NSApplication.shared.setActivationPolicy(.accessory)
        let item = NSStatusBar.system.statusItem(withLength: 40), controller = AOMStatusPanelController.shared
        defer { controller.close(); NSStatusBar.system.removeStatusItem(item) }
        turn(0.3)
        let model = Model()
        model.cells = cells
        controller.show(Panel(model: model) { controller.contentMayHaveChanged() }, under: try XCTUnwrap(item.button))
        let window = try XCTUnwrap(NSApp.windows.first { $0.title == "AOM Menu Bar Panel" && $0.isVisible })
        turn(AOMStatusPanelController.settleSeconds + 0.4)
        var steps = [try step(window)]
        press(model)
        for _ in 0..<50 {
            turn(0.01)
            steps.append(try step(window))
        }
        for step in steps {
            print("GROWTH window=\(Int(step.window)) bar=\(Int(step.bar.minY)) tile=\(step.tile.minX),\(Int(step.tile.minY)) w\(Int(step.tile.width)) foot=\(Int(step.foot.maxY)) scroller=\(step.hasScroller) room=\(step.takesRoom)")
        }
        let limit = controller.heightLimit
        // Once it has faded: a list of its own would still hear the next wish.
        controller.close()
        for _ in 0..<100 where window.contentView != nil { turn(0.02) }
        return (steps, limit)
    }

    private func rows(_ count: Int) -> (Model) -> Void {
        { model in AOMStatusPanelController.unfold { model.rows = count } }
    }

    /// In one piece, without a bar, and nothing above the list moves.
    private func check(_ steps: [Step]) throws {
        let first = try XCTUnwrap(steps.first), last = try XCTUnwrap(steps.last)
        for step in steps {
            XCTAssertFalse(step.hasScroller, "no scroll bar at \(step.window) of \(last.window)")
            XCTAssertEqual(step.tile.width, first.tile.width, accuracy: 0.5)
            XCTAssertEqual(step.tile.minX, first.tile.minX, accuracy: 0.5)
            XCTAssertEqual(step.tile.minY, first.tile.minY, accuracy: 1, "what stands over the list stays where it is")
            XCTAssertEqual(step.bar.minY, first.bar.minY, accuracy: 1)
            XCTAssertEqual(step.window - step.foot.maxY, first.window - first.foot.maxY, accuracy: 1, "the foot goes with the window's edge")
        }
        XCTAssertTrue(zip(steps, steps.dropFirst()).allSatisfy { $1.window >= $0.window - 0.5 }, "it only grows")
        XCTAssertGreaterThan(Set(steps.map { Int($0.window) }).count, 3, "it grows before the eyes, not at once")
    }

    func testAListUnfoldsWithoutAScrollBarAndInOnePiece() throws {
        let (steps, _) = try grow(after: rows(4))
        try check(steps)
        let first = try XCTUnwrap(steps.first), last = try XCTUnwrap(steps.last)
        XCTAssertEqual(last.window, first.window + 4 * (60 + AOMSpace.x3), accuracy: 1, "as high as what is in it")
    }

    /// The real line of agents: its list with one account of each, and with a
    /// second and a third one added.
    func testTheAgentsListOpensWithoutAScrollBar() throws {
        let now = Date(), agents = AOMAgentUsage.cells(AOMAgentUsage.sample(now), troubles: [:], present: [], now: now)
        let accounts = [AgentAccount(id: "0000000a", agent: .codex, name: "Codex 1", email: "me@example.com"),
                        AgentAccount(id: "0000000b", agent: .claude, name: "Research Group for the Long Semester", email: "lab@example.com")]
        for count in 0...accounts.count {
            let added = AOMAgentUsage.cells(of: Array(accounts.prefix(count)), [], states: [:], now: now)
            // Its own pool: what is autoreleased keeps the panel before, whose list would hear the wish.
            let (steps, limit) = try autoreleasepool { try grow(cells: agents + added) { _ in AOMAgentUsageList.wish() } }
            let first = try XCTUnwrap(steps.first), last = try XCTUnwrap(steps.last)
            XCTAssertGreaterThan(last.window, first.window + 60, "the list came, with \(count) added")
            if last.window < limit - 1 { try check(steps) } else {
                for step in steps { XCTAssertEqual(step.tile.width, first.tile.width, accuracy: 0.5); XCTAssertFalse(step.takesRoom) }
            }
        }
    }

    /// A closed panel goes with all it held: it opens dozens of times a day.
    func testAClosedPanelLeavesNothingBehind() throws {
        weak var view: NSView?
        weak var left: Model?
        try autoreleasepool {
            NSApplication.shared.setActivationPolicy(.accessory)
            let item = NSStatusBar.system.statusItem(withLength: 40), controller = AOMStatusPanelController.shared
            defer { NSStatusBar.system.removeStatusItem(item) }
            turn(0.2)
            let now = Date(), model = Model()
            model.cells = AOMAgentUsage.cells(AOMAgentUsage.sample(now), troubles: [:], present: [], now: now)
            left = model
            controller.show(Panel(model: model) { controller.contentMayHaveChanged() }, under: try XCTUnwrap(item.button))
            view = NSApp.windows.first { $0.title == "AOM Menu Bar Panel" && $0.isVisible }?.contentView
            XCTAssertNotNil(view)
            turn(0.6)
            controller.close()
        }
        for _ in 0..<100 where view != nil || left != nil { autoreleasepool { turn(0.03) } }
        XCTAssertNil(view)
        XCTAssertNil(left)
    }

    /// More than the screen has room for scrolls, and keeps its width.
    func testAPageTallerThanTheScreenScrollsAndKeepsItsWidth() throws {
        let (steps, limit) = try grow(after: rows(40))
        let first = try XCTUnwrap(steps.first), last = try XCTUnwrap(steps.last)
        XCTAssertEqual(last.window, limit, accuracy: 1)
        for step in steps {
            XCTAssertEqual(step.tile.width, first.tile.width, accuracy: 0.5)
            XCTAssertEqual(step.tile.minX, first.tile.minX, accuracy: 0.5)
            XCTAssertFalse(step.takesRoom, "the bar lies over the page")
            XCTAssertEqual(step.window - step.foot.maxY, first.window - first.foot.maxY, accuracy: 1)
        }
    }
}
