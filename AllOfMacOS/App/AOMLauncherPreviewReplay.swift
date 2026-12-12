#if DEBUG || AOM_INTERNAL_PREVIEWS
import AOMCore
import AppKit

/// A real controller callback after preview activation, then a plain close
/// and the same callback again. Do not race three deadlines from AppState.init
/// against Workspace's startup activation, or pass a dismissal action (which
/// intentionally discards the kept view). No event injection or registration.
@MainActor
final class AOMLauncherPreviewReplay {
    static let shared = AOMLauncherPreviewReplay()
    private weak var coldPanel: AOMLauncherPanel?
    private weak var coldContent: NSView?
    private var coldTicket: Int?
    private(set) var stage = "idle"
    private(set) var editorKept: [Bool] = []

    func startIfRequested() {
        let args = ProcessInfo.processInfo.arguments
        guard PresetManager.isUIPreview, args.contains("--aom-preview-launcher"),
              args.contains("--aom-preview-launcher-global"), stage == "idle" else { return }
        stage = "starting"
        // Wait only for the preview harness to finish activating Workspace,
        // before calling the Carbon entry point with the normal deadline.
        DispatchQueue.main.async { self.begin(remaining: 60) }
    }

    private func begin(remaining: Int) {
        if ProcessInfo.processInfo.arguments.contains("--aom-preview-activate"),
           !NSApp.isActive || NSApp.keyWindow == nil ||
            NSWorkspace.shared.frontmostApplication?.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            guard remaining > 0 else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0 / 60) { self.begin(remaining: remaining - 1) }
            return
        }
        stage = "cold"
        AOMLauncherController.shared.toggleFromGlobalShortcut()
    }

    func cancelled(expired: Bool) {
        guard stage == "cold" || stage == "warm" else { return }
        stage += expired ? "-expired" : "-cancelled"
    }

    func presented(_ panel: AOMLauncherPanel, request: LauncherKeyboardHandoff) {
        guard stage != "idle", request.entry == .globalShortcut, panel.queryOwnsEditor else { return }
        editorKept.append(request.kept)
        if stage == "warm" {
            guard let coldTicket, request.ticket == (coldTicket &+ 1),
                  request.kept, sameHost(panel) else { stage = "replaced"; return }
            stage = "verified"
            return
        }
        guard stage == "cold", !request.kept,
              ProcessInfo.processInfo.arguments.contains("--aom-preview-launcher-reopen") else { return }
        coldPanel = panel
        coldContent = panel.contentView
        coldTicket = request.ticket
        stage = "presented"
        DispatchQueue.main.async { [weak panel] in
            guard let panel, self.sameHost(panel), panel.isVisible, panel.alphaValue == 1,
                  panel.isKeyWindow, NSApp.keyWindow === panel, panel.queryOwnsEditor,
                  panel.attachedSheet == nil, NSApp.modalWindow == nil else { return }
            self.stage = "dismissing"
            AOMLauncherController.shared.dismiss(restoringFocus: false)
        }
    }

    /// Called only after orderOut, keep and the end of the fade, not when
    /// dismiss merely sets hiding=true and isVisible already reads false.
    func didDismiss(_ panel: AOMLauncherPanel, ticket: Int) {
        guard stage == "dismissing", ticket == coldTicket,
              !panel.isVisible, sameHost(panel) else { return }
        stage = "retained"
        DispatchQueue.main.async { [weak panel] in
            guard let panel, !panel.isVisible, self.sameHost(panel),
                  panel.attachedSheet == nil, NSApp.modalWindow == nil else { return }
            self.stage = "warm"
            AOMLauncherController.shared.toggleFromGlobalShortcut()
        }
    }

    func sameHost(_ panel: AOMLauncherPanel) -> Bool {
        guard let coldContent else { return false }
        return panel === coldPanel && panel.contentView === coldContent
    }
}
#endif
