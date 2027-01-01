import AppKit
@testable import AllOfMacOS
import SwiftUI
import XCTest

/// 9.18 (the person's report of January 1): pressing Codex in the menu bar
/// panel drew a scroll bar beside the page and broke its proportions. The real
/// panel is opened here, a list unfolds in it, and every step of its growth is
/// looked at, as with a mouse attached (macOS's wide scroll bar).
@MainActor
final class AOM918ZPictureTests: XCTestCase {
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
        return (steps, controller.heightLimit)
    }

    private func picture(_ name: String, _ window: NSWindow) {
        guard let view = window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        let image = NSImage(size: view.bounds.size, flipped: false) { rect in
            NSColor(white: 0.93, alpha: 1).setFill(); rect.fill(); rep.draw(in: rect); return true
        }
        guard let tiff = image.tiffRepresentation, let out = NSBitmapImageRep(data: tiff),
              let data = out.representation(using: .jpeg, properties: [.compressionFactor: 0.75]) else { return }
        let text = Array(data.base64EncodedString())
        for start in stride(from: 0, to: text.count, by: 4000) { print("PROBE PIC \(name) \(String(text[start..<min(text.count, start + 4000)]))") }
    }

    func testPictures() throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let item = NSStatusBar.system.statusItem(withLength: 40), controller = AOMStatusPanelController.shared
        defer { controller.close(); NSStatusBar.system.removeStatusItem(item) }
        turn(0.3)
        let now = Date(), agents = AOMAgentUsage.cells(AOMAgentUsage.sample(now), troubles: [:], present: [], now: now)
        let account = AgentAccount(id: "0000000a", agent: .codex, name: "Codex 1", email: "me@example.com")
        let model = Model()
        model.cells = agents + AOMAgentUsage.cells(of: [account], [], states: [:], now: now)
        controller.show(Panel(model: model) { controller.contentMayHaveChanged() }, under: try XCTUnwrap(item.button))
        let window = try XCTUnwrap(NSApp.windows.first { $0.title == "AOM Menu Bar Panel" && $0.isVisible })
        turn(1)
        picture("usage-0.png", window)
        AOMAgentUsageList.wish()
        for step in 1...4 { turn(0.045); picture("usage-\(step).png", window) }
        turn(0.6); picture("usage-9.png", window)
        controller.close(); turn(0.3)
        // The real panel, as the icon opens it.
        let state = AppState()
        for page in AOMPanelPage.allCases {
            let actions = AOMMenuBarPanelActions(openWindow: {}, openSettings: {}, showAllCommands: {}, quit: {}, close: {}, resized: { controller.contentMayHaveChanged() })
            controller.show(AOMMenuBarPanel(model: AOMMenuBarPanelModel(appState: state), actions: actions, startPage: page), under: try XCTUnwrap(item.button), page: page)
            let real = try XCTUnwrap(NSApp.windows.first { $0.title == "AOM Menu Bar Panel" && $0.isVisible })
            turn(1.2); picture("real-\(page).png", real)
            controller.close(); turn(0.3)
        }
    }
}
