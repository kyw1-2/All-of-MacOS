import AOMCore
import AppKit
import SwiftUI

// 7.65 (halving report §5 #9): one catalog of what AOM does. The feature
// groups (`AOMFeatureGroup`), the pages' keywords and the setup topics
// (`AOMSetupRoute`) are its entries; Welcome, What's New, All Tools (with
// the Setup Guide as one of its scopes) and the menu bar guide draw them
// with the same row, and ask for access with the same permission row.

extension AOMFeatureGroup {
    /// The group in one line, as Welcome introduces it.
    var summary: String {
        switch self {
        case .now: "What comes next today, and a weekly look back at what AOM did."
        case .make: "Screenshots, recordings and text from the screen; everything you copy; actions for selected text."
        case .arrange: "Windows that snap into place, the menu bar's icons, and a shelf and shortcuts for files."
        case .run: "Gestures, keys and mouse buttons that run actions; rules that tidy folders; Focus rounds and breaks."
        case .machine: "Every app's sound and the equalizer; network, battery, storage and cleanup utilities."
        }
    }
}

/// One catalog entry: a badge, the title with an optional pill, what it does
/// and where it is. Read once, so nothing is truncated.
struct AOMCatalogRow<Badge: View>: View {
    let title: String
    var note: String?
    let detail: String
    var footnote: String?
    @ViewBuilder var badge: Badge

    init(_ title: String, note: String? = nil, detail: String, footnote: String? = nil, @ViewBuilder badge: () -> Badge) {
        self.title = title
        self.note = note
        self.detail = detail
        self.footnote = footnote
        self.badge = badge()
    }

    var body: some View {
        HStack(alignment: .top, spacing: AOMSpace.x3) {
            badge
                .frame(width: AOMIcon.tileBadge)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                HStack(alignment: .firstTextBaseline, spacing: AOMSpace.x2) {
                    Text(guide: title)
                        .aomText(AOMFont.headline, AOMColor.text)
                        .fixedSize(horizontal: false, vertical: true)
                    if let note { AOMStatusPill(note, tone: .info) }
                }
                Text(guide: detail)
                    .aomText(AOMFont.callout, AOMColor.textGuide)
                    .fixedSize(horizontal: false, vertical: true)
                if let footnote {
                    Text(footnote).aomText(AOMFont.caption.weight(.medium), AOMColor.textGuide)
                }
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}

extension AOMCatalogRow where Badge == AOMModuleBadge {
    /// A row with a symbol's squircle.
    init(_ title: String, symbol: String, note: String? = nil, detail: String, footnote: String? = nil) {
        self.init(title, note: note, detail: detail, footnote: footnote) { AOMModuleBadge(symbol: symbol, size: AOMIcon.tileBadge) }
    }
}

/// A catalog row inside a card group: inset like a setting row, with the
/// divider starting under the text.
struct AOMCatalogCardRow<Row: View>: View {
    var showsDivider = false
    @ViewBuilder var row: Row

    var body: some View {
        row
            .padding(.horizontal, AOMSpace.rowInset)
            .padding(.vertical, AOMSpace.x3)
            .overlay(alignment: .top) {
                if showsDivider { AOMRowDivider(inset: AOMSpace.rowInset + AOMIcon.tileBadge + AOMSpace.x3) }
            }
    }
}

/// A permission and its state: Allowed, or the button to its pane in System
/// Settings. Welcome and the menu bar guide ask with it.
struct AOMPermissionRow: View {
    let permission: AOMPermission
    let status: AOMPermissionStatus
    var showsDivider = false
    /// Asks macOS directly first (its own prompt); false sends you to
    /// System Settings, as a permission without a prompt always does.
    var request: (() -> Bool)?
    /// The permission whose pane didn't open (nil once one did).
    var opened: (AOMPermission?) -> Void = { _ in }

    var body: some View {
        AOMSettingRow(permission.title, detail: permission.explanation, symbol: permission.icon, showsDivider: showsDivider) {
            if let action = PermissionsSettingsView.action(status) {
                Button(action) {
                    if request?() == true { return }
                    opened(permission.openSettings() ? nil : permission)
                }
                    .help("Opens System Settings › Privacy & Security › \(permission.title)")
                    .accessibilityLabel("\(status == .manualReview ? "Review" : "Allow") \(permission.title) in System Settings")
                    .accessibilityValue(status.label)
                    .accessibilityHint(permission.explanation)
            } else {
                AOMStatusPill("Allowed", tone: .success, symbol: "checkmark.circle.fill")
            }
        }
    }
}

/// The Setup Guide is All Tools' last scope. A request made before the
/// Workspace page exists is taken when it appears.
@MainActor
final class AOMGuideRequest: ObservableObject {
    static let shared = AOMGuideRequest()
    @Published var pending = false

    func show() {
        pending = true
        AppState.current?.selectedMainTab = .home
        AppDelegate.current?.showMainWindow()
    }

    /// Called by the page that showed the guide; cleared after the update.
    func taken() {
        Task { @MainActor in self.pending = false }
    }
}
