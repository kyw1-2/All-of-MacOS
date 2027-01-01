import AOMCore
import AppKit
import SwiftUI

extension QuickCommandPalette {
    /// Why something may be missing from the files by name.
    var fileNamesNote: String? {
        switch FileNames.shared.state {
        case .needsAccess: "This needs Full Disk Access for All of MacOS (System Settings › Privacy & Security). Until then Spotlight looks."
        case .making: "The list of names is being made. Until then Spotlight looks."
        case .failed: "The list of names couldn’t be made. Spotlight looks instead."
        case .ready where FileNames.shared.closed > 0: FileNames.shared.closed == 1 ? "1 folder is closed to All of MacOS and isn’t in the list."
            : "\(FileNames.shared.closed) folders are closed to All of MacOS and aren’t in the list."
        case .ready, .off: nil
        }
    }

    // MARK: Headers

    var routeHeader72: RouteHeader? {
        switch navigation.current {
        case .tool(.brew(let tab, _))?:
            return brewHeader(tab)
        case .tool(.network)? where data.network == nil:
            return RouteHeader(symbol: "network", tint: AOMModule.systemTools.hue, title: "Reading the Network…",
                               detail: "Addresses, Wi-Fi and DNS servers.", busy: true)
        case .tool(.vpn)? where vpn.services.isEmpty && !vpn.hasTailscale:
            return RouteHeader(symbol: "lock.shield", tint: AOMModule.systemTools.hue, title: "No VPN Set Up",
                               detail: "VPN profiles from System Settings › VPN and Tailscale appear here.")
        case .tool(.files)? where data.byName && data.fileStatus == .done(total: 0):
            return RouteHeader(symbol: "doc.text.magnifyingglass", tint: AOMModule.files.hue, title: "No File Called “\(trimmed)”",
                               detail: fileNamesNote ?? "Every name on this Mac was looked through, but not other disks and the files of macOS itself.")
        case nil where slashedName != nil && data.files.isEmpty:
            if let name = slashedName, name.count > 1, case .done = data.fileStatus {
                return RouteHeader(symbol: "doc.text.magnifyingglass", tint: AOMModule.files.hue, title: "No File Called “\(name)”",
                                   detail: fileNamesNote ?? "Every name on this Mac was looked through, but not other disks and the files of macOS itself.")
            }
            return RouteHeader(symbol: "doc.text.magnifyingglass", tint: AOMModule.files.hue, title: "Files by Name",
                               detail: fileNamesNote ?? "Type part of a name after the slash. More words narrow it down, and docs/plan looks in docs.")
        case .tool(.files)?:
            switch data.fileStatus {
            case .idle where trimmed.isEmpty:
                return RouteHeader(symbol: "doc.text.magnifyingglass", tint: AOMModule.files.hue, title: "Search Files",
                                   detail: "Type part of a name. Narrow it with in:~/Documents, kind:pdf and modified:7d (종류:, 수정:, 폴더: too), then Save This Search to find it again next week.")
            case .searching:
                return RouteHeader(symbol: "doc.text.magnifyingglass", tint: AOMModule.files.hue, title: "Searching…",
                                   detail: "Spotlight, in \(data.fileQuery.folder ?? "your home folder").", busy: true)
            case .done(let total) where total == 0:
                let parsed = data.fileQuery
                return RouteHeader(symbol: "doc.text.magnifyingglass", tint: AOMModule.files.hue,
                                   title: parsed.hasConditions ? "Nothing Matches" : "No File Called “\(trimmed)”",
                                   detail: "Spotlight found no \(parsed.summary.prefix(1).lowercased() + parsed.summary.dropFirst()). Folders Spotlight skips (System Settings › Spotlight › Privacy) aren't searched.")
            case .done(let total) where total > data.files.count:
                return nil
            case .failed:
                return RouteHeader(symbol: "exclamationmark.triangle", tint: AOMColor.warning, title: "Spotlight Didn't Start",
                                   detail: "Spotlight indexing may be off for this disk.")
            // 7.12: a saved search's folder that's gone or closed — not "no file".
            case .unavailable(let why):
                return RouteHeader(symbol: "folder.badge.questionmark", tint: AOMColor.warning, title: "Can't Search That Folder",
                                   detail: "\(why). Change the in: part above to another folder (in:~/Documents), then save the search again.")
            default:
                return nil
            }
        case .tool(.pasteStack)? where ClipboardPanelController.shared.state.stack.isEmpty:
            return RouteHeader(symbol: "square.stack", tint: AOMModule.clipboard.hue, title: "Paste Stack Is Empty",
                               detail: "In Clipboard History, ⌘K › Add to Paste Stack (or ⌥↩ › Add to Paste Stack) queues an item.")
        case .tool(.rulePreview)? where FolderRulesEngine.shared.config.rules.isEmpty:
            return RouteHeader(symbol: "folder.badge.gearshape", tint: AOMModule.folderRules.hue, title: "No Folder Rules Yet",
                               detail: "Make one on the Folder Rules page; its preview shows here without opening the editor.")
        case .folder?:
            if let error = data.folder?.error {
                return RouteHeader(symbol: "lock.shield", tint: AOMColor.warning, title: "Can't Read This Folder", detail: error)
            }
            return nil
        case .rulePreview(let id)?:
            let name = FolderRulesEngine.shared.config.rules.first { $0.id == id }?.name ?? "Rule"
            guard let preview = data.rulePreview, preview.ruleID == id else {
                return RouteHeader(symbol: "folder.badge.gearshape", tint: AOMModule.folderRules.hue, title: "Reading the Folder…",
                                   detail: "A dry run of “\(name)”: nothing moves.", busy: true)
            }
            return RouteHeader(symbol: "folder.badge.gearshape", tint: AOMModule.folderRules.hue, title: name,
                               detail: FolderRulesText.previewSummary(preview) + ". A dry run: nothing moved.")
        case .snippets? where !isSearching && !appState.currentPreset.triggers.contains(where: { PaletteSnippets.Snippet($0) != nil }):
            return RouteHeader(symbol: "text.badge.plus", tint: AOMModule.textActions.hue, title: "No Snippets Yet",
                               detail: "Type some text above and choose New Snippet, or copy it and choose New Snippet from Clipboard. A snippet types its text when you type its keyword in any app.")
        // 7.12 (Codex 30-app #3).
        case .availability? where schedule.access == .granted:
            let hours = availability.hours
            let window = String(format: "%02d:%02d–%02d:%02d", hours.start / 60, hours.start % 60, hours.end / 60, hours.end % 60)
            return RouteHeader(symbol: "calendar.badge.clock", tint: AOMModule.focus.hue,
                               title: "\(availability.minutes)-Minute Meetings · Weekdays \(window)",
                               detail: "Pick up to three times with ↩, then Copy at the top. Only free and busy are read — titles, people and places never leave your calendars. Type 30, 45 or 90 to change the length; the hours are in Settings › Shortcuts › Free Times.")
        case .clipboardDiff?:
            return RouteHeader(symbol: "arrow.left.arrow.right.square", tint: AOMModule.clipboard.hue, title: "What Changed",
                               detail: "− left, + right, ± changed [in brackets]. Press ↩ to copy a line. Use Next or Previous Changes for groups of 100.")
        case .newSnippet(let text)?:
            return RouteHeader(symbol: "text.badge.plus", tint: AOMModule.textActions.hue, title: "New Snippet",
                               detail: "“\(text.prefix(160))\(text.count > 160 ? "…" : "")” — type the keyword above. It types this text from the launcher and whenever you type the keyword in another app.")
        case .scripts? where data.scripts.isEmpty:
            return RouteHeader(symbol: "terminal", tint: AOMBrand.graphite, title: "No Script Commands Yet",
                               detail: "Put scripts with a “# @aom.title” (or Raycast's “# @raycast.title”) comment in \((PaletteScripts.folder.path as NSString).abbreviatingWithTildeInPath).")
        case .scriptOutput?:
            guard let run = data.scriptRun else { return nil }
            let detail: String
            if run.running { detail = "Running…" }
            else if let outcome = run.outcome {
                detail = outcome.timedOut ? "Stopped after two minutes" : outcome.cancelled ? "Stopped"
                    : outcome.succeeded ? "Finished" : "Failed with exit code \(outcome.status)"
            } else { detail = "" }
            return RouteHeader(symbol: "terminal", tint: run.outcome.map { $0.succeeded ? AOMColor.success : AOMColor.danger } ?? AOMBrand.graphite,
                               title: run.title, detail: detail, busy: run.running)
        case .scriptArgument(let id)?:
            guard let script = data.scripts.first(where: { $0.id == id }) else { return nil }
            return RouteHeader(symbol: "terminal", tint: AOMBrand.graphite, title: script.title,
                               detail: "Type \(script.argument?.placeholder.lowercased() ?? "the argument") above\(script.argument?.optional == true ? " (optional)" : ""), then ↩.")
        case .schedule?:
            switch schedule.access {
            case .notDetermined:
                return RouteHeader(symbol: "calendar", tint: AOMColor.danger, title: "My Schedule",
                                   detail: "Today and the next seven days from the Calendar app, with meeting links to join. AOM reads events only after you allow it.")
            case .denied:
                return RouteHeader(symbol: "calendar", tint: AOMColor.warning, title: "Calendar Access Is Off",
                                   detail: "Allow All of MacOS in System Settings › Privacy & Security › Calendars to list your events here.")
            case .granted where schedule.events == nil:
                return RouteHeader(symbol: "calendar", tint: AOMColor.danger, title: "Reading Your Calendars…", detail: "The next seven days.", busy: true)
            case .granted where schedule.events?.isEmpty == true:
                return RouteHeader(symbol: "calendar", tint: AOMColor.danger, title: "Nothing in the Next Seven Days",
                                   detail: "Events from every calendar in the Calendar app show here.")
            default:
                return nil
            }
        case .contacts?:
            switch contacts.access {
            case .notDetermined:
                return RouteHeader(symbol: "person.crop.circle", tint: AOMModule.tiling.hue, title: "Contacts",
                                   detail: "Search people by name, company, address or number, then copy, call or write. AOM reads contacts only after you allow it.")
            case .denied:
                return RouteHeader(symbol: "person.crop.circle", tint: AOMColor.warning, title: "Contacts Access Is Off",
                                   detail: "Allow All of MacOS in System Settings › Privacy & Security › Contacts.")
            case .granted where contacts.people == nil:
                return RouteHeader(symbol: "person.crop.circle", tint: AOMModule.tiling.hue, title: "Reading Contacts…", detail: "", busy: true)
            default:
                return nil
            }
        case .sendTo(let route)?:
            guard let payload = visibleSendPayload(route) else { return nil }
            return RouteHeader(symbol: "paperplane.fill", tint: AOMColor.accent, title: "Send “\(payload.title.prefix(60))”",
                               detail: String(payload.text.prefix(220)).replacingOccurrences(of: "\n", with: " "))
        case .hotkey(_, let title)?:
            return RouteHeader(symbol: "keyboard", tint: AOMColor.accent, title: "Press the New Hotkey for “\(title)”",
                               detail: "⌘, ⌥ or ⌃ with a key, or an F-key alone. It works from any app; a key AOM or an automation already uses is refused with its owner. esc cancels.")
        default:
            return nil
        }
    }

