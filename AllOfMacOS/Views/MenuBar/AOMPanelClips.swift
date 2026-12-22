import AOMCore
import AppKit
import SwiftUI

// 9.2: the last three copies are back in the menu bar panel (7.24, after
// Paste), and so is Retry when the history's storage is locked. 9.0's new
// panel had left both out without saying so.

/// An actionable row binds to the revision and privacy state the person saw.
/// It keeps neither the payload nor a plaintext title.
struct AOMPanelClipTarget {
    let intent: ClipboardLibraryIntent
    let concealed: Bool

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
    static let limit = 3

    /// The newest copies that haven't expired; a secret keeps its place and
    /// shows as one.
    static func rows(_ entries: [ClipboardEntry], now: Date = Date(),
                     conceals: (ClipboardEntry) -> Bool) -> [(ClipboardEntry, AOMPanelClipTarget)] {
        var result: [(ClipboardEntry, AOMPanelClipTarget)] = []
        for entry in entries where !entry.hasExpired(at: now) {
            result.append((entry, AOMPanelClipTarget(intent: ClipboardLibraryIntent(entry), concealed: conceals(entry))))
            if result.count == limit { break }
        }
        return result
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

    /// `closingPanel`: a click on the row. Without it the panel stays, and
    /// the copy only goes to the clipboard.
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

/// The Now page's copies: a click pastes into the app in front, ⌥-click only
/// copies. A history that can't be saved says so in their place, with the one
/// button that helps. Nothing copied yet draws nothing.
struct AOMPanelClipsCard: View {
    @ObservedObject var model: AOMMenuBarPanelModel
    let actions: AOMMenuBarPanelActions
    @ObservedObject private var clipboard = ClipboardStore.shared
    // The lock label follows the privacy setting at once.
    @ObservedObject private var preferences = ClipboardPreferences.shared

    var body: some View {
        let state = AOMPanelClipboardState.current(model, clipboard)
        let clips = clipboard.paused || !clipboard.settings.enabled ? []
            : AOMMenuBarPanelClips.rows(clipboard.visibleEntries()) { ClipboardSecretDisplay.conceals($0) }
        Group {
            if state.hasProblem || !clips.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    if state.hasProblem { problem(state) }
                    ForEach(clips, id: \.0.id) { entry, clip in row(entry, clip) }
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
                Text("New copies aren’t being saved").aomText(AOMFont.caption, AOMColor.textGuide)
            }
            .lineLimit(1)
            Spacer(minLength: 0)
            if state.control == .retry {
                Button("Retry") { Task { await ClipboardStore.shared.retrySavingNow() } }
            } else {
                Button("Settings…") { actions.close(); AOMModuleSwitches.openSettings(.clipboard) }
            }
        }
        .padding(.horizontal, AOMSpace.x2)
        .frame(minHeight: AOMSize.rowDetail)
    }

    private func row(_ entry: ClipboardEntry, _ clip: AOMPanelClipTarget) -> some View {
        let title = clip.concealed ? ClipboardSecretDisplay.rowLabel : entry.title.replacingOccurrences(of: "\n", with: " ")
        return Button {
            AOMMenuBarPanelClips.paste(clip, copyOnly: NSEvent.modifierFlags.contains(.option), closingPanel: true)
        } label: {
            HStack(spacing: AOMSpace.x2) {
                AOMRowIcon(symbol: clip.concealed ? "lock.fill" : AOMMenuBarPanelClips.symbol(entry.kind))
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
        .help("Paste into the app in front (⌥-click copies)")
        .contextMenu {
            Button("Paste") { AOMMenuBarPanelClips.paste(clip, copyOnly: false, closingPanel: true) }
            Button("Copy") { AOMMenuBarPanelClips.paste(clip, copyOnly: true) }
        }
        .accessibilityLabel(title)
        .accessibilityHint("Pastes it into the app in front")
        .accessibilityAction(named: "Copy") { AOMMenuBarPanelClips.paste(clip, copyOnly: true) }
    }
}
