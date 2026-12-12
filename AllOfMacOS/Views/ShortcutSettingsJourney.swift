import AOMCore
import SwiftUI

/// Dashboard controls have their own row layout. Keep these IDs identical
/// to the search catalog so a result never lands on an unrelated picker.
enum ShortcutSettingsDestination: String, CaseIterable {
    case launcher = "launcherShortcut"
    case quickEntry = "quickEntryShortcut"
    case capture = "shortcutRecorder"
    case density = "launcherRows"
    case commands = "launcherHotkeys"

    struct Visit: Equatable {
        let destination: ShortcutSettingsDestination
        let token: Int

        init?(rowID: String?, token: Int) {
            guard let rowID, let target = ShortcutSettingsDestination(rawValue: rowID) else { return nil }
            destination = target
            self.token = token
        }
    }
}

extension View {
    func shortcutDestination(_ destination: ShortcutSettingsDestination,
                             visit: ShortcutSettingsDestination.Visit?) -> some View {
        let selected = visit?.destination == destination
        return background(selected ? AOMColor.accent.opacity(0.12) : Color.clear)
            .background {
                // A command list may begin with Remove. Reveal without
                // placing keyboard focus on a destructive action.
                if selected, destination != .commands, let visit {
                    AOMFocusFirstControl(token: visit.token)
                }
            }
            .id(destination)
    }
}

/// The right-hand picker shows what was saved. The status always describes
/// the actual system registration. Neither a saved choice nor a failed
/// replacement is evidence that a shortcut is currently registered.
struct ShortcutRegistrationSummary: Equatable {
    let saved: String?
    let registered: String?
    let defaultKey: String

    static func launcher(saved: AOMLauncherShortcut, registered: AOMLauncherShortcut?) -> Self {
        Self(saved: saved == .off ? nil : saved.displayString, registered: registered == .off ? nil : registered?.displayString,
             defaultKey: AOMLauncherShortcut.optionSpace.displayString)
    }

    static func quickEntry(saved: QuickEntryShortcut, registered: QuickEntryShortcut?) -> Self {
        Self(saved: saved == .off ? nil : saved.displayString, registered: registered == .off ? nil : registered?.displayString,
             defaultKey: QuickEntryShortcut.controlOptionN.displayString)
    }

    var modified: Bool { saved != defaultKey }
    var label: String { registered ?? (saved == nil ? "Off" : "Not registered") }

    var status: String {
        if let registered {
            return registered == saved ? "Registered" : "Using \(registered) · Saved: \(saved ?? "Off")"
        }
        return saved == nil ? "Off" : "Not registered"
    }

    var spokenValue: String {
        let value = registered == saved && registered != nil ? "Registered: \(label)" : status
        return modified ? "\(value). Changed from \(defaultKey)" : value
    }

    static func sectionDetail(_ values: [Self]) -> String {
        let registered = values.filter { $0.registered != nil }.count
        let changed = values.filter(\.modified).count
        let counts = "\(registered) of \(values.count) registered"
        return changed == 0 ? counts : "\(counts) · \(changed) changed"
    }
}

/// Live controls are read only for the two visible shortcut hits, never
/// while constructing or ranking every row in the Settings catalog.
private struct SearchShortcutValue: View {
    let destination: ShortcutSettingsDestination
    @ObservedObject private var manager = GlobalHotKeyManager.shared
    @AppStorage(AOMLauncherShortcut.defaultsKey) private var launcher = AOMLauncherShortcut.optionSpace
    @AppStorage(QuickEntryShortcut.defaultsKey) private var quickEntry = QuickEntryShortcut.controlOptionN

    var body: some View {
        let value = destination == .launcher
            ? ShortcutRegistrationSummary.launcher(saved: launcher, registered: manager.registeredLauncher)
            : ShortcutRegistrationSummary.quickEntry(saved: quickEntry, registered: manager.registeredQuickEntry)
        HStack(spacing: AOMSpace.x2) {
            if value.modified { ShortcutChangedMark(defaultKey: value.defaultKey) }
            Text(value.label).font(AOMFont.callout.weight(.medium)).foregroundStyle(AOMColor.text)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(value.spokenValue)
    }
}

struct ShortcutChangedMark: View {
    let defaultKey: String

    var body: some View {
        HStack(spacing: AOMSpace.x1) {
            Circle().fill(AOMColor.accent).frame(width: AOMSpace.x1, height: AOMSpace.x1)
            Text("Changed").font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
        }
        .help("Default: \(defaultKey)")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Changed from \(defaultKey)")
    }
}

/// A dashboard search hit has exactly one action: open this setting. Do
/// not nest the dashboard's old Show button inside a second navigation link.
struct SettingsDashboardResult: View {
    let id: String
    let title: String
    let detail: String
    let symbol: String

    var body: some View {
        AOMSettingRow(title, detail: detail, symbol: symbol, showsDivider: false) {
            HStack(spacing: AOMSpace.x2) {
                if let target = ShortcutSettingsDestination(rawValue: id), target == .launcher || target == .quickEntry {
                    SearchShortcutValue(destination: target)
                } else if id == "permissions" {
                    PermissionSummaryBadge()
                }
                Image(systemName: "chevron.right").font(AOMFont.caption.weight(.medium))
                    .foregroundStyle(AOMColor.textSecondary).accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