    // MARK: Detail pane

    var showsInfoDetail: Bool {
        switch navigation.current {
        case .emoji?, .symbols?, .snippets?, .contacts?, .schedule?, .folder?, .tool(.files)?, .rulePreview?:
            return true
        case .tool(.brew(let tab, _))?:
            return tab != .services
        default:
            return false
        }
    }

    /// Only a concrete layout has a destination to draw. In particular,
    /// opening Window Management doesn't yet move a window.
    static func rootWindowTarget(_ item: PaletteItem) -> CGRect? {
        guard item.section == .commands, item.id.hasPrefix("window."),
              !item.pushes, !item.isDimmed, item.secondaries.isEmpty else { return nil }
        return AOMLauncherWindowDetail.target(for: item.id)
    }

    /// The footer already shows Return's action. The summary supplies the
    /// context the narrow list omits, and only shortcuts that actually work.
    static func rootSummary(_ item: PaletteItem, kind: String, query: String) -> AOMLauncherInfo {
        AOMLauncherInfo(title: item.title, symbol: item.glyph == nil && item.image == nil ? item.icon : nil,
                        glyph: item.glyph, image: item.image, body: item.visibleSubtitle(for: query),
                        fields: summaryFields(kind: item.isSuggestion ? "Suggestion" : kind,
                                              about: "", primary: nil,
                                              secondary: item.isDimmed ? nil : item.secondaries.first?.title,
                                              keys: item.isDimmed ? nil : item.shortcut))
    }

