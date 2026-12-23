import AppKit
import ApplicationServices

struct AccessibilityElementSelector {
    var title: String
    var identifier: String
    var role: String
    func matches(title actualTitle: String, identifier actualID: String, role actualRole: String) -> Bool {
        (!title.isEmpty || !identifier.isEmpty) && (title.isEmpty || title == actualTitle) &&
            (identifier.isEmpty || identifier == actualID) && (role.isEmpty || role == actualRole)
    }
}

enum AccessibilityAutomation {
    static func perform(_ action: TriggerAction, isCancelled: @escaping () -> Bool = { false }, completion: @escaping (Bool) -> Void) {
        let p = action.parameters
        let target = p.targetApplicationBundleID.flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0).first }
            ?? (p.targetApplicationBundleID?.isEmpty != false ? NSWorkspace.shared.frontmostApplication : nil)
        guard let target, !target.isTerminated, AXIsProcessTrusted() else { completion(false); return }
        let selector = AccessibilityElementSelector(title: p.uiElementTitle ?? "", identifier: p.uiElementIdentifier ?? "", role: p.uiElementRole ?? "")
        guard !selector.title.isEmpty || !selector.identifier.isEmpty else { completion(false); return }
        let pid = target.processIdentifier
        DispatchQueue.global(qos: .userInitiated).async {
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 0.2)
            var queue: [(AXUIElement, Int)] = [(app, 0)]
            var offset = 0
            var found: AXUIElement?
            let deadline = ProcessInfo.processInfo.systemUptime + 5
            // 7.63: one batched request per element, as click hints and the
            // reference window and click-hint apps read; it was four round trips.
            let names = [kAXTitleAttribute, kAXIdentifierAttribute, kAXRoleAttribute, kAXChildrenAttribute] as CFArray
            while offset < queue.count, offset < 2_000, ProcessInfo.processInfo.systemUptime < deadline {
                let (element, depth) = queue[offset]; offset += 1
                // A limit holds for the element it is set on only.
                AXUIElementSetMessagingTimeout(element, 0.2)
                var values: CFArray?
                guard AXUIElementCopyMultipleAttributeValues(element, names, [], &values) == .success,
                      let list = values as? [AnyObject], list.count == 4 else { continue }
                if selector.matches(title: list[0] as? String ?? "", identifier: list[1] as? String ?? "",
                                    role: list[2] as? String ?? "") { found = element; break }
                guard depth < 12, let elements = list[3] as? [AXUIElement] else { continue }
                queue.append(contentsOf: elements.prefix(max(0, 2_000 - queue.count)).map { ($0, depth + 1) })
            }
            DispatchQueue.main.async {
                guard !isCancelled(), !target.isTerminated, let found else { completion(false); return }
                let value = action.actionType == .setAccessibilityValue ? p.uiElementValue ?? "" : nil
                DispatchQueue.global(qos: .userInitiated).async {
                    let succeeded = use(found, settingTo: value)
                    DispatchQueue.main.async { completion(succeeded) }
                }
            }
        }
    }

    /// Presses an element, or gives it a value. 9.2: off the main thread, with
    /// a limit. A button that opens a dialog answers in many apps only when the
    /// dialog is closed, and all of AOM waited with it. An answer that is late
    /// isn't a failure: the press got there.
    private static func use(_ element: AXUIElement, settingTo value: String?) -> Bool {
        AXUIElementSetMessagingTimeout(element, 1)
        if let value { return AXUIElementSetAttributeValue(element, kAXValueAttribute as CFString, value as CFString) == .success }
        let result = AXUIElementPerformAction(element, kAXPressAction as CFString)
        return result == .success || result == .cannotComplete
    }

    static func sendShortcut(_ p: ActionParameters) -> Bool {
        guard let bundle = p.targetApplicationBundleID, !bundle.isEmpty,
              let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first,
              !app.isTerminated, let code = p.shortcutKeyCode, AXIsProcessTrusted() else { return false }
        let source = CGEventSource(stateID: .hidSystemState)
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: false) else { return false }
        let flags = ClickPlan.flags(from: p.shortcutModifiers)
        down.flags = flags; up.flags = flags
        down.setIntegerValueField(.eventSourceUserData, value: SyntheticInput.selfTag)
        up.setIntegerValueField(.eventSourceUserData, value: SyntheticInput.selfTag)
        down.postToPid(app.processIdentifier); up.postToPid(app.processIdentifier)
        return true
    }
}
