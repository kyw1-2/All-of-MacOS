import SwiftUI

/// Settings is deliberately a list editor, not a second launcher. A hidden
/// command or missing app remains removable without resolving or opening it.
struct LauncherFavoritesRow: View {
    @ObservedObject private var store = LauncherFavorites.shared
    @State private var managing = false

    var body: some View {
        HubRowShell(icon: "star", tint: .secondary, title: "Launcher favorites",
                    subtitle: store.ids.isEmpty ? "Star an app or command in the launcher."
                    : "Reorder or remove saved apps and commands.") {
            Button("Manage…") { managing = true }
                .accessibilityLabel("Manage launcher favorites")
                .disabled(store.ids.isEmpty)
        }
        .sheet(isPresented: $managing) {
            LauncherFavoritesManager(store: store)
        }
    }
}

private struct LauncherFavoritesManager: View {
    @ObservedObject var store: LauncherFavorites
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let entries = store.saved
        VStack(alignment: .leading, spacing: AOMSpace.x3) {
            Text("Launcher Favorites")
                .font(.title3.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            if entries.isEmpty {
                ContentUnavailableView("No Favorites", systemImage: "star",
                                       description: Text("Star an app or command in the launcher."))
            } else {
                Text("All saved items appear here, even when unavailable in the launcher.")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                List(entries) { entry in
                    HStack(spacing: AOMSpace.x2) {
                        VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                            Text(entry.title).lineLimit(1).truncationMode(.middle)
                            if let folder = entry.folder {
                                Text(folder).font(.callout).foregroundStyle(.secondary)
                                    .lineLimit(1).truncationMode(.middle)
                            }
                        }
                        .help(entry.name)
                        .accessibilityElement(children: .combine)
                        Spacer(minLength: AOMSpace.x1)
                        AOMIconButton("arrow.up", label: "Move \(entry.name) up") {
                            store.manage(entry, .up)
                        }
                        .disabled(entry.id == entries.first?.id)
                        AOMIconButton("arrow.down", label: "Move \(entry.name) down") {
                            store.manage(entry, .down)
                        }
                        .disabled(entry.id == entries.last?.id)
                        AOMIconButton("minus.circle", label: "Remove \(entry.name) from Favorites") {
                            store.manage(entry, .remove)
                        }
                    }
                    .padding(.vertical, AOMSpace.x1)
                }
                .aomListWell()
                .accessibilityLabel("Saved apps and commands")
            }
            HStack {
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
                    .aomPrimaryButton()
            }
        }
        .padding(AOMSpace.x5)
        .frame(width: 484, height: 376)
        .onExitCommand { dismiss() }
    }
}