    /// Pure: the summary's facts, the keys last.
    static func summaryFields(kind: String, about: String, primary: String?, secondary: String?,
                              keys: String?) -> [(String, String)] {
        var fields: [(String, String)] = [("Kind", kind)]
        if !about.isEmpty { fields.append(("About", about)) }
        if let primary, !primary.isEmpty { fields.append(("Return", primary)) }
        if let secondary, !secondary.isEmpty { fields.append(("⌘ Return", secondary)) }
        if let keys, !keys.isEmpty { fields.append(("Shortcut", keys)) }
        return fields
    }

    func detailInfo(_ item: PaletteItem) -> AOMLauncherInfo? {
        let id = item.id
        if id.hasPrefix("emoji.") {
            let glyph = String(id.dropFirst("emoji.".count))
            guard let emoji = PaletteEmojiIndex.all().first(where: { $0.glyph == glyph }) else { return nil }
            return AOMLauncherInfo(title: emoji.displayName, glyph: emoji.glyph,
                                   fields: [("English", emoji.name), ("Code point", emoji.codePoints)]
                                       + (emoji.localizedName.map { [(PaletteEmojiIndex.localLanguageTitle, $0)] } ?? []))
        }
        if id.hasPrefix("contact.") {
            guard let person = contacts.people?.first(where: { "contact.\($0.id)" == id }) else { return nil }
            var fields: [(String, String)] = []
            if let organization = person.organization { fields.append(("Company", organization)) }
            fields += person.emails.map { ("Email", $0) }
            fields += person.phones.map { ("Phone", $0) }
            return AOMLauncherInfo(title: person.name, symbol: "person.crop.circle.fill", fields: fields)
        }
        if id.hasPrefix("event.") {
            guard let event = schedule.events?.first(where: { "event.\($0.id)" == id }) else { return nil }
            var fields: [(String, String)] = [("When", event.isAllDay ? "All day" : "\(event.start.aomStamp) – \(PaletteSchedule.clock(event.end))")]
            fields.append(("Calendar", event.calendar))
            if let location = event.location { fields.append(("Where", location)) }
            if let link = event.meetingLink { fields.append(("Meeting", link.host ?? link.absoluteString)) }
            return AOMLauncherInfo(title: event.title, symbol: event.meetingLink == nil ? "calendar" : "video.fill", fields: fields)
        }
        if id.hasPrefix("snippet."), let key = UUID(uuidString: String(id.dropFirst("snippet.".count))), let snippet = snippet(key) {
            return AOMLauncherInfo(title: snippet.name, symbol: "text.badge.plus", body: snippet.text,
                                   fields: [("Keyword", snippet.abbreviation), ("Expands as you type", snippet.isEnabled ? "Yes" : "Off")])
        }
        if id.hasPrefix("brew.installed."), let package = brew.installed?.first(where: { "brew.installed.\($0.id)" == id }) {
            var fields: [(String, String)] = [("Version", package.version), ("Kind", package.kind.title)]
            if package.kind == .formula { fields.append(("Installed", package.onRequest ? "By name" : "As a dependency")) }
            if package.outdated { fields.append(("Update", "Available")) }
            if let homepage = package.homepage { fields.append(("Homepage", homepage)) }
            return AOMLauncherInfo(title: package.name, symbol: package.kind == .cask ? "macwindow" : "shippingbox", body: package.summary, fields: fields)
        }
        if id.hasPrefix("brew.outdated."), let package = brew.outdated?.first(where: { "brew.outdated.\($0.id)" == id }) {
            return AOMLauncherInfo(title: package.name, symbol: "arrow.up.circle",
                                   fields: [("Installed", package.installedVersions.joined(separator: ", ")), ("Newest", package.currentVersion),
                                            ("Kind", package.kind.title), ("Pinned", package.pinned ? "Yes" : "No")])
        }
        if id.hasPrefix("brew.search.") {
            return AOMLauncherInfo(title: item.title, symbol: "shippingbox",
                                   fields: [("Kind", item.subtitle), ("Installed", item.accessory == nil ? "No" : "Yes")])
        }
        if id == "brew.upgradeAll", let outdated = brew.outdated?.filter({ !$0.pinned }) {
            return AOMLauncherInfo(title: item.title, symbol: "arrow.up.circle.fill",
                                   body: outdated.map { "\($0.name)  \($0.change)" }.joined(separator: "\n"),
                                   fields: [("Pinned, kept as they are", "\(brew.outdated?.filter(\.pinned).count ?? 0)")])
        }
        // The generic screen fallback used to swallow every root summary.
        // Specific details above (e.g. a contact's phones) still take priority.
        guard !navigation.isRoot else { return nil }
        // Any other row on these screens: what it does, rather than an empty pane.
        return AOMLauncherInfo(title: item.title, symbol: item.glyph == nil ? item.icon : nil, glyph: item.glyph,
                               body: item.subtitle.isEmpty ? nil : item.subtitle,
                               fields: [("↩", item.primary.title)])
    }

