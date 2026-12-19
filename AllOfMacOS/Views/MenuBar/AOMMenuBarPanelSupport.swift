import AOMCore
import AppKit

// 7.24 (menu bar spec 2026-11-28 §2.3): what the panel's search, recent
// copies and mute button do.

/// The panel's search: AOM's commands, the menu bar icons AOM hides, and
/// the clipboard — best matches first, eight at most.
@MainActor
enum AOMMenuBarPanelSearch {
    static let limit = 8

    /// Pure: how well `title` matches `query` (nil: not at all). Every word
    /// must be in the title; a title that starts with the query ranks first.
    nonisolated static func score(_ title: String, query: String) -> Int? {
        let words = query.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        let lower = title.lowercased()
        guard !words.isEmpty, words.allSatisfy({ lower.contains($0) }) else { return nil }
        if lower.hasPrefix(query.lowercased().trimmingCharacters(in: .whitespaces)) { return 0 }
        if lower.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).contains(where: { $0.hasPrefix(words[0]) }) { return 1 }
        return 2
    }

    static func setupRank(_ route: AOMSetupRoute, query: String) -> Int {
        if route == .launcherShortcut, SettingsSearch.literalShortcutID(query) == "launcherShortcut" { return -1 }
        if route.destination.localizedCaseInsensitiveCompare(query) == .orderedSame { return -1 }
        return score(route.destination, query: query) ?? 2
    }

    /// 8.13: Warmth left the panel's tiles; typing "warm" or "night" still
    /// reaches it here, as it does in All Commands → Displays.
    static func warmthCommands() -> [AOMFeatureCommand] {
        let controller = DisplayWarmthController.shared
        var commands: [AOMFeatureCommand] = [
            .init(id: "warmth.warm", title: "Warm Display (4500 K)", symbol: "sun.horizon") { controller.choose(DisplayWarmth.warmKelvin) },
            .init(id: "warmth.night", title: "Night Warmth (2700 K)", symbol: "moon") { controller.choose(DisplayWarmth.nightKelvin) },
        ]
        if controller.isActive {
            commands.append(.init(id: "warmth.off", title: "Turn Off Warmth", symbol: "sun.max") { controller.choose(DisplayWarmth.neutralKelvin) })
        }
        return commands
    }

    static func results(for query: String, close: @escaping () -> Void) -> [AOMMenuBarCraftPanel.SearchResult] {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return [] }
        var scored: [(Int, AOMMenuBarCraftPanel.SearchResult)] = []
        func later(_ work: @escaping @MainActor () -> Void) -> () -> Void {
            { close(); DispatchQueue.main.asyncAfter(deadline: .now() + AOMMenuBarPanelStyle.captureDelay) { MainActor.assumeIsolated { work() } } }
        }
        var seen = Set<String>()
        let features = AOMFeatureMenus.capture() + AOMFeatureMenus.clipboard() + AOMFeatureMenus.keepAwake()
            + warmthCommands()
        for command in features where seen.insert(command.title).inserted {
            guard let s = score(command.title, query: trimmed) else { continue }
            scored.append((s, .init(id: "f." + command.id, title: command.title, subtitle: "Command", symbol: command.symbol,
                                    run: later(command.run))))
        }
        for command in AOMMenuCommandCatalog.all() where command.isEnabled && seen.insert(command.title).inserted {
            if command.id == "aom.engine" {
                let wasOn = command.isOn?() ?? true
                let title = wasOn ? "Pause Automation" : "Resume Automation"
                guard let s = score(title, query: trimmed) else { continue }
                scored.append((s, .init(id: "c." + command.id, title: title, subtitle: "Gestures and shortcuts",
                                       symbol: command.symbol, run: later {
                    guard command.isOn?() == wasOn else { return }
                    command.run()
                })))
            } else if let s = score(command.title, query: trimmed) {
                scored.append((s, .init(id: "c." + command.id, title: command.title, subtitle: command.category,
                                        symbol: command.symbol, run: later(command.run))))
            }
        }
        // Keep explicit commands ahead of broad help matches. The guide's
        // bilingual terms also work here, even when the icon hider is off.
        for route in AOMSetupRoute.matching(trimmed).prefix(3) {
            let rank = setupRank(route, query: trimmed)
            scored.append((rank, .init(id: "setup." + route.rawValue, title: "Open " + route.destination,
                                       subtitle: route.goal, symbol: route.symbol, run: later { route.open() })))
        }
        // Ice: a hidden icon comes back into the bar and its menu opens.
        for entry in MenuBarLayoutModel.shared.items where entry.section != .shown {
            let name = entry.item.displayName
            guard let s = score(name, query: trimmed) else { continue }
            let identified = entry.item.canOpenIdentifiedMenu
            let scope = entry.section == .alwaysHidden ? "Always Hidden" : "Hidden"
            let action = identified ? "Open menu" : "Review layout"
            let id = "m.\(entry.id).\(entry.item.axIdentifier).\(entry.section.rawValue).\(action)"
            scored.append((s + 1, .init(id: id, title: name, subtitle: "\(scope) · \(action)",
                                        symbol: "menubar.arrow.up.rectangle", run: later {
                if identified { MenuBarExplicitMenu.open(entry) }
                else { MenuBarNavigation.open(tab: .layout) }
            })))
        }
        let copies = ClipboardStore.shared.filtered(query: trimmed)
        for (entry, clip) in AOMMenuBarPanelClips.rows(copies, in: .search, conceals: { ClipboardSecretDisplay.conceals($0) }) {
            scored.append((3, .init(id: clip.searchID, title: entry.title.replacingOccurrences(of: "\n", with: " "),
                                    subtitle: "Copied \(AOMMenuBarPanel.ago(entry.lastCopiedAt)) ago · pastes it",
                                    symbol: AOMMenuBarPanel.symbol(entry.kind),
                                    run: { AOMMenuBarPanelClips.paste(clip, copyOnly: false, closingPanel: true) })))
        }
        return scored.sorted { $0.0 < $1.0 }.prefix(limit).map(\.1)
    }
}

