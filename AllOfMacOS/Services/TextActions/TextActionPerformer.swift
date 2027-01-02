import AOMCore
import AppKit

/// Runs one action on the selection and reports how it went. Each result is
/// real: a failure says why, nothing claims success it did not have.
@MainActor
enum TextActionPerformer {
    enum Outcome: Equatable {
        /// Done; the bar can go.
        case done
        /// Done, with a word the bar flashes ("Copied").
        case confirmed(String)
        case failed(title: String, detail: String)
    }

    /// The ChatGPT app: the classic one, or the current one that ships as
    /// "ChatGPT" with the `com.openai.codex` identifier.
    static let chatGPTBundleIDs = ["com.openai.chat", "com.openai.codex"]
    static let pinboardName = "Text Actions"

    /// Mirrors PopClip's configurable action payload without running scripts
    /// or sending selected text automatically to an external service.
    /// The user deliberately invokes the action and pastes after review.
    nonisolated static func preparedChatGPTPrompt(template: String, selection: String) -> String {
        let prompt = template.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else { return selection }
        if prompt.contains("{text}") {
            return prompt.replacingOccurrences(of: "{text}", with: selection)
        }
        return prompt + "\n\n" + selection
    }

    private static var chatGPTCache: (url: URL?, checked: TimeInterval)?