    // MARK: Previews

    /// `--aom-preview-palette-route` names for the 7.2 screens.
    static func previewRoute72(_ name: String) -> PaletteRoute? {
        let parts = name.split(separator: ":", maxSplits: 1).map(String.init)
        let argument = parts.count > 1 ? parts[1] : ""
        switch parts.first ?? "" {
        case "emoji": return .emoji
        case "snippets": return .snippets
        case "scripts": return .scripts
        case "schedule": return .schedule
        case "contacts": return .contacts
        case "network": return .tool(.network)
        case "vpn": return .tool(.vpn)
        case "stack": return .tool(.pasteStack)
        case "rules": return .tool(.rulePreview)
        case "files": return .tool(.files(argument))
        case "folder": return .folder(URL(fileURLWithPath: argument.isEmpty ? NSHomeDirectory() : argument))
        case "brew": return .tool(.brew(HomebrewModel.Tab(rawValue: argument) ?? .outdated, ""))
        case "sendTo": return .sendTo(PaletteSendPayload(text: argument.isEmpty ? "https://example.com/report" : argument, title: "Preview"))
        case "hotkey": return .hotkey(itemID: "capture.area", title: "Capture Area")
        case "newSnippet": return .newSnippet(argument.isEmpty ? "Best regards,\nYongwoo" : argument)
        // 7.3
        case "aiRecords": return .aiRecords
        case "hotkeyFinder": return .hotkeyFinder
        // 7.4
        case "browserTabs": return .browserTabs
        case "sameTabs": return .sameTabs
        case "fileReminders": return .fileReminders
        case "system": return .system
        // 7.8
        case "themes": return .themes
        // 7.12
        case "freeTimes": return .availability
        case "saveSearch": return .saveSearch(argument.isEmpty ? "in:~/Documents kind:pdf modified:7d 견적" : argument)
        default: return nil
        }
    }
}
