import AOMCore
import AppKit
import SwiftUI

final class GestureHUD {
    static let shared = GestureHUD()
    private var sheet: FilesFloatingPanel?
    private var observer: NSObjectProtocol?

    func start() {
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(forName: .gestureDidFire, object: nil, queue: .main) { [weak self] notification in
            guard notification.userInfo?["quiet"] as? Bool != true,
                  let name = notification.userInfo?["name"] as? String else { return }
            let actions = notification.userInfo?["actions"] as? String ?? ""
            self?.show(title: name, detail: actions.isEmpty ? nil : actions, kind: .gesture)
        }
    }

    func show(_ text: String, kind: HUDFeedbackKind? = nil) {
        let lines = text.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
        let title = lines.first.map(String.init) ?? text
        let detail = lines.count > 1 ? String(lines[1]) : nil
        show(title: title, detail: detail, kind: kind)
    }

    func show(title: String, detail: String? = nil, icon: String? = nil, key: String? = nil,
              kind: HUDFeedbackKind? = nil, about subject: HUDSubject? = nil, value: Double? = nil, target: HUDTarget? = nil) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in
                self?.show(title: title, detail: detail, icon: icon, key: key, kind: kind, about: subject, value: value, target: target)
            }
            return
        }
        MainActor.assumeIsolated {
            HUDPresenter.shared.show(title: title, detail: detail, icon: icon, key: key,
                                     kind: kind ?? HUDPolicy.classifyLegacy(title: title, detail: detail),
                                     subject: subject, value: value, target: target)
        }
    }

    // MARK: Legacy notch geometry (also used by Menu Bar)

    /// The notch in screen coordinates, from the menu bar areas either side of it.
    static func notchRect(_ screen: NSScreen) -> CGRect? {
        guard screen.safeAreaInsets.top > 0, let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea else { return nil }
        return notchRect(frame: screen.frame, left: left, right: right, top: screen.safeAreaInsets.top)
    }

    /// Pure: the gap between the two top areas, as tall as the safe-area inset.
    static func notchRect(frame: CGRect, left: CGRect, right: CGRect, top: CGFloat) -> CGRect? {
        let width = right.minX - left.maxX
        guard width > 20, top > 0 else { return nil }
        return CGRect(x: left.maxX, y: frame.maxY - top, width: width, height: top)
    }

    /// The capture countdown can order the passive panel out synchronously.
    /// Other callers may provide a key so they dismiss only their own preview.
    func dismiss(key: String? = nil) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.dismiss(key: key) }
            return
        }
        MainActor.assumeIsolated { HUDPresenter.shared.dismiss(key: key) }
    }

    func toggleCheatSheet() {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in
                self?.toggleCheatSheet()
            }
            return
        }
        if let sheet, sheet.isVisible {
            closeCheatSheet()
            return
        }
        let front = ActionExecutor.externalBundleID
        showCheatSheet(triggers: ActionExecutor.cheatSheetTriggers(), bundleID: front)
    }

    @discardableResult
    func showCheatSheet(triggers: [Trigger], bundleID: String?) -> NSPanel {
        let size = NSSize(width: 760, height: 580)
        let panel = sheet ?? FilesFloatingPanel(size: size, label: "AOM Cheat Sheet")
        sheet = panel
        panel.allowsKey = true
        panel.onEscape = { [weak self] in self?.closeCheatSheet() }
        let hosting = NSHostingView(
            rootView: CheatSheetView(
                triggers: triggers,
                app: bundleID.map(AOMAppDisplayName.name) ?? "All Apps",
                bundleID: bundleID,
                close: { [weak self] in self?.closeCheatSheet() }
            )
        )
        hosting.sizingOptions = []
        panel.contentView = hosting
        panel.setContentSize(size)
        let screen = NSScreen.underPointer
        if let frame = screen?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2))
        }
        panel.alphaValue = 1
        panel.makeKeyAndOrderFront(nil)
        return panel
    }

    /// 9.3.1: lets it go. Put away, it kept the front app's whole menu and
    /// every automation in its views until AOM quit, though it is filled anew
    /// each time it opens.
    private func closeCheatSheet() {
        guard let panel = sheet else { return }
        sheet = nil
        panel.orderOut(nil)
        // Once the click or key that closed it is through with its views.
        DispatchQueue.main.async { panel.contentView = nil }
    }
}
