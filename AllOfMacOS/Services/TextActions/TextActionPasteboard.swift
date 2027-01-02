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
        guard AXIsProcessTrusted(), !app.isTerminated,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier,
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

    /// At the point of an explicit Text Actions edit, ask the precise
    /// screen and secure-input state. The two existing selection readers
    /// keep their shared isReading gate and their own restoration policy.
    static func canAct(from app: NSRunningApplication) -> Bool {
        AXIsProcessTrusted() && !app.isTerminated && !ScreenLock.isLocked
            && !IsSecureEventInputEnabled()
            && NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier
    }

    /// Holds AOM's clipboard history; call the returned closure to let it go.
    /// A pause the person set stays as it was.
    static func holdHistory(originalWasRestored: @escaping () -> Bool = { true }) -> () -> Void {
        // 7.27: a counted hold, separate from the user's pause.
        ClipboardStore.shared.beginInternalSuppression(originalWasRestored: originalWasRestored)
    }

    /// Whether a selection is being read with ⌘C now, here or for an
    /// automation: a second one would take the first one's copy for the
    /// person's clipboard, and put that back. On the main thread only, like
    /// everything here.
    nonisolated(unsafe) static var isReading = false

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

    /// Reads the selection by pressing ⌘C in `app`, then puts the clipboard
    /// back. Returns the plain text, or nil when nothing text-like was copied
    /// (files from Finder, an image, nothing at all). `automatic`: nobody
    /// asked for it by hand, so it isn't done over a clipboard that takes long
    /// to put aside (9.2).
    static func readSelectionWithCopy(in app: NSRunningApplication, automatic: Bool, completion: @escaping (String?) -> Void) {
        guard !isReading, !IsSecureEventInputEnabled() else { completion(nil); return }
        let pasteboard = NSPasteboard.general
        let before = pasteboard.changeCount
        guard let saved = automatic ? PasteboardSnapshot.bounded(pasteboard) : .capture(pasteboard) else { completion(nil); return }
        var isBack = true
        let hold = holdHistory(originalWasRestored: { isBack })
        isReading = true
        func release() { isReading = false; hold() }
        guard press(keyC, in: app) else { release(); completion(nil); return }
        waitForChange(from: before) { changed in
            guard changed else { isBack = pasteboard.changeCount == before; release(); completion(nil); return }
            let copied = pasteboard.changeCount
            let types = pasteboard.types?.map(\.rawValue) ?? []
            let string = pasteboard.string(forType: .string)
            // Put it back unless someone else wrote to the clipboard meanwhile.
            isBack = pasteboard.changeCount == copied && saved.restore(to: pasteboard)
            release()
            completion(TextActionsGate.copiedText(string: string, types: types))
        }
    }

    /// Puts `text` on the clipboard (marked transient), presses ⌘V in `app`
    /// and puts the clipboard back. 9.2: typed instead over a clipboard that
    /// is too large to put aside.
    static func paste(_ text: String, into app: NSRunningApplication, completion: @escaping (Bool) -> Void) {
        guard !text.isEmpty, !IsSecureEventInputEnabled() else { completion(false); return }
        let pasteboard = NSPasteboard.general
        guard let saved = PasteboardSnapshot.bounded(pasteboard) else {
            ActionExecutor.typeReplacementText(text, into: app) { typed in DispatchQueue.main.async { completion(typed) } }
            return
        }
        let release = holdHistory()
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
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            MainActor.assumeIsolated {
                guard pasteboard.changeCount == ours, press(keyV, in: app) else {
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
        }
    }

    typealias PasteAuthorization = @MainActor (@escaping @MainActor (Bool) -> Void) -> Void

    /// A contextual replacement differs from ordinary dictation. Snapshot
    /// using main's existing bounded policy and verify the original selection
    /// before publishing transformed text. Never fall through to unverified
    /// typing after the snapshot or authorization failed.
    static func pasteVerified(_ text: String, into app: NSRunningApplication,
                              shouldContinue: @escaping @MainActor () -> Bool,
                              authorizePress: @escaping PasteAuthorization,
                              completion: @escaping (Bool) -> Void) {
        guard !text.isEmpty, !isReading, shouldContinue(), canAct(from: app) else {
            completion(false); return
        }
        let pasteboard = NSPasteboard.general
        let before = pasteboard.changeCount
        guard let saved = PasteboardSnapshot.bounded(pasteboard), pasteboard.changeCount == before else {
            completion(false); return
        }
        var consumedAuthorization = false
        @MainActor func authorized(_ allowed: Bool) {
            guard !consumedAuthorization else { return }
            consumedAuthorization = true
            // The slow selection check has finished: no new clipboard item
            // was exposed while waiting for the other process to answer.
            guard allowed, !isReading, shouldContinue(), canAct(from: app),
                  pasteboard.changeCount == before else { completion(false); return }
            // Use the same reservation as both main's existing readers
            // while our temporary item is present; no reader may mistake
            // the transformed text for the user's original clipboard.
            isReading = true
            var restored = true
            let release = holdHistory(originalWasRestored: { restored })
            @MainActor func finish(_ ok: Bool) {
                isReading = false
                release()
                completion(ok)
            }
            guard shouldContinue(), pasteboard.changeCount == before else {
                restored = pasteboard.changeCount == before
                finish(false); return
            }
            pasteboard.clearContents()
            let item = NSPasteboardItem()
            item.setString(text, forType: .string)
            item.setData(Data(), forType: transientType)
            guard pasteboard.writeObjects([item]) else {
                restored = saved.restore(to: pasteboard)
                finish(false); return
            }
            let ours = pasteboard.changeCount
            guard shouldContinue(), canAct(from: app), pasteboard.changeCount == ours, press(keyV, in: app) else {
                restored = pasteboard.changeCount == ours && saved.restore(to: pasteboard)
                finish(false); return
            }
            // Send once immediately after authorization, and restore only
            // our own revision after the app has had time to read it.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                MainActor.assumeIsolated {
                    restored = pasteboard.changeCount == ours && saved.restore(to: pasteboard)
                    finish(true)
                }
            }
        }
        authorizePress(authorized)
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
        guard !isReading, !isCancelled(), let app, canAct(from: app) else { completion(false); return }
        let pasteboard = NSPasteboard.general
        let before = pasteboard.changeCount
        guard press(keyC, in: app) else {
            guard !isCancelled(), canAct(from: app), pasteboard.changeCount == before else { completion(false); return }
            completion(copy(selection.text)); return
        }
        waitForChange(from: before, timeout: 0.5) { changed in
            guard !isReading, !isCancelled(), canAct(from: app) else { completion(false); return }
            if changed {
                let version = pasteboard.changeCount
                let types = pasteboard.types?.map(\.rawValue) ?? []
                guard !types.contains("com.apple.is-remote-clipboard"),
                      AOMPasteboardPrivacy.markerTypes.isDisjoint(with: types),
                      pasteboard.string(forType: .string)?.isEmpty == false,
                      pasteboard.changeCount == version else { completion(false); return }
                completion(true); return
            }
            // A pending older copy may not overwrite the user's new item.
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
