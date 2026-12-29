import AOMCore
import Foundation

/// 9.5: the Copy Rules, in their order: the first that is for a copy is used.
/// Without one nothing is looked at.
@MainActor
final class CopyRuleStore: ObservableObject {
    static let shared = CopyRuleStore()
    nonisolated static let defaultsKey = "AOMCopyRules"

    @Published private(set) var rules: [CopyRule]
    /// The Copy Rules sheet on the Clipboard page.
    @Published var showsSheet = false
    private let defaults: UserDefaults
    private var changes: NSObjectProtocol?
    let recipe: @MainActor (UUID) -> PasteRecipe?
    /// Starts an automation with the copy in its variables; false when it is
    /// off or gone.
    let run: @MainActor (_ id: UUID, _ variables: [(name: String, value: String)], _ finished: @escaping (Bool) -> Void) -> Bool

    init(defaults: UserDefaults = .standard,
         recipe: @escaping @MainActor (UUID) -> PasteRecipe? = { PasteRecipeStore.shared.library.recipe($0) },
         run: @escaping @MainActor (UUID, [(name: String, value: String)], @escaping (Bool) -> Void) -> Bool = { AOMAppHooks.runAutomation($0, $1, $2) }) {
        (self.defaults, self.recipe, self.run) = (defaults, recipe, run)
        rules = Self.saved(in: defaults)
        // One put back from a backup or from Changed Settings.
        changes = NotificationCenter.default.addObserver(forName: .aomSettingChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let saved = Self.saved(in: self.defaults)
                if saved != self.rules { self.rules = saved }
            }
        }
    }

    deinit { if let changes { NotificationCenter.default.removeObserver(changes) } }

    private static func saved(in defaults: UserDefaults) -> [CopyRule] {
        defaults.data(forKey: defaultsKey).flatMap { try? JSONDecoder().decode([CopyRule].self, from: $0) } ?? []
    }

    func save(_ next: [CopyRule]) {
        rules = next
        if next.isEmpty {
            defaults.removeObject(forKey: Self.defaultsKey)
        } else if let data = try? JSONEncoder().encode(next) {
            defaults.set(data, forKey: Self.defaultsKey)
        }
    }

#if DEBUG || AOM_INTERNAL_PREVIEWS
    func showForPreview(_ rules: [CopyRule]) { self.rules = rules }
#endif
}
