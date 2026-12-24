import AppKit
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
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .onAppear { if LauncherFavoritesPreview.managing { managing = true } }
#endif
        .aomSheet(isPresented: $managing) {
            LauncherFavoritesManager(store: store)
        }
    }
}

private struct LauncherFavoritesManager: View {
    @ObservedObject var store: LauncherFavorites
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var switches = AOMModuleSwitches.shared
    @State private var listedApps: Set<String>?

    init(store: LauncherFavorites) { self.store = store }

    /// Share the launcher's last complete catalog. Never stat a path from
    /// preferences or start a scan just to display a command-only list.
    private func refreshApps() {
        guard store.ids.contains(where: { $0.hasPrefix("app.") }) else { return }
#if DEBUG || AOM_INTERNAL_PREVIEWS
        if LauncherFavoritesPreview.managing { listedApps = []; return }
#endif
        guard let snapshot = PaletteApplications.current() else { return }
        let running = NSWorkspace.shared.runningApplications.compactMap {
            $0.activationPolicy == .regular && !$0.isTerminated ? $0.bundleURL : nil
        }
        let available = PaletteApplications.merged(snapshot.apps, running: running, known: snapshot.known)
        listedApps = Set(available.map { "app.\($0.url.path)" })
    }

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
                Text("Removing a favorite keeps the app or command.")
                    .font(.callout).foregroundStyle(.aomGuide)
                    .fixedSize(horizontal: false, vertical: true)
                ScrollView {
                    AOMReorderStack(items: entries, name: \.name, move: { store.manage(entries[$0], .move(to: $1)) }) { entry, _, handle in
                        let reason = entry.reason(listedApps: listedApps, switches: switches)
                        HStack(spacing: AOMSpace.x2) {
                            handle
                            VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                                Text(entry.title).lineLimit(1).truncationMode(.middle)
                                if let folder = entry.folder {
                                    Text(folder).font(.callout).foregroundStyle(.aomGuide)
                                        .lineLimit(1).truncationMode(.middle)
                                }
                            }
                            .help(entry.name)
                            .accessibilityElement(children: .combine)
                            Spacer(minLength: AOMSpace.x1)
                            if let reason {
                                Text(reason)
                                    .font(.callout).foregroundStyle(.aomGuide)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .layoutPriority(1)
                            }
                            AOMIconButton("minus.circle", label: "Remove \(entry.name) from Favorites") {
                                store.manage(entry, .remove)
                            }
                        }
                        .padding(.vertical, AOMSpace.x1)
                        .padding(.horizontal, AOMSpace.x2)
                        .frame(minHeight: AOMSize.listRowDouble)
                        .aomActionMenu(ring: AOMRadius.well) { handle.actions(remove: "Remove from Favorites") { store.manage(entry, .remove) } }
#if DEBUG || AOM_INTERNAL_PREVIEWS
                        .aomPreviewSection(LauncherFavoritesPreview.managing && entry.id == LauncherFavoritesPreview.unavailable
                                           ? "launcher.favoriteUnavailable" : "", ["reason": reason ?? "", "count": entries.count])
#endif
                    }
                    .padding(AOMSpace.x1)
                }
                .scrollIndicators(.aomQuiet)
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
        .onAppear { refreshApps() }
        .onReceive(NotificationCenter.default.publisher(for: PaletteApplications.didRefresh)) { _ in refreshApps() }
        .onExitCommand { dismiss() }
    }
}
