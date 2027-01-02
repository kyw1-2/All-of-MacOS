import AOMCore
import AppKit
import Carbon

/// Keys pressed in the app that holds the selection, and the clipboard
/// borrowed for a moment: reading a selection with ⌘C or pasting a result
/// with ⌘V, then putting the person's clipboard back. AOM's clipboard
/// history is held meanwhile, so neither the borrowed copy nor the restore
/// lands in it (`ClipboardStore` skips every change while it is paused and
/// takes the pasteboard's count again when it resumes). The temporary item
/// AOM writes also carries the nspasteboard.org transient marker, which
/// other clipboard managers skip.
@MainActor
enum TextActionPasteboard {
    static let transientType = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")
    /// AOM's synthetic events carry this tag, so its own monitors ignore them.
    static let syntheticTag: Int64 = SyntheticInput.selfTag

    static let keyC: CGKeyCode = 8
    static let keyV: CGKeyCode = 9
    static let keyX: CGKeyCode = 7

    /// Presses ⌘ and `key` in `app` only, never in whatever else is in front.
    /// Held modifiers do not leak in: the event carries ⌘ alone.
    static func press(_ key: CGKeyCode, in app: NSRunningApplication) -> Bool {
        guard canRead(from: app),
              let source = CGEventSource(stateID: .privateState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: false) else { return false }
        for event in [down, up] {
            event.flags = .maskCommand
            event.setIntegerValueField(.eventSourceUserData, value: syntheticTag)
            event.postToPid(app.processIdentifier)
        }
        return true
    }

    /// Holds AOM's clipboard history; call the returned closure to let it go.
    /// A pause the person set stays as it was.
    static func holdHistory(originalWasRestored: @escaping () -> Bool = { true }) -> () -> Void {
        // 7.27: a counted hold, separate from the user's pause.
        ClipboardStore.shared.beginInternalSuppression(originalWasRestored: originalWasRestored)
    }

