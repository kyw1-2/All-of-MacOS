import OSLog
import SwiftUI
import XCTest
@testable import AllOfMacOS

@MainActor
final class ProbeTemp: XCTestCase {
    final class Model: ObservableObject { @Published var n: Int? = 3; @Published var on = false; @Published var text = "" }

    private func warnings(since: Date) throws -> Int {
        let store = try OSLogStore(scope: .currentProcessIdentifier)
        return try store.getEntries(at: store.position(date: since), matching: NSPredicate(format: "subsystem == 'com.apple.runtime-issues'"))
            .filter { $0.date >= since && $0.composedMessage.contains("Publishing changes from within view updates") }.count
    }

    private func find<T: NSView>(_ type: T.Type, in view: NSView?) -> T? {
        guard let view else { return nil }
        return view as? T ?? view.subviews.lazy.compactMap { self.find(type, in: $0) }.first
    }

    private func host<V: View>(_ view: V) -> NSWindow {
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 360, height: 420), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view)
        window.contentView?.layoutSubtreeIfNeeded(); window.displayIfNeeded()
        return window
    }

    private func check<V: View>(_ name: String, _ view: V, _ act: (NSWindow) -> Void) async throws {
        try await Task.sleep(nanoseconds: 100_000_000)
        var start = Date()
        let window = host(view)
        try await Task.sleep(nanoseconds: 150_000_000)
        let shown = try warnings(since: start)
        try await Task.sleep(nanoseconds: 50_000_000)
        start = Date()
        act(window)
        try await Task.sleep(nanoseconds: 150_000_000)
        print("PROBE \(name) shown=\(shown) acted=\(try warnings(since: start))")
        window.contentView = nil; window.close()
    }

    struct Labels: View { @ObservedObject var m: Model; var body: some View { Text("\(m.n ?? 0) \(m.on ? 1 : 0) \(m.text)") } }
    struct Rows: View {
        @ObservedObject var m: Model
        let way: Int
        var body: some View {
            let selection: Binding<Int?> = way == 0 ? $m.n : Binding(get: { m.n }, set: { v in if way == 1 { m.n = v } else { DispatchQueue.main.async { m.n = v } } })
            let list = List(selection: selection) { ForEach(0..<4) { s in Section("F \(s)") { ForEach(0..<5) { r in Text("R \(r)").tag(Optional(s * 5 + r)) } } } }
                .listStyle(.inset(alternatesRowBackgrounds: false))
            if way == 3 { list } else { list.aomSoftSelection() }
        }
    }
    struct Seg: View {
        @ObservedObject var m: Model
        let way: Int
        var body: some View {
            let selection: Binding<Int?> = way == 0 ? $m.n : Binding(get: { m.n }, set: { v in if way == 1 { m.n = v } else { DispatchQueue.main.async { m.n = v } } })
            Picker("A", selection: selection) { ForEach(0..<4) { Text("T \($0)").tag(Optional($0)) } }.pickerStyle(.segmented)
        }
    }
    struct Switches: View {
        @ObservedObject var m: Model
        var body: some View { VStack { Toggle("On", isOn: $m.on).toggleStyle(.switch); TextField("T", text: $m.text); Labels(m: m) } }
    }

    func testWhatWarns() async throws {
        print("PROBE os \(ProcessInfo.processInfo.operatingSystemVersionString)")
        let m = Model()
        try await check("direct-model-set", Labels(m: m)) { _ in m.n = 1 }
        try await check("binding-set-from-outside", Labels(m: m)) { _ in ObservedObject(wrappedValue: m).projectedValue.n.wrappedValue = 2 }
        try await check("custom-binding-from-outside", Labels(m: m)) { _ in Binding(get: { m.n }, set: { m.n = $0 }).wrappedValue = 4 }
        for way in 0..<4 {
            m.n = 3
            try await check("list way=\(way)", Rows(m: m, way: way)) { w in
                guard let t = self.find(NSTableView.self, in: w.contentView) else { return print("PROBE no table") }
                t.selectRowIndexes([2], byExtendingSelection: false)
            }
            print("PROBE list way=\(way) selection=\(String(describing: m.n))")
        }
        for way in 0..<3 {
            m.n = 3
            try await check("segmented way=\(way)", Seg(m: m, way: way)) { w in
                guard let c = self.find(NSSegmentedControl.self, in: w.contentView) else { return print("PROBE no control") }
                c.selectedSegment = 1; c.sendAction(c.action, to: c.target)
            }
            print("PROBE segmented way=\(way) selection=\(String(describing: m.n))")
        }
        try await check("toggle", Switches(m: m)) { w in
            guard let c = self.find(NSSwitch.self, in: w.contentView) else { return print("PROBE no switch") }
            c.state = .on; c.sendAction(c.action, to: c.target)
        }
        print("PROBE toggle on=\(m.on)")
    }
}
