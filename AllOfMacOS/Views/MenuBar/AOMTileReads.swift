import SwiftUI

/// 9.4 (U16; Android's Quick Settings tiles listen only while they are seen):
/// the one rule for what the menu bar panel reads. A reading begins as its tile
/// comes on the screen and ends as it leaves, and the closing panel ends all of
/// them, whatever its views were told. So no timer runs for a tile nobody sees.
@MainActor
final class AOMTileReads {
    static let shared = AOMTileReads()
    private var ends: [String: () -> Void] = [:]

    /// The readings that run now.
    var names: [String] { ends.keys.sorted() }

    func begin(_ name: String, _ start: () -> Void, end: @escaping () -> Void) {
        guard ends[name] == nil else { return }
        ends[name] = end
        start()
    }

    func end(_ name: String) { ends.removeValue(forKey: name)?() }

    /// The panel has closed.
    func endAll() {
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
                AOMTileReads.shared.begin(name) { start(name) } end: { end(name) }
            }
            .onDisappear { AOMTileReads.shared.end("\(name) \(id)") }
    }
}