    static func chatGPTApplicationURL() -> URL? {
        let now = ProcessInfo.processInfo.systemUptime
        if let cache = chatGPTCache, now - cache.checked < 60 { return cache.url }
        let url = chatGPTBundleIDs.lazy.compactMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }.first
        chatGPTCache = (url, now)
        return url
    }

    /// Actions that put text into the app hide the bar first, so nothing of
    /// AOM's sits over the field while the app takes the change.
    static func hidesBarFirst(_ item: TextActionBarItem, variant: TextTransformVariant?, alternate: Bool,
                              editability: TextEditability) -> Bool {
        switch item.id {
        case .cut, .paste: return true
        case .calculate: return alternate && editability != .readOnly
        default: return item.id.isTransform && !alternate && editability != .readOnly
        }
    }

    static func perform(_ item: TextActionBarItem, variant: TextTransformVariant?, alternate: Bool,
                        selection: TextSelection, context: TextActionContext, settings: TextActionsSettings,
                        cancelled: AOMCancelFlag = AOMCancelFlag(), completion: @escaping (Outcome) -> Void) {
        guard !cancelled.isSet else { completion(selectionChanged); return }
        let app = NSRunningApplication(processIdentifier: selection.pid)
        let text = selection.text
        let traits = selection.traits
        switch item.id {
        case .copy:
            TextActionPasteboard.copySelection(selection, in: app, isCancelled: { cancelled.isSet }) { ok in
                completion(ok ? .confirmed("Copied") : .failed(title: "Couldn't Copy", detail: "The clipboard didn't take the text."))
            }
        case .cut:
            cut(selection, app: app, cancelled: cancelled, completion: completion)
        case .paste:
            let revision = NSPasteboard.general.changeCount
            withMutationTarget(selection, app: app, cancelled: cancelled) { target in
                guard target != nil, let app, !cancelled.isSet, !TextActionPasteboard.isReading,
                      TextActionPasteboard.canAct(from: app), NSPasteboard.general.changeCount == revision,
                      TextActionPasteboard.press(TextActionPasteboard.keyV, in: app) else {
                    completion(selectionChanged); return
                }
                completion(.done)
            }
        case .search:
            open(TextActionURLs.search(text, engine: settings.searchEngine, customTemplate: settings.customSearchURL),
                 failure: settings.searchEngine == .custom ? "The custom search address needs {query}." : "The search could not be opened.",
                 completion)
        case .githubSearch:
            open(TextActionURLs.gitHubSearch(text), failure: "The search could not be opened.", completion)
        case .openLink:
            open(traits.link, failure: "No app opens this link.", completion)
        case .newEmail:
            open(traits.email.flatMap(TextActionURLs.mail(to:)), failure: "No mail app is set up.", completion)
        case .lookUp:
            open(TextActionURLs.lookUp(text), failure: "Dictionary could not open the word.", completion)
        case .translate:
            let target = TextActionURLs.targetLanguage(for: text, from: settings.translateFrom, to: settings.translateTo)
            let sent = TextActionURLs.translationText(text)
            let whole = text.trimmingCharacters(in: .whitespacesAndNewlines)
            open(TextActionURLs.translate(text, translator: settings.translator, from: settings.translateFrom, to: target),
                 failure: "The translator could not be opened.") { outcome in
                // A link holds only so much: say so rather than drop text silently.
                if outcome == .done, sent.count < whole.count {
                    GestureHUD.shared.show(title: "Translating Part of the Text",
                                           detail: "The first \(sent.count.formatted()) of \(whole.count.formatted()) characters fit in the link.")
                }
                completion(outcome)
            }
        case .calculate:
            // Never in place of the amounts it was made from.
            if let total = context.total {
                completion(TextActionPasteboard.copy(total.formattedTotal) ? .confirmed("Copied")
                           : .failed(title: "Couldn't Copy", detail: "The clipboard didn't take the total."))
                return
            }
            guard let result = TextActionApplicability.calculation(context.calculation, for: traits) else {
                completion(.failed(title: "Nothing to Calculate", detail: "The selection is not a sum."))
                return
            }
            if alternate && selection.editability != .readOnly {
                replace(result.display, in: selection, app: app, cancelled: cancelled, completion: completion)
            } else {
                completion(TextActionPasteboard.copy(result.display) ? .confirmed("Copied")
                           : .failed(title: "Couldn't Copy", detail: "The clipboard didn't take the result."))
            }
        case .count:
            completion(.done)
        case .speak:
            TextCaptureSpeech.shared.toggle(String(text.prefix(TextActionApplicability.speakLimit)))
            completion(.done)
        case .pinToClipboard:
            pin(selection, settings: settings, cancelled: cancelled, completion: completion)
        case .askChatGPT:
            guard let url = chatGPTApplicationURL() else {
                completion(.failed(title: "ChatGPT Is Not Installed", detail: "Install the ChatGPT app to use Ask ChatGPT."))
                return
            }
            let payload = preparedChatGPTPrompt(template: settings.customChatGPTPrompt, selection: text)
            guard TextActionPasteboard.copy(payload) else {
                completion(.failed(title: "Couldn't Copy", detail: "The clipboard didn't take the text."))
                return
            }
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) { _, error in
                let reason = error?.localizedDescription
                AOMMain.async {
                    if let reason {
                        completion(.failed(title: "Couldn't Open ChatGPT", detail: reason))
                    } else {
                        GestureHUD.shared.show(title: "AI Prompt Ready", detail: "Review and press ⌘V in ChatGPT. Nothing was sent automatically.")
                        completion(.done)
                    }
                }
            }
        case .copyWithSource:
            CopyWithSource.run(selection, as: settings.quoteFormat, completion: completion)
        case .changeCase, .formatJSON, .urlCoding, .base64, .markdown:
            guard let variant else {
                completion(.failed(title: "Choose a Change", detail: "Pick one of the options on the bar."))
                return
            }
            let clipboardURL = variant == .markdown(.link) ? TextActionPasteboard.clipboardURL() : nil
            let clipboardRevision = NSPasteboard.general.changeCount
            Task {
                // Up to a megabyte of JSON is indented.
                guard let changed = await Task.detached(priority: .userInitiated, operation: {
                    TextActionTransforms.apply(variant, to: text, clipboardURL: clipboardURL)
                }).value else {
                    completion(.failed(title: "Couldn't Change the Text", detail: variant == .formatJSON
                                       ? "The selection is not valid JSON." : "The selection cannot be changed this way."))
                    return
                }
                guard !cancelled.isSet, let app, TextActionPasteboard.canAct(from: app) else {
                    completion(selectionChanged); return
                }
                if alternate || selection.editability == .readOnly {
                    guard NSPasteboard.general.changeCount == clipboardRevision else {
                        completion(.failed(title: "Not Copied", detail: "The clipboard changed while preparing the result.")); return
                    }
                    completion(TextActionPasteboard.copy(changed) ? .confirmed("Copied")
                               : .failed(title: "Couldn't Copy", detail: "The clipboard didn't take the result."))
                } else {
                    replace(changed, in: selection, app: app, cancelled: cancelled, completion: completion)
                }
            }
        }
    }

    private static func open(_ url: URL?, failure: String, _ completion: @escaping (Outcome) -> Void) {
        guard let url else { completion(.failed(title: "Couldn't Open", detail: failure)); return }
        completion(NSWorkspace.shared.open(url) ? .done : .failed(title: "Couldn't Open", detail: failure))
    }

    private static let selectionChanged = Outcome.failed(title: "Selection Could Not Be Verified",
        detail: "Select the text again. If the app doesn't expose its selection, copy the transformed result instead.")

    /// Recheck the current focused selection on the reader's queue. The
    /// pointer may have changed fields while a transform was running.
    private static func withMutationTarget(_ selection: TextSelection, app: NSRunningApplication?,
                                           cancelled: AOMCancelFlag,
                                           completion: @escaping @MainActor (TextSelectionReader.MutationTarget?) -> Void) {
        guard !cancelled.isSet, let app, TextActionPasteboard.canAct(from: app) else {
            completion(nil); return
        }
        TextSelectionReader.queue.async {
            let target = TextSelectionReader.mutationTarget(for: selection, cancelled: cancelled)
            AOMMain.async {
                guard !cancelled.isSet, let target, TextActionPasteboard.canAct(from: app),
                      target.hasSameFocus(), !cancelled.isSet, TextActionPasteboard.canAct(from: app) else {
                    completion(nil); return
                }
                completion(target)
            }
        }
    }

    /// Puts `text` in place of the original selection. If AX explicitly
    /// refuses to write, check it again at the actual paste, not just at the
    /// earlier failed AX attempt.
    static func replace(_ text: String, in selection: TextSelection, app: NSRunningApplication?,
                        cancelled: AOMCancelFlag = AOMCancelFlag(), completion: @escaping (Outcome) -> Void) {
        guard let app, !cancelled.isSet, TextActionPasteboard.canAct(from: app) else {
            completion(selectionChanged); return
        }
        let paste: @MainActor () -> Void = {
            withMutationTarget(selection, app: app, cancelled: cancelled) { target in
                guard let target else { completion(selectionChanged); return }
                TextActionPasteboard.pasteVerified(text, into: app,
                    shouldContinue: { !cancelled.isSet && TextActionPasteboard.canAct(from: app) },
                    authorizePress: { done in
                        withMutationTarget(selection, app: app, cancelled: cancelled) { fresh in
                            done(fresh.map { $0.focus.isSame(as: target.focus) } == true)
                        }
                    }) { ok in
                    completion(ok ? .done : selectionChanged)
                }
            }
        }
        guard selection.editability == .editable, selection.element != nil else { paste(); return }
        TextSelectionReader.queue.async {
            let result = TextSelectionReader.setSelectedText(text, in: selection, cancelled: cancelled)
            AOMMain.async {
                switch result {
                case .replaced: completion(.done)
                case .rejected: paste()
                case .selectionChanged: completion(selectionChanged)
                case .unconfirmed:
                    completion(.failed(title: "Couldn't Confirm Replacement",
                                       detail: "Check the original app. AOM did not send a second edit."))
                }
            }
        }
    }

    /// Native Cut can be slow, or its clipboard write may be unrelated.
    /// Never interpret an unconfirmed receipt as permission to delete text
    /// for a second time through Accessibility.
    private static func cut(_ selection: TextSelection, app: NSRunningApplication?, cancelled: AOMCancelFlag,
                            completion: @escaping (Outcome) -> Void) {
        let pasteboard = NSPasteboard.general
        let before = pasteboard.changeCount
        let unconfirmed = Outcome.failed(title: "Couldn't Confirm Cut", detail: "Check the text and clipboard in the original app. AOM did not send a second cut.")
        withMutationTarget(selection, app: app, cancelled: cancelled) { target in
            guard target != nil, let app, !cancelled.isSet, !TextActionPasteboard.isReading,
                  TextActionPasteboard.canAct(from: app), pasteboard.changeCount == before,
                  TextActionPasteboard.press(TextActionPasteboard.keyX, in: app) else {
                completion(selectionChanged); return
            }
            TextActionPasteboard.waitForChange(from: before, timeout: 0.5) { changed in
                guard changed, !cancelled.isSet, !TextActionPasteboard.isReading, TextActionPasteboard.canAct(from: app) else {
                    completion(unconfirmed); return
                }
                let revision = pasteboard.changeCount
                let types = pasteboard.types?.map(\.rawValue) ?? []
                let receiptAllowed = !types.contains("com.apple.is-remote-clipboard")
                    && AOMPasteboardPrivacy.markerTypes.isDisjoint(with: types)
                let text = receiptAllowed ? pasteboard.string(forType: .string) : nil
                completion(Self.cutReceipt(expected: selection.text, actual: text, stable: revision == pasteboard.changeCount)
                           ? .done : unconfirmed)
            }
        }
    }

    nonisolated static func cutReceipt(expected: String, actual: String?, stable: Bool) -> Bool {
        stable && actual == expected
    }

    /// A text item on a Clipboard pinboard: the one chosen on the page, else
    /// "Text Actions" (made when missing). The same text already in history
    /// is pinned rather than added again. Apps Clipboard never records stay
    /// unrecorded here too.
    private static func pin(_ selection: TextSelection, settings: TextActionsSettings, cancelled: AOMCancelFlag,
                            completion: @escaping (Outcome) -> Void) {
        let store = ClipboardStore.shared
        if store.settings.excludes(selection.bundleID) {
            completion(.failed(title: "Not Pinned", detail: "Clipboard history never records \(selection.appName ?? "this app")."))
            return
        }
        Task { @MainActor in
            await store.ready()
            guard !cancelled.isSet, !store.settings.excludes(selection.bundleID) else {
                completion(.failed(title: "Not Pinned", detail: "The selection or clipboard privacy settings changed.")); return
            }
            guard let board = pinboard(in: store, preferred: settings.pinboardID) else {
                completion(.failed(title: "Not Pinned", detail: "Clipboard could not make a pinboard (it holds at most 100)."))
                return
            }
            let existing = store.entries.first { $0.text == selection.text && ($0.kind == .text || $0.kind == .link) }
            // Already on a pinboard: keep it where the person put it.
            if let existing, !existing.pinboardIDs.isEmpty {
                // 9.6.2: which one, unless it is locked or gone.
                let place = store.boards.first { existing.pinboardIDs.contains($0.id) && $0.isLocked != true }
                completion(.confirmed(place.map { "Already on “\($0.name)”" } ?? "Already Pinned"))
                return
            }
            guard let entry = existing ?? store.createTextItem(selection.text) else {
                completion(.failed(title: "Not Pinned", detail: store.lastError ?? "The text could not be saved."))
                return
            }
            store.pin(entryID: entry.id, boardID: board.id)
            let pinned = store.entries.first { $0.id == entry.id }?.pinboardIDs.contains(board.id) == true
            completion(pinned ? .confirmed("Pinned") : .failed(title: "Not Pinned", detail: "Clipboard did not keep the item."))
        }
    }

    static func pinboard(in store: ClipboardStore, preferred: UUID?) -> ClipboardPinboard? {
        if let preferred, let board = store.boards.first(where: { $0.id == preferred }) { return board }
        if let board = store.boards.first(where: { $0.name == pinboardName }) { return board }
        let made = store.createBoard(name: pinboardName, color: "orange")
        return store.boards.first { $0.id == made.id }
    }
}
