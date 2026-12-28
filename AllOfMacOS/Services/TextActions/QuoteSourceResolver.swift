import AOMCore
import AppKit
import Carbon
import ApplicationServices

/// A source is only a hint if either the document or the selection could have changed.
enum QuoteSourceResolver {
    static func source(of selection: TextSelection) async -> QuoteSource? {
        guard selection.source == .accessibility, let bundle = selection.bundleID,
              TextActionsGate.check(selection.attributes) == nil,
              await allowed(selection.pid, bundle), !Task.isCancelled else { return nil }
        if PaletteBrowserTabs.browsers.contains(where: { $0.bundleID == bundle }) {
            // Confirm a normal window before asking even Accessibility for its URL.
            guard let first = await NormalWindowTabReader.active(in: bundle),
                  let before = await snapshot(selection, bundle),
                  first.url.utf8.elementsEqual(before.address.utf8),
                  let last = await NormalWindowTabReader.active(in: bundle),
                  first == last, first.url.utf8.elementsEqual(last.url.utf8),
                  await snapshot(selection, bundle) == before, !Task.isCancelled else { return nil }
            return QuoteFormatter.source(title: first.title, url: first.url)
        }
        guard let before = await snapshot(selection, bundle),
              let file = URL(string: before.address), file.isFileURL,
              (file.host ?? "").isEmpty, file.path != "/", !file.lastPathComponent.isEmpty,
              await snapshot(selection, bundle) == before, !Task.isCancelled else { return nil }
        return QuoteSource(title: file.lastPathComponent)
    }

    private struct Snapshot: Equatable {
        let address: String
        let window: TextSelectionElement
        let range: TextSelectionRange?
        let bounds: CGRect?
    }

    @MainActor private static func allowed(_ pid: pid_t, _ bundle: String) -> Bool {
        let app = NSWorkspace.shared.frontmostApplication
        let suppression = TriggerSuppression.shared
        let environment = TextActionsEnvironment(isTrusted: AXIsProcessTrusted(), automationOn: AutomationGate.isOn,
            paused: suppression.isPaused || suppression.isPaused(forApp: bundle),
            secureInput: IsSecureEventInputEnabled(), screenLocked: ScreenLock.isLocked, bundleID: bundle)
        return app?.processIdentifier == pid && app?.bundleIdentifier == bundle &&
            TextActionsGate.check(environment, settings: TextActionsPreferences.shared.settings, automatic: false) == nil
    }

    private static func snapshot(_ selection: TextSelection, _ bundle: String) async -> Snapshot? {
        guard await allowed(selection.pid, bundle), !Task.isCancelled else { return nil }
        let result: Snapshot? = await withCheckedContinuation { continuation in
            TextSelectionReader.queue.async {
                continuation.resume(returning: inspect(selection, bundle))
            }
        }
        guard await allowed(selection.pid, bundle) else { return nil }
        return result
    }

    private static func inspect(_ selection: TextSelection, _ bundle: String) -> Snapshot? {
        guard let original = selection.element,
              let (attrs, current) = TextSelectionReader.readAttributes(pid: selection.pid),
              original == current, TextActionsGate.check(attrs) == nil, !attrs.isControl,
              attrs.selectedText?.utf8.elementsEqual(selection.text.utf8) == true,
              attrs.range == selection.attributes.range else { return nil }
        if let range = attrs.range {
            guard range.length > 0 else { return nil }
        } else {
            // Chromium can expose text markers instead of a CFRange.
            guard let bounds = attrs.bounds, !bounds.isEmpty, bounds == selection.attributes.bounds else { return nil }
        }
        let app = AOMAX.app(selection.pid)
        AXUIElementSetMessagingTimeout(app, TextSelectionReader.readTimeout)
        guard let window = TextSelectionReader.element(app, kAXFocusedWindowAttribute),
              let owner = TextSelectionReader.element(current.element, kAXWindowAttribute),
              CFEqual(owner, window) else { return nil }
        AXUIElementSetMessagingTimeout(window, TextSelectionReader.readTimeout)
        let web = PaletteBrowserTabs.browsers.contains { $0.bundleID == bundle }
        let address: String
        if web {
            guard attrs.role == "AXWebArea", !attrs.isSettable,
                  let url = AOMAX.attribute(current.element, kAXURLAttribute) as? URL else { return nil }
            address = url.absoluteString
        } else {
            guard attrs.role == "AXTextArea" || attrs.role == "AXStaticText",
                  let path = TextSelectionReader.string(window, kAXDocumentAttribute),
                  let document = URL(string: path), document.isFileURL else { return nil }
            address = path
        }
        return Snapshot(address: address, window: TextSelectionElement(window),
                        range: attrs.range, bounds: attrs.bounds)
    }
}
