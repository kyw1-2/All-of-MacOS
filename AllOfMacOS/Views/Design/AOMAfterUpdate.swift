import SwiftUI

/// 9.16: macOS 27 hands over a list's row and a pressed segment in the middle
/// of a view update. A model that published it there had macOS log "Publishing
/// changes from within view updates is not allowed, this will cause undefined
/// behavior": six times for one visit to Folder Rules, whose list takes its
/// look again as it comes back, and for each press in the Homebrew window. A
/// choice a model keeps goes through one of these, and is written down on the
/// next turn. Measured by `AOM916ListUpdateTests` with macOS's own log; a
/// binding made with `$model.choice` and only set later still warns.
extension Binding {
    /// `$model.choice`, written to the model itself and only when it is another.
    @MainActor static func after<Model: AnyObject>(_ model: Model, _ path: ReferenceWritableKeyPath<Model, Value>) -> Binding where Value: Equatable {
        Binding(get: { model[keyPath: path] }, after: { new in
            if model[keyPath: path] != new { model[keyPath: path] = new }
        })
    }

    /// The same for a choice that does more than being kept.
    @MainActor init(get: @escaping @MainActor () -> Value, after set: @escaping @MainActor (Value) -> Void) {
        self.init(get: { get() }, set: { new in DispatchQueue.main.async { set(new) } })
    }
}
