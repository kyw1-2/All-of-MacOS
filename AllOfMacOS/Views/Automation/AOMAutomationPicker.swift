import AOMCore
import Combine
import SwiftUI

/// The automations by name, in the Automation page's order. It follows their
/// names only (9.2, re-review 15-27): each action row observed all of AOM.
struct AOMAutomationPicker: View {
    struct Option: Identifiable, Equatable {
        let id: UUID
        let name: String
    }

    @Binding var id: UUID?
    /// Kept for when it is gone.
    @Binding var name: String
    var none = "Choose…"
    @StateObject private var options = Self.options()

    private static func options() -> WorkspaceValueProjection<[Option]> {
        guard let appState = AppState.current else {
            return WorkspaceValueProjection(initial: [], publisher: Empty<[Option], Never>(), project: { $0 })
        }
        return WorkspaceValueProjection(appState) { preset, _ in
            TriggerListQuery.sorted(preset.triggers, mode: .manual).map { Option(id: $0.id, name: $0.displayName) }
        }
    }

    var body: some View {
        let options = options.value
        AOMPopUp("Automation", selection: Binding(get: { id }, set: { chosen in
            id = chosen
            name = options.first { $0.id == chosen }?.name ?? ""
        })) {
            Text(none).tag(UUID?.none)
            ForEach(options) { option in Text(option.name).tag(UUID?.some(option.id)) }
        }
        .accessibilityLabel("Automation")
    }
}
