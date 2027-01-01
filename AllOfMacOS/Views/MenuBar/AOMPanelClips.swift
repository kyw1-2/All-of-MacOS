import AOMCore
import AppKit
import SwiftUI

// 9.2: the last three copies are back in the menu bar panel (7.24, after
// Paste), and so is Retry when the history's storage is locked. 9.0's new
// panel had left both out without saying so.

/// Puts a copy back on the clipboard and pastes it into the app that was in
/// front when the panel opened. The nonactivating panel gives up the keys
/// before preparing a paste; neither a newer panel nor a different app may
/// inherit an asynchronous delivery.
@MainActor
enum AOMMenuBarPanelClips {
    static let limit = 3

    /// The newest copies that haven't expired.
    static func rows(_ entries: [ClipboardEntry], now: Date = Date()) -> [ClipboardEntry] {
        Array(entries.lazy.filter { !$0.hasExpired(at: now) }.prefix(limit))
    }

    static func symbol(_ kind: ClipboardEntry.Kind) -> String {
        switch kind {
        case .text: "text.alignleft"
        case .link: "link"
        case .image: "photo"
        case .file: "doc"
        case .color: "paintpalette"
        }
    }

    /// "now", "12 min", "3 h", "2 d".
    static func ago(_ date: Date, now: Date = Date()) -> String {
        let seconds = max(0, now.timeIntervalSince(date))
        if seconds < 60 { return "now" }
        if seconds < 3_600 { return "\(Int(seconds / 60)) min" }
        if seconds < 86_400 { return "\(Int(seconds / 3_600)) h" }
        return "\(Int(seconds / 86_400)) d"
    }

    static func mayOfferManualPaste(_ outcome: ClipboardPasteDelivery.Outcome, sameVersion: Bool) -> Bool {
        switch outcome {
        case .pasted, .cancelled, .clipboardChanged: false
        case .unavailable, .permissionDenied, .activationTimedOut: sameVersion
        }
    }

    /// The row can outlive its visibility while an image is being prepared.
    /// Check the same history scope when admitting and delivering the copy.
    static func current(_ clip: ClipboardLibraryIntent, in store: ClipboardStore) -> ClipboardEntry? {
        guard store.settings.enabled, !store.paused else { return nil }
        return clip.resolve(store.visibleEntries().first { $0.id == clip.id })
    }

    /// `closingPanel`: a click on the row. Without it the panel stays, and
    /// the copy only goes to the clipboard.
    static func paste(_ clip: ClipboardLibraryIntent, copyOnly: Bool, closingPanel: Bool = false) {
        let panel = AOMStatusPanelController.shared
        let store = ClipboardStore.shared
        let foreground = NSWorkspace.shared.frontmostApplication
        let liveEntry = { Self.current(clip, in: store) }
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
                version = try await clip.writeVersion(to: store,
                    plainText: canPaste && store.settings.pastesPlainText(into: target?.bundleIdentifier),
                    playSound: false, current: current)
            } catch is CancellationError {
                return
            } catch {
                if requestStillCurrent() { GestureHUD.shared.show(title: "Couldn't Copy", detail: "Select the item again.") }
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

/// The Now page's copies: a click pastes into the app in front, ⌥-click only
/// copies. A history that can't be saved says so in their place, with the one
/// button that helps. Nothing copied yet draws nothing.
struct AOMPanelClipsCard: View {
    @ObservedObject var model: AOMMenuBarPanelModel
    let actions: AOMMenuBarPanelActions
    @ObservedObject private var clipboard = ClipboardStore.shared
    @ObservedObject private var preferences = ClipboardPreferences.shared

    var body: some View {
        let state = AOMPanelClipboardState.current(model, clipboard)
        let clips = clipboard.paused || !clipboard.settings.enabled ? []
            : clipboard.visiblePrefix(AOMMenuBarPanelClips.limit, unexpiredAt: Date())
        Group {
            if state.hasProblem || !clips.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    if state.hasProblem { problem(state) }
                    ForEach(clips) { row($0) }
                }
                .padding(AOMSpace.x2)
                .aomPanelTile()
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Recent copies")
                .onAppear(perform: resized)
                .onDisappear(perform: resized)
                .onChange(of: clips.count) { _, _ in resized() }
                .onChange(of: state.hasProblem) { _, _ in resized() }
            }
        }
    }

    /// The panel is as tall as its page, so it follows the rows.
    private func resized() { DispatchQueue.main.async { actions.resized() } }

    private func problem(_ state: AOMPanelClipboardState) -> some View {
        HStack(spacing: AOMSpace.x2) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(AOMColor.warningText)
                .frame(width: AOMIcon.identityRow).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(state.detail).aomText(AOMFont.body.weight(.medium), AOMColor.text)
                Text("New copies aren't saved").aomText(AOMFont.caption, AOMColor.textGuide)
            }
            .lineLimit(1)
            Spacer(minLength: 0)
            if state.control == .retry {
                Button("Retry") { Task { await ClipboardStore.shared.retrySavingNow() } }
            } else {
                Button("Settings…") { actions.close(); AOMSettingsLink.open(.clipboard) }
            }
        }
        .padding(.horizontal, AOMSpace.x2)
        .frame(minHeight: AOMSize.rowDetail)
    }

    private func row(_ entry: ClipboardEntry) -> some View {
        let clip = ClipboardLibraryIntent(entry)
        let direct = clipboard.settings.pasteDirectly && model.accessibilityTrusted
        let title = ClipboardVeil.name(entry).replacingOccurrences(of: "\n", with: " ")
        return Button {
            AOMMenuBarPanelClips.paste(clip, copyOnly: !direct || NSEvent.modifierFlags.contains(.option), closingPanel: true)
        } label: {
            HStack(spacing: AOMSpace.x2) {
                AOMRowIcon(symbol: AOMMenuBarPanelClips.symbol(entry.kind))
                Text(title).aomText(AOMFont.body, AOMColor.text)
                Spacer(minLength: AOMSpace.x2)
                Text(AOMMenuBarPanelClips.ago(entry.lastCopiedAt)).aomText(AOMFont.caption.monospacedDigit(), AOMColor.textGuide).fixedSize()
            }
            .lineLimit(1)
            .padding(.horizontal, AOMSpace.x2)
            .frame(minHeight: AOMSize.rowSingle)
            .contentShape(Rectangle())
        }
        .buttonStyle(AOMRowButtonStyle(radius: AOMRadius.control))
        .help(direct ? "Paste into the app in front (⌥-click copies)" : "Copy to the clipboard")
        .contextMenu {
            if direct {
                Button("Paste") { AOMMenuBarPanelClips.paste(clip, copyOnly: false, closingPanel: true) }
            }
            Button("Copy") { AOMMenuBarPanelClips.paste(clip, copyOnly: true) }
        }
        .accessibilityLabel(title)
        .accessibilityHint(direct ? "Pastes it into the app in front" : "Copies it to the clipboard")
        .accessibilityAction(named: "Copy") { AOMMenuBarPanelClips.paste(clip, copyOnly: true) }
    }
}
