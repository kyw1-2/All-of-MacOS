import AOMCore
import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// "Add App" pull-down: running apps first (most people add an app they
/// have open), then Choose… for anything in Applications. Finder and AOM
/// are never offered; apps already listed are left out.
struct FocusAddAppMenu: View {
    var title = "Add App"
    let excluded: Set<String>
    let add: (FocusAppRef) -> Void

    var body: some View {
        Menu {
            let choices = FocusAppCatalog.runningChoices().filter { !excluded.contains($0.bundleID) }
            if choices.isEmpty {
                Text("No other open apps")
            } else {
                Section("Open Apps") {
                    ForEach(choices) { app in
                        Button {
                            add(app)
                        } label: {
                            Label { Text(app.name) } icon: { Image(nsImage: FocusAppIcon.menuImage(for: app.bundleID)) }
                        }
                    }
                }
            }
            Divider()
            Button("Choose…") { choose() }
        } label: {
            Label(title, systemImage: "plus")
        }
        .menuStyle(.button)
        .fixedSize()
        .help("Adds an open app, or one you choose in Applications")
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.title = "Choose an App"
        panel.prompt = "Add"
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            guard let ref = FocusAppCatalog.ref(forAppAt: url), !FocusIdlePolicy.isProtected(ref.bundleID),
                  !excluded.contains(ref.bundleID) else { continue }
            add(ref)
        }
    }
}

/// App icons at text size, cached by bundle identifier.
@MainActor
enum FocusAppIcon {
    private static var menuImages: [String: NSImage] = [:]

    static func menuImage(for bundleID: String) -> NSImage {
        if let cached = menuImages[bundleID] { return cached }
        let source = FocusAppCatalog.icon(for: bundleID)
        let image = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
            source.draw(in: rect)
            return true
        }
        menuImages[bundleID] = image
        return image
    }
}

/// An app's icon in a row (20 pt, decorative).
struct FocusAppIconView: View {
    let bundleID: String
    var size: CGFloat = AOMIcon.row

    var body: some View {
        Image(nsImage: FocusAppCatalog.icon(for: bundleID))
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}