    /// Calls `done` once the clipboard changes after `before` and has been
    /// still for a moment (some apps write in steps), or with false after
    /// `timeout`.
    static func waitForChange(from before: Int, timeout: TimeInterval = 0.6, _ done: @escaping (Bool) -> Void) {
        let pasteboard = NSPasteboard.general
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        var seen: Int?
        func check() {
            let count = pasteboard.changeCount
            // 7.27: the deadline first. It was only checked while the count
            // was unchanged, so an app writing in steps kept this waiting.
            if ProcessInfo.processInfo.systemUptime >= deadline {
                done(count != before && seen == count); return
            }
            if count != before {
                if seen == count { done(true); return }
                seen = count
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { MainActor.assumeIsolated { check() } }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { MainActor.assumeIsolated { check() } }
    }

    private static var borrowing = false

    static func canRead(from app: NSRunningApplication) -> Bool {
        AXIsProcessTrusted() && !app.isTerminated && !ScreenLock.isLockedForPolling
            && !IsSecureEventInputEnabled()
            && NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier
    }

    /// Known-safe evidence for a borrowed copy. macOS does not expose a
    /// trustworthy general pasteboard writer PID; matching front PID alone
    /// must never be treated as proof that a remote/private update was ours.
    nonisolated static func acceptsCopy(types: [String], asked: pid_t?, front: pid_t?, allowed: Bool) -> Bool {
        guard allowed, let asked, asked == front else { return false }
        return !types.contains("com.apple.is-remote-clipboard") && AOMPasteboardPrivacy.markerTypes.isDisjoint(with: types)
    }

    /// A known focus cannot be replaced by an unknown or different AX field.
    /// Unknown initial focus is the reason some apps need the fallback at all.
    nonisolated static func knownFocusMatches(_ expected: AXUIElement?, actual: AXUIElement?) -> Bool {
        guard let expected else { return true }
        return actual.map { CFEqual(expected, $0) } ?? false
    }

    /// Reads the selection using one common reservation for both Text Actions
    /// and Automation's AX fallback. A second borrower cannot consume the
    /// first probe's response or save its temporary clipboard as the original.
    static func borrowSelection(in app: NSRunningApplication, automatic: Bool, isCancelled: @escaping () -> Bool,
                                completion: @escaping (String?, [String]) -> Void) {
        guard !borrowing, !isCancelled(), app.processIdentifier != getpid(), canRead(from: app) else {
            completion(nil, []); return
        }
        let pasteboard = NSPasteboard.general, original = pasteboard.changeCount
        // Concealed or transient clipboard contents are not ours to inspect.
        guard !AOMPasteboardPrivacy.isMarkedPrivate(pasteboard), pasteboard.changeCount == original else {
            completion(nil, []); return
        }
        borrowing = true
        let focus = AOMAX.focusedElement(timeout: 0.08, pid: app.processIdentifier)
        var interrupted = false
        var waitingForSnapshot = true
        var finished = false
        let center = NSWorkspace.shared.notificationCenter
        let observer = center.addObserver(forName: NSWorkspace.didActivateApplicationNotification,
                                          object: nil, queue: .main) { notification in
            let pid = (notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
            MainActor.assumeIsolated { if pid != app.processIdentifier { interrupted = true } }
        }
        // This listens only for input activity, not its contents. The monitor
        // spans both snapshotting and waiting for the probe's copy.
        guard let input = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown], handler: { event in
            guard event.cgEvent?.getIntegerValueField(.eventSourceUserData) != syntheticTag else { return }
            MainActor.assumeIsolated { interrupted = true }
        }) else {
            center.removeObserver(observer)
            borrowing = false
            completion(nil, [])
            return
        }
        @MainActor func originalFieldStillFocused() -> Bool {
            guard !interrupted, canRead(from: app) else { return false }
            guard let focus else { return true }
            let current = AOMAX.focusedElement(timeout: 0.08, pid: app.processIdentifier)
            return knownFocusMatches(focus, actual: current) && !interrupted && canRead(from: app)
        }
        var releaseHistory: (() -> Void)?
        var restoredOriginal = false
        @MainActor func finish(_ text: String?, _ types: [String] = [], saved: PasteboardSnapshot? = nil, restore version: Int? = nil) {
            guard !finished else { return }
            finished = true
            restoredOriginal = pasteboard.changeCount == original
            var delivered = text
            if let saved, let version {
                if originalFieldStillFocused(), pasteboard.changeCount == version {
                    restoredOriginal = saved.restore(to: pasteboard)
                    if !restoredOriginal { delivered = nil }
                } else { delivered = nil }
            }
            NSEvent.removeMonitor(input)
            center.removeObserver(observer)
            releaseHistory?()
            // A slow promised-data provider is not forcibly interrupted. Keep
            // its one reservation until it actually returns, without keeping
            // the keyboard monitor or an action completion waiting.
            if !waitingForSnapshot { borrowing = false }
            completion(isCancelled() ? nil : delivered, types)
        }
        let timeout = DispatchWorkItem {
            MainActor.assumeIsolated { if waitingForSnapshot { finish(nil) } }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + (automatic ? 1.0 : 3.0), execute: timeout)
        // A full snapshot may call the producer's promised-data provider.
        // Perform that work off-main and refuse incomplete snapshots.
        PasteboardSnapshot.capture(pasteboard, limit: (automatic ? 16 : 64) << 20) { saved in
            waitingForSnapshot = false
            timeout.cancel()
            if finished { borrowing = false; return }
            guard let saved, pasteboard.changeCount == original, !isCancelled(), !interrupted, canRead(from: app) else {
                finish(nil); return
            }
            guard originalFieldStillFocused() else { finish(nil); return }
            releaseHistory = holdHistory(originalWasRestored: { restoredOriginal })
            guard pasteboard.changeCount == original, press(keyC, in: app) else { finish(nil); return }
            let deadline = ProcessInfo.processInfo.systemUptime + 0.6
            var seen: Int?
            // The asynchronous capture completion and every scheduled
            // poll run on the main actor, including the shared reservation,
            // interruption flag and exactly-once finish state.
            @MainActor func poll() {
                // Once the probe's origin is uncertain, don't read or restore
                // any clipboard item, even if the original app later returns.
                guard !interrupted, canRead(from: app) else { finish(nil); return }
                let count = pasteboard.changeCount
                if count != original {
                    let types = pasteboard.types?.map(\.rawValue) ?? []
                    guard acceptsCopy(types: types, asked: app.processIdentifier,
                                      front: NSWorkspace.shared.frontmostApplication?.processIdentifier,
                                      allowed: canRead(from: app)) else { finish(nil); return }
                    // Some apps clear then write; require one stable reading.
                    if seen == count, !types.isEmpty {
                        guard originalFieldStillFocused(), pasteboard.changeCount == count else { finish(nil); return }
                        let text = pasteboard.string(forType: .string)
                        guard pasteboard.changeCount == count, canRead(from: app), !interrupted else { finish(nil); return }
                        finish(text, types, saved: saved, restore: count)
                        return
                    }
                    seen = count
                }
                guard ProcessInfo.processInfo.systemUptime < deadline else { finish(nil); return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { MainActor.assumeIsolated { poll() } }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { MainActor.assumeIsolated { poll() } }
        }
    }

    static func readSelectionWithCopy(in app: NSRunningApplication, automatic: Bool, isCancelled: @escaping () -> Bool = { false },
                                      completion: @escaping (String?) -> Void) {
        borrowSelection(in: app, automatic: automatic, isCancelled: isCancelled) { text, types in
            completion(TextActionsGate.copiedText(string: text, types: types))
        }
    }

    /// Puts `text` on the clipboard (marked transient), presses ⌘V in `app`
    /// and puts the clipboard back. 9.2: typed instead over a clipboard that
    /// is too large to put aside.
    typealias PasteAuthorization = @MainActor (@escaping @MainActor (Bool) -> Void) -> Void

    static func paste(_ text: String, into app: NSRunningApplication,
                      shouldContinue: @escaping @MainActor () -> Bool = { true },
                      authorizePress: PasteAuthorization? = nil,
                      completion: @escaping (Bool) -> Void) {
        guard !text.isEmpty, shouldContinue(), !IsSecureEventInputEnabled() else { completion(false); return }
        let pasteboard = NSPasteboard.general
        let before = pasteboard.changeCount
        guard let saved = PasteboardSnapshot.whole(pasteboard) else {
            // A contextual selection requires fresh authorization before
            // its write; do not bypass that in the type-text fallback.
            guard authorizePress == nil, shouldContinue() else { completion(false); return }
            ActionExecutor.typeReplacementText(text, into: app) { typed in
                AOMMain.async { completion(typed) }
            }
            return
        }
        var consumedAuthorization = false
        @MainActor func authorized(_ allowed: Bool) {
            guard !consumedAuthorization else { return }
            consumedAuthorization = true
            // Finish the potentially slow AX authorization before putting
            // anything on the global clipboard. Do not leave transformed
            // text available while another app is still answering.
            guard allowed, shouldContinue(), canRead(from: app), pasteboard.changeCount == before else {
                completion(false); return
            }
            let release = holdHistory()
            guard shouldContinue(), pasteboard.changeCount == before else { release(); completion(false); return }
            pasteboard.clearContents()
            let item = NSPasteboardItem()
            item.setString(text, forType: .string)
            item.setData(Data(), forType: transientType)
            guard pasteboard.writeObjects([item]) else {
                saved.restore(to: pasteboard)
                release()
                completion(false)
                return
            }
            let ours = pasteboard.changeCount
            @MainActor func send() {
                guard shouldContinue(), pasteboard.changeCount == ours, press(keyV, in: app) else {
                    if pasteboard.changeCount == ours { saved.restore(to: pasteboard) }
                    release()
                    completion(false)
                    return
                }
                // The app reads the clipboard when it handles ⌘V; wait before restoring.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    MainActor.assumeIsolated {
                        if pasteboard.changeCount == ours { saved.restore(to: pasteboard) }
                        release()
                        completion(true)
                    }
                }
            }
            // The contextual route just verified the exact selection. Post
            // straightaway rather than deliberately introducing another
            // focus-change window. Preserve the ordinary dictation route.
            if authorizePress != nil { send() }
            else { DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { MainActor.assumeIsolated { send() } } }
        }
        if let authorizePress, shouldContinue(), pasteboard.changeCount == before { authorizePress(authorized) }
        else { authorized(authorizePress == nil) }
    }

    /// A normal copy: the person asked for this text on the clipboard, so
    /// clipboard history keeps it like any copy.
    @discardableResult
    static func copy(_ text: String, to pasteboard: NSPasteboard = .general) -> Bool {
        pasteboard.clearContents()
        return pasteboard.setString(text, forType: .string)
    }

    /// Copies the selection the way the app would (keeping its formatting) by
    /// pressing ⌘C there; writes the plain text when the app does not respond.
    static func copySelection(_ selection: TextSelection, in app: NSRunningApplication?,
                              isCancelled: @escaping () -> Bool = { false }, completion: @escaping (Bool) -> Void) {
        guard !isCancelled() else { completion(false); return }
        let pasteboard = NSPasteboard.general
        let before = pasteboard.changeCount
        guard let app else {
            guard pasteboard.changeCount == before else { completion(false); return }
            completion(copy(selection.text)); return
        }
        guard canRead(from: app) else { completion(false); return }
        guard press(keyC, in: app) else {
            guard pasteboard.changeCount == before else { completion(false); return }
            completion(copy(selection.text)); return
        }
        waitForChange(from: before, timeout: 0.5) { changed in
            guard !isCancelled(), canRead(from: app) else { completion(false); return }
            if changed {
                let count = pasteboard.changeCount
                let types = pasteboard.types?.map(\.rawValue) ?? []
                guard acceptsCopy(types: types, asked: app.processIdentifier,
                                  front: NSWorkspace.shared.frontmostApplication?.processIdentifier, allowed: canRead(from: app)),
                      pasteboard.string(forType: .string)?.isEmpty == false,
                      pasteboard.changeCount == count else { completion(false); return }
                completion(true)
                return
            }
            // A different item may have arrived between polling and delivery,
            // or a write may still be in progress. Don't overwrite it.
            guard pasteboard.changeCount == before else { completion(false); return }
            completion(copy(selection.text))
        }
    }

    /// The clipboard's web address, for a Markdown link around the selection.
    static func clipboardURL() -> URL? {
        guard let string = NSPasteboard.general.string(forType: .string), string.count <= TextSelectionClassifier.tokenLimit else { return nil }
        return TextSelectionClassifier.link(in: string)?.url
    }
}
