import AOMCore
import AppKit
import SwiftUI

/// Native privacy dashboard. A refresh performs only read-only status queries.
/// Authorization changes are always made by the user in macOS System Settings.
struct PermissionsSettingsView: View {
    @State private var statuses: [AOMPermission: AOMPermissionStatus] = [:]
    /// Not observed here: only the line that says it is drawn again.
    @State private var lastCheck = LastCheck()
    @State private var failedDestination: AOMPermission?
    @State private var showsAllowed = false
    @State private var showsOptional = false
    @State private var permissionChangeMessage: String?
    /// 9.4: macOS 27.3 can allow control of a few apps only.
    @State private var reach = AOMAccessibilityReach.all

    private var requiredPermissions: [AOMPermission] { AOMPermission.required }
    private var optionalPermissions: [AOMPermission] { AOMPermission.optional }
    private var progress: PermissionSetupProgress {
        PermissionSetupProgress(required: requiredPermissions, statuses: statuses)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: AOMSpace.sectionGap) {
                header

                // Notices sit above the lists they are about (e.6).
                if let failedDestination {
                    AOMNotice(.warning, "Could not open \(failedDestination.title)",
                              detail: "Look for it in System Settings › Privacy & Security.") {
                        Button("Open System Settings") { AOMSystemSettings.open(.privacy) }
                    }
                }
                if reach == .some { AOMAccessibilityNotice(reach: reach) }
                if let permissionChangeMessage {
                    AOMNotice(info: permissionChangeMessage)
                }

                requiredSection
#if DEBUG || AOM_INTERNAL_PREVIEWS
                    .aomPreviewSection("settings.access", [
                        "checking": progress.isChecking, "complete": progress.complete,
                        "monitoringPending": progress.unresolved.contains(.inputMonitoring),
                        "optionalExpanded": showsOptional
                    ])
#endif
                if !optionalPermissions.isEmpty { optionalSection }
            }
            .aomSettingsSheetContent()
        }.scrollIndicators(.aomQuiet)
        .onAppear {
            if PresetManager.isUIPreview, ProcessInfo.processInfo.arguments.contains("--aom-preview-access-expanded") {
                showsOptional = true
            }
            refresh()
        }
        .onChange(of: showsOptional) { _, _ in refresh() }
        .aomEvery(5) { refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refresh()
        }
    }

    /// Keep open tasks in front. Granted items remain reachable without
    /// making the person read past them to find what is still missing.
    private var requiredSection: some View {
        let state = progress
        return AOMSection("Core Permissions", detail: state.summary, footer: state.complete ? nil : Self.precheckNote) {
            if !state.isChecking {
                // A full bar under "3 of 3 allowed" says nothing more.
                if !state.complete {
                    ProgressView(value: Double(state.allowed.count), total: Double(state.required.count))
                        .accessibilityLabel("Required permissions")
                        .accessibilityValue(state.summary)
                        .padding(.horizontal, AOMSpace.rowInset)
                        .padding(.vertical, AOMSpace.x2)
                }
                ForEach(state.unresolved) { permission in permissionRow(permission) }
                if !state.allowed.isEmpty {
                    DisclosureGroup(isExpanded: $showsAllowed) {
                        ForEach(state.allowed) { permission in permissionRow(permission) }
                    } label: {
                        Label("Already allowed (\(state.allowed.count))", systemImage: "checkmark.circle")
                            .foregroundStyle(AOMColor.text)
                    }
                    .padding(AOMSpace.rowInset)
                }
            }
        }
    }

    private var optionalSection: some View {
        AOMSection(padding: AOMSpace.rowInset) {
            DisclosureGroup(isExpanded: $showsOptional) {
                ForEach(optionalPermissions) { permission in permissionRow(permission) }
                Text("Check Manually: AOM can’t tell if access is allowed.")
                    .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, AOMSpace.x2)
            } label: {
                VStack(alignment: .leading, spacing: AOMSpace.x1) {
                    Text("Optional & Per-app Permissions").font(AOMFont.headline)
                    Text("Review these only for features you use.")
                        .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                }
            }
        }
    }

    /// When the permissions were last read. 9.2 (re-review 12-27): the time
    /// was the page's own, so every check drew all of it again.
    private final class LastCheck: ObservableObject {
        @Published var date = Date()
    }

    private struct LastCheckText: View {
        @ObservedObject var check: LastCheck

        var body: some View {
            Text("Checked \(check.date.aomTime)")
                .aomText(AOMFont.callout.monospacedDigit(), AOMColor.textGuide)
        }
    }

    private var header: some View {
        let state = progress
        let title = state.isChecking ? "Checking permissions…" : state.complete
            ? "All required permissions are allowed"
            : "\(state.unresolved.count) required permission\(state.unresolved.count == 1 ? " needs" : "s need") setup"
        return AOMPageHeader(title,
                             subtitle: "Updates by itself while it is open",
                             help: "This is a read-only check. Change permissions in System Settings › Privacy & Security.") {
            LastCheckText(check: lastCheck)
            Button {
                refresh()
            } label: {
                Label("Check Again", systemImage: "arrow.clockwise")
            }
            .help("Read permission status without recording or requesting access")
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
        // Its new name in System Settings, where it is looked for.
        if permission == .accessibility, status != .granted, AOMAccessibilityReach.isDivided {
            return "\(detail(permission, allowed: false)) It is called “\(AOMAccessibilityReach.settingsName)” there."
        }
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
            AOMSettingRow(permission.title, detail: Self.detail(permission, status: status), symbol: permission.icon,
                          detailLines: nil) {
                HStack(spacing: AOMSpace.x3) {
                    if let action {
                        Text(action)
                            .aomText(AOMFont.body, AOMColor.accent)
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
        failedDestination = permission.openSettings() ? nil : permission
    }

    private func refresh() {
        let reached = PresetManager.isUIPreview ? AOMAccessibilityReach.all : .now()
        if reached != reach { reach = reached }
        let updated = PermissionSetupProgress.check(showsOptional ? .settingsExpanded : .core)
        if let failedDestination, updated[failedDestination] == .granted { self.failedDestination = nil }
        let changes = AOMPermissionTransitions.changed(from: statuses, to: updated)
        if let latest = changes.first {
            let text = "\(latest.permission.title): \(latest.to.label)"
            permissionChangeMessage = latest.restartMayBeNeeded
                ? "\(text). Restart the app if macOS has not applied the change."
                : "\(text). Access is rechecked automatically."
        }
        if statuses != updated { statuses = updated }
        lastCheck.date = Date()
    }
}
