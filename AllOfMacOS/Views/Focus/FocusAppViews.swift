import AOMCore
import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// "Add App…" for Focus. Finder and AOM are never taken.
struct FocusAddAppMenu: View {
    let excluded: Set<String>
    let add: (FocusAppRef) -> Void

    var body: some View {
        AOMAddAppButton(excluded: excluded.union(["com.apple.finder"])) { ids in
            for id in ids where !FocusIdlePolicy.isProtected(id) {
                guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id), let ref = FocusAppCatalog.ref(forAppAt: url) else { continue }
                add(ref)
            }
        }
        .fixedSize()
        .help("Adds an open or installed app")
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