/// An actionable row binds to the revision and privacy state the user saw.
/// Keep neither the payload nor a plaintext title in closures / Return selection.
struct AOMPanelClipTarget {
    let intent: ClipboardLibraryIntent
    let concealed: Bool

    var searchID: String {
        let expiry = intent.expires.map { String($0.timeIntervalSinceReferenceDate.bitPattern, radix: 16) } ?? "-"
        return "p.\(intent.id).\(intent.version).\(expiry).\(intent.pastesOnce)"
    }

    func resolve(_ entry: ClipboardEntry?, now: Date = Date(), conceals: (ClipboardEntry) -> Bool) -> ClipboardEntry? {
        guard let live = intent.resolve(entry, now: now), conceals(live) == concealed else { return nil }
        return live
    }
}

/// Puts a copy back on the clipboard and pastes it into the app that was in
/// front when the panel opened. The nonactivating panel gives up the keys
/// before preparing a paste; neither a newer panel nor a different app may
/// inherit an asynchronous delivery.
@MainActor
enum AOMMenuBarPanelClips {
    enum Surface { case recent, search }

    static func rows(_ entries: [ClipboardEntry], in surface: Surface, now: Date = Date(),
                     conceals: (ClipboardEntry) -> Bool) -> [(ClipboardEntry, AOMPanelClipTarget)] {
        let limit = surface == .recent ? 3 : 4
        var result: [(ClipboardEntry, AOMPanelClipTarget)] = []
        for entry in entries where !entry.hasExpired(at: now) {
            let hidden = conceals(entry)
            guard surface == .recent || !hidden else { continue }
            result.append((entry, AOMPanelClipTarget(intent: ClipboardLibraryIntent(entry), concealed: hidden)))
            if result.count == limit { break }
        }
        return result
    }

    static func mayOfferManualPaste(_ outcome: ClipboardPasteDelivery.Outcome,
                                    sameVersion: Bool) -> Bool {
        switch outcome {
        case .pasted, .cancelled, .clipboardChanged: return false
        case .unavailable, .permissionDenied, .activationTimedOut: return sameVersion
        }
    }

