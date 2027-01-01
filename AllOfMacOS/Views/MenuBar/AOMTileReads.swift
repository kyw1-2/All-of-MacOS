import SwiftUI

/// 9.4 (U16; Android's Quick Settings tiles listen only while they are seen):
/// the one rule for what the menu bar panel reads. A reading begins as its tile
/// comes on the screen and ends as it leaves, and the closing panel ends all of
/// them, whatever its views were told. So no timer runs for a tile nobody sees.
@MainActor
final class AOMTileReads {
    static let shared = AOMTileReads()
    private var ends: [String: () -> Void] = [:]
    /// Tiles that have come, and whose readings haven't begun.
    private var waiting: [String: Task<Void, Never>] = [:]
    /// 9.18 (AOM-UX-03): the page is drawn first. What a reading found went
    /// into the page while it was still being laid out.
    static let settles: Duration = .milliseconds(100)

    /// The readings that run now.
    var names: [String] { ends.keys.sorted() }

    func begin(_ name: String, _ start: () -> Void, end: @escaping () -> Void) {
        guard ends[name] == nil else { return }
        ends[name] = end
        start()
    }

    /// Begins once the page has settled, unless its tile is gone by then.
    func beginSoon(_ name: String, _ start: @escaping @MainActor () -> Void, end: @escaping () -> Void) {
        guard ends[name] == nil, waiting[name] == nil else { return }
        waiting[name] = Task { [weak self] in
            try? await Task.sleep(for: Self.settles)
            guard !Task.isCancelled, let self else { return }
            waiting[name] = nil
            begin(name, start, end: end)
        }
    }

    func end(_ name: String) {
        waiting.removeValue(forKey: name)?.cancel()
        ends.removeValue(forKey: name)?()
    }

    /// The panel has closed.
    func endAll() {
        waiting.values.forEach { $0.cancel() }
        waiting = [:]
        let all = ends.values
        ends = [:]
        all.forEach { $0() }
    }
}

extension View {
    /// Reads while this tile is seen. `start` and `end` are given a name of
    /// this one view, so that two of a kind don't end each other's.
    func aomTileReads(_ name: String, _ start: @escaping @MainActor (String) -> Void, end: @escaping @MainActor (String) -> Void) -> some View {
        modifier(AOMTileReading(name: name, start: start, end: end))
    }
}

private struct AOMTileReading: ViewModifier {
    let name: String
    let start: @MainActor (String) -> Void
    let end: @MainActor (String) -> Void
    @State private var id = UUID().uuidString

    func body(content: Content) -> some View {
        content
            .onAppear {
                let name = "\(name) \(id)"
                AOMTileReads.shared.beginSoon(name) { start(name) } end: { end(name) }
            }
            .onDisappear { AOMTileReads.shared.end("\(name) \(id)") }
    }
}
