import Foundation

/// 9.27: the folders of the Automations list. They are for reading the list
/// only: nothing that runs an automation looks at `Trigger.folder`, and a
/// folder is there as long as something is in it.
///
/// An automation is in the folder the person put it in. Until then one that is
/// named after a device is in that device's folder (`deviceGroup(for:)`), and
/// one that was taken out of it keeps an empty name to say so.
enum AutomationFolders {
    static func folder(of trigger: Trigger) -> String? {
        guard let kept = trigger.folder?.trimmingCharacters(in: .whitespacesAndNewlines) else {
            return ModernGesturesWorkspace.deviceGroup(for: trigger)
        }
        guard !kept.isEmpty else { return nil }
        var unnamed = trigger
        unnamed.name = ""
        // "ulanzi" is the device's folder however it was written.
        return ModernGesturesWorkspace.deviceGroup(for: unnamed) ?? kept
    }

    /// As they are listed: the devices', then the person's own by name.
    static func names(_ folders: Set<String>) -> [String] {
        let devices = ModernGesturesWorkspace.deviceGroups
        return devices.filter(folders.contains)
            + folders.subtracting(devices).subtracting([""]).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    static func all(in triggers: [Trigger]) -> [String] { names(Set(triggers.compactMap(folder(of:)))) }

    /// The folder a typed name means: one there is already, however it is
    /// capitalised, or a new one. Nil for no name.
    static func resolved(_ typed: String, in triggers: [Trigger]) -> String? {
        var probe = Trigger(name: "", input: .namedTrigger(""))
        probe.folder = typed
        guard let name = folder(of: probe) else { return nil }
        return all(in: triggers).first { $0.localizedCaseInsensitiveCompare(name) == .orderedSame } ?? name
    }

    /// What is kept with an automation so that it is in `folder` (nil: in none).
    /// Nothing is, where its own name says the same.
    static func stored(_ folder: String?, for trigger: Trigger) -> String? {
        var plain = trigger
        plain.folder = nil
        if self.folder(of: plain) == folder { return nil }
        return folder ?? ""
    }

    static func symbol(_ folder: String) -> String {
        switch folder {
        case "Ulanzi Deck": "square.grid.3x3"
        case "UGREEN Mouse": "computermouse"
        default: "folder"
        }
    }
}