    static func paste(_ clip: AOMPanelClipTarget, copyOnly: Bool, closingPanel: Bool = false) {
        let panel = AOMStatusPanelController.shared
        let store = ClipboardStore.shared
        let foreground = NSWorkspace.shared.frontmostApplication
        let liveEntry = {
            clip.resolve(store.entries.first(where: { $0.id == clip.intent.id })) { ClipboardSecretDisplay.conceals($0) }
        }
        guard liveEntry() != nil,
              let request = panel.beginClipboardRequest(closingPanel: closingPanel) else { return }
        let target = request.target
        let current = { () -> ClipboardEntry? in
            guard panel.isCurrentClipboardRequest(request.generation, closedForRequest: closingPanel) else { return nil }
            if let foreground {
                guard ClipboardStackPasteMonitor.isFrontmost(foreground) else { return nil }
            } else if NSWorkspace.shared.frontmostApplication != nil { return nil }
            return liveEntry()
        }
        let requestStillCurrent = { current() != nil }
        Task { @MainActor in
            guard requestStillCurrent() else { return }
            let canPaste = closingPanel && !copyOnly && store.settings.pasteDirectly && AXIsProcessTrusted()
                && target.map { ClipboardStackPasteMonitor.isFrontmost($0) } == true
            let version: Int
            do {
                version = try await clip.intent.writeVersion(to: store,
                    plainText: canPaste && store.settings.pastesPlainText(into: target?.bundleIdentifier),
                    playSound: false, current: current)
            } catch is CancellationError {
                return
            } catch {
                if requestStillCurrent() { GestureHUD.shared.show(title: "Not Copied", detail: "Select the item again.") }
                return
            }
            guard requestStillCurrent() else { return }
            guard NSPasteboard.general.changeCount == version else {
                GestureHUD.shared.show(title: "Clipboard Changed", detail: "Select the item again.")
                return
            }
            guard canPaste, let target else {
                GestureHUD.shared.show(title: "Copied", detail: "Press ⌘V to paste it")
                return
            }
            // We closed exactly the initiating panel before the async work.
            // Never close a different presentation or activate an old app.
            let outcome = await ClipboardPasteDelivery.deliver(version: version, environment: .init(
                relinquishFocus: {},
                targetIsAlive: { requestStillCurrent() && !target.isTerminated && !ScreenLock.isLocked },
                targetIsFrontmost: { ClipboardStackPasteMonitor.isFrontmost(target) },
                activateTarget: { false },
                clipboardVersion: { NSPasteboard.general.changeCount },
                send: { requestStillCurrent() && !PresetManager.isUIPreview && !PresetManager.isRunningTests
                    && ClipboardStackPasteMonitor.sendPaste(to: target) }), attempts: 1)
            guard requestStillCurrent(), outcome != .pasted, outcome != .cancelled else { return }
            if mayOfferManualPaste(outcome, sameVersion: NSPasteboard.general.changeCount == version) {
                GestureHUD.shared.show(title: "Copied", detail: "Press ⌘V to paste it")
            } else {
                GestureHUD.shared.show(title: "Clipboard Changed", detail: "Select the item again.")
            }
        }
    }
}

/// 7.24 (Itsycal's adjustStatusItemWidthIfNecessary): a status item whose
/// number gains a digit ("9:59" → "10:00", "9°" → "10°") grew by a digit
/// and pushed the icons beside it. Each item keeps the most digits it has
/// shown and pads shorter readings with figure spaces (a digit's width in a
/// monospaced-digit font), so it never shrinks back and forth.
enum AOMStatusItemWidth {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var widest: [String: Int] = [:]

    /// Pure: `text` with `figureSpaces` U+2007 in front of its first digit.
    static func padded(_ text: String, toDigits digits: Int) -> String {
        let have = text.filter(\.isNumber).count
        guard have > 0, digits > have, let first = text.firstIndex(where: \.isNumber) else { return text }
        var out = text
        out.insert(contentsOf: String(repeating: "\u{2007}", count: digits - have), at: first)
        return out
    }

    static func stable(_ text: String, key: String, minimumDigits: Int = 0) -> String {
        lock.lock()
        let digits = max(minimumDigits, widest[key] ?? 0, text.filter(\.isNumber).count)
        widest[key] = digits
        lock.unlock()
        return padded(text, toDigits: digits)
    }

    static func reset(_ key: String) { lock.lock(); widest[key] = nil; lock.unlock() }
}

/// 7.24: AOM's own icon shows another module's reading (the weather).
enum AOMCombinedStatus {
    static let didChange = Notification.Name("AOMCombinedStatusDidChange")
}
