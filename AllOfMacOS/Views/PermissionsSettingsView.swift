import AOMCore
import AppKit
import SwiftUI

/// Native privacy dashboard. A refresh performs only read-only status queries.
/// Authorization changes are always made by the user in macOS System Settings.
struct PermissionsSettingsView: View {
    @State private var statuses: [AOMPermission: AOMPermissionStatus] = [:]
    @State private var refreshDate = Date()
    @State private var settingsError: String?
    @State private var permissionChangeMessage: String?

    private var requiredPermissions: [AOMPermission] { AOMPermission.required }
    private var optionalPermissions: [AOMPermission] { AOMPermission.optional }
    private var requiredGranted: Int {
        requiredPermissions.filter { statuses[$0] == .granted }.count
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: AOMSpace.sectionGap) {
                header

                // Notices sit above the lists they are about (e.6).
                if let settingsError {
                    AOMNotice(.warning, settingsError)
                }
                if let permissionChangeMessage {
                    AOMNotice(.info, permissionChangeMessage)
                }

                AOMSection("Core Permissions", detail: "\(requiredGranted) of \(requiredPermissions.count) allowed",
                           footer: Self.precheckNote) {
                    ForEach(requiredPermissions) { permission in
                        permissionRow(permission)
                    }
                }

                AOMSection("Optional & Per-app Permissions",
                           footer: "“Check Manually”: macOS has no safe read-only check for that access. Some changes apply after AOM restarts.") {
                    ForEach(optionalPermissions) { permission in
                        permissionRow(permission)
                    }
                }
            }
            .aomSettingsSheetContent()
        }
        .onAppear(perform: refresh)
        .aomEvery(5) { refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refresh()
        }
    }

    /// d.9: one sentence for the state of the required permissions and when
    /// it was read (the count sits on the Core permissions title). The pane
    /// re-reads every 5 s and on returning to the app, so Refresh is a quiet
    /// icon at the trailing edge.
    private var header: some View {
        let missing = requiredPermissions.count - requiredGranted
        return AOMPageHeader(missing == 0 ? "All required permissions are allowed"
                             : "\(missing) required permission\(missing == 1 ? " needs" : "s need") setup",
                             subtitle: "Checked \(refreshDate.formatted(date: .omitted, time: .shortened)) · updates automatically",
                             help: "This dashboard reads the permissions of the signed All of MacOS app every few seconds and when you return to it. AOM never changes access itself; you allow it in System Settings › Privacy & Security.") {
            Button {
                refresh()
            } label: {
                Label("Refresh", systemImage: "arrow.clockwise")
                    .labelStyle(.iconOnly)
            }
            .help("Check again now")
        }
    }

    /// 7.23 (DeepSeek design reference §2.8, Moom): checking is read-only and
    /// never stands in for macOS's own approval.
    static let precheckNote = "Checking here never skips macOS's own approval window. Each access is approved once, in System Settings."

    /// What the access allows and, while it is missing, what fails without it.
    static func detail(_ permission: AOMPermission, allowed: Bool) -> String {
        allowed ? permission.explanation : "\(permission.explanation). Without it: \(Self.lowercasedFirst(permission.failureConsequence))."
    }

    static func lowercasedFirst(_ text: String) -> String {
        guard let first = text.first else { return text }
        return first.lowercased() + text.dropFirst()
    }

    /// A manual check is not a denial. Never tell someone an optional
    /// permission is missing when macOS cannot report its state to AOM.
    static func action(_ status: AOMPermissionStatus) -> String? {
        switch status {
        case .granted: return nil
        case .manualReview: return "Review…"
        case .denied, .notDetermined: return "Allow…"
        }
    }

    static func detail(_ permission: AOMPermission, status: AOMPermissionStatus) -> String {
        if status == .manualReview { return permission.explanation }
        return detail(permission, allowed: status == .granted)
    }

    /// The status pill column: as wide as the widest pill ("Check Manually").
    private static let pillColumn: CGFloat = 120

    private func tone(_ status: AOMPermissionStatus) -> AOMTone {
        switch status {
        case .granted: return .success
        case .denied: return .warning
        case .notDetermined, .manualReview: return .neutral
        }
    }

    /// One permission: its symbol, name and what it allows, then "Allow…"
    /// while access is missing and the state as a pill, which always ends
    /// the row so the pills line up. The whole row is the button that opens
    /// its System Settings pane, as before.
    private func permissionRow(_ permission: AOMPermission) -> some View {
        let status = statuses[permission] ?? .manualReview
        let action = Self.action(status)
        let spoken = status == .manualReview ? "Review \(permission.title) in System Settings"
            : (status == .granted ? "Open \(permission.title) settings" : "Allow \(permission.title) in System Settings")
        return Button {
            openSettings(permission)
        } label: {
            AOMInlineSettingRow(permission.title, detail: Self.detail(permission, status: status), symbol: permission.icon) {
                HStack(spacing: AOMSpace.x3) {
                    if let action {
                        Text(action)
                            .font(AOMFont.body)
                            .foregroundStyle(AOMColor.accent)
                    }
                    // One pill column, so every "Allow…" lines up.
                    AOMStatusPill(status.label, tone: tone(status), symbol: status.symbol)
                        .frame(minWidth: Self.pillColumn, alignment: .leading)
                }
            }
        }
        .buttonStyle(.plain)
        .help("Open \(permission.title) in macOS System Settings")
        .accessibilityLabel(spoken)
        // 7.36 (§14): the state is read with its fix, as the row shows them.
        .accessibilityValue(status.label)
        .accessibilityHint(Self.detail(permission, status: status))
        .accessibilityIdentifier("AOMPermissionOpen_\(permission.rawValue)")
    }

    private func openSettings(_ permission: AOMPermission) {
        settingsError = nil
        if !permission.openSettings() {
            settingsError = "Could not open \(permission.title). Open System Settings › Privacy & Security instead."
        }
    }

    private func refresh() {
        let updated = Dictionary(uniqueKeysWithValues: AOMPermission.allCases.map { ($0, $0.status) })
        let changes = AOMPermissionTransitions.changed(from: statuses, to: updated)
        if let latest = changes.first {
            let text = "\(latest.permission.title): \(latest.to.label)"
            permissionChangeMessage = latest.restartMayBeNeeded
                ? "\(text). Restart the app if macOS has not applied the change."
                : "\(text). Access is rechecked automatically."
        }
        statuses = updated
        refreshDate = Date()
    }
}
