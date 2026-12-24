import AOMCore
import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import QuickLookUI

/// The history window takes keyboard focus without activating AOM. The original
/// application remains the destination; selecting a card never guesses a new one.
private final class ClipboardHistoryPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    /// `makeFirstResponder(nil)` would hand focus back to the window and make
    /// AppKit search SwiftUI's focus graph on the next activation; park it on
    /// the lightweight container instead.
    override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
        if responder == nil, let container = contentView as? ClipboardPanelContainerView {
            return super.makeFirstResponder(container)
        }
        return super.makeFirstResponder(responder)
    }

    // The key tap holds Esc back only while the shelf shows (9.2).
    override func makeKeyAndOrderFront(_ sender: Any?) {
        KeyTap.set(.clipboardPanel, takesKeys: true)
        super.makeKeyAndOrderFront(sender)
    }

    override func orderOut(_ sender: Any?) {
        super.orderOut(sender)
        KeyTap.set(.clipboardPanel, takesKeys: false)
    }
}

/// Key-capable but otherwise inert root view of the shelf.
private final class ClipboardPanelContainerView: NSView {
    override var acceptsFirstResponder: Bool { true }
}

@MainActor
final class ClipboardPanelController {
    static let shared = ClipboardPanelController()
    let state = ClipboardPanelState()
    private var panel: ClipboardHistoryPanel?
    /// 7.37 (C3): this showing's place in AOMOverlayCoordinator.
    private var overlay = AOMOverlayCoordinator.Slot()
    private var stackPanel: NSPanel?
    private var detachedPreview: NSWindow?
    private var presentationObserver: NSObjectProtocol?
    private init() {
        presentationObserver = NotificationCenter.default.addObserver(forName: ClipboardPreferences.changed, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let sharing: NSWindow.SharingType = ClipboardPreferences.shared.showInScreenCapture ? .readOnly : .none
                self.panel?.sharingType = sharing; self.stackPanel?.sharingType = sharing; self.detachedPreview?.sharingType = sharing
                if self.isVisible { self.show() }
            }
        }
    }

    func navigateBoard(offset: Int) {
        if !isVisible { show() }
        let ids: [UUID?] = [nil] + store.boards.map { Optional($0.id) }
        let index = ids.firstIndex(of: state.board) ?? 0
        state.selectBoard(ids[(index + offset + ids.count) % ids.count])
    }

    func fitStackPanel() {
        guard let window = stackPanel else { return }
        let limit = (window.screen ?? NSScreen.main)?.visibleFrame.height ?? 800
        // Keep both the empty-state action and the final Put Back reachable.
        let rows = CGFloat(state.stack.count) * (AOMSize.rowDouble + 1)
        let content: CGFloat = state.stack.isEmpty ? 190 : rows
        let notice: CGFloat = state.stackNotice.isEmpty && state.stackRouting != .unavailable ? 0 : AOMSize.rowDouble
        // 8.16 (N06): a runbook's next step, its label and hint, under the bar.
        let step: CGFloat = state.stackRunbook != nil && !state.stack.isEmpty ? AOMSize.rowDouble * 2 : 0
        let height = min(content + 106 + AOMSize.rowSingle + notice + step, min(600, limit - 40))
        var frame = window.frame; frame.origin.y += frame.height - height; frame.size.height = height
        window.setFrame(frame, display: true)
    }

    func detachPreview(_ entry: ClipboardEntry) {
        guard mayDisplayContent(entry) else { return }
        state.preview = nil
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 480), styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        window.title = entry.title
        window.isReleasedWhenClosed = false
        window.sharingType = ClipboardPreferences.shared.showInScreenCapture ? .readOnly : .none
        window.contentView = NSHostingView(rootView: ClipboardDetachedPreview(entry: entry, store: store))
        window.center(); detachedPreview?.close(); detachedPreview = window
        // 9.2: a closed preview goes, with its picture, its web page and the
        // store it watched. It stayed until the next one was detached.
        let closing = AOMLocked<NSObjectProtocol?>(nil)
        closing.value = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self, weak window] _ in
            MainActor.assumeIsolated {
                if let observer = closing.value { NotificationCenter.default.removeObserver(observer) }
                window?.contentView = nil
                if let self, self.detachedPreview === window { self.detachedPreview = nil }
            }
        }
        hideImmediately(); AOMOverlayActivation.present(window)
    }

    /// A rename inside the detached preview keeps the window's title bar in step.
    func syncDetachedPreviewTitle(_ title: String) {
        detachedPreview?.title = title
    }
    private var destination: NSRunningApplication?
    private var keyMonitor: Any?
    private var outsideMonitor: Any?
    private var localClickMonitor: Any?
    private var pasteTask: Task<Void, Never>?
    private var pasteTaskIsStack = false
    private let stackPasteMonitor = ClipboardStackPasteMonitor()
    private var stackPasteTask: Task<Void, Never>?
    private var pendingStackPastes: [(target: NSRunningApplication, plain: Bool, order: ClipboardStackOrder)] = []
    private var dismissalGeneration = 0
    private var previewNavigationGeneration = 0
    private var slidingOut = false
    var store: ClipboardStore { .shared }

    /// 9.3.1: how long the closed shelf is kept, so that it opens at once
    /// again. After that its views, the pictures they hold and the list it
    /// showed go; they stayed all day after one look. The search, the pinboard
    /// and the stack are the state's, and stay.
    static let keepSeconds: TimeInterval = 300
    private var teardown: DispatchWorkItem?
    /// The text window for a clip that is edited while the shelf is away: the
    /// one the shelf itself opens is a part of its views.
    private lazy var editorWithoutShelf = ClipboardTextEditorPresenter.Coordinator()

    private func releaseLater() {
        teardown?.cancel()
        teardown = nil
        guard panel != nil else { return }
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.releaseHiddenShelf() } }
        teardown = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.keepSeconds, execute: work)
    }

    private func releaseHiddenShelf() {
        teardown = nil
        guard let panel, !panel.isVisible else { return }
        // Something is still being asked or written on it.
        guard state.editor == nil, panel.attachedSheet == nil else { return releaseLater() }
        panel.contentView = nil
        self.panel = nil
        state.visibleCardIDs = []
        state.forgetResults()
    }

    var isVisible: Bool { panel?.isVisible == true }

    func toggle() { (isVisible && !slidingOut) ? hide() : show() }
    func showStack(startCollecting: Bool = true) {
        state.pruneStack(in: store.entries)
        if startCollecting { state.stackMode = true }
        store.onCapture = { [weak self] id in self?.state.collectStackCopy(id) }
        if stackPanel == nil {
            // Paste's stack panel is a narrow 264 pt column beside the destination.
            let window = ClipboardStackPanel(contentRect: NSRect(x: 0, y: 0, width: 264, height: 420),
                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            window.level = .floating
            AOMHUDWindow.configure(window)
            window.hidesOnDeactivate = false
            window.isReleasedWhenClosed = false
            window.isMovableByWindowBackground = true
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            window.contentView = NSHostingView(rootView: ClipboardStackView(store: store, state: state, controller: self))
            stackPanel = window
        }
        if let panel = stackPanel, !panel.isVisible,
           let bounds = NSScreen.underPointer?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: bounds.maxX - panel.frame.width - 20,
                                         y: bounds.maxY - panel.frame.height - 20))
        }
        stackPanel?.sharingType = ClipboardPreferences.shared.showInScreenCapture ? .readOnly : .none
        fitStackPanel()
        stackPanel?.orderFrontRegardless()
    }

    func setStackRouting(_ enabled: Bool) {
        guard !enabled || stackPanel?.isVisible == true else { return }
        state.setStackRouting(enabled, start: {
            stackPasteMonitor.onPaste = { [weak self] plainText in
                guard let self, let target = NSWorkspace.shared.frontmostApplication,
                      self.state.shouldRouteStackPaste(
                        stackVisible: self.stackPanel?.isVisible == true,
                        historyVisible: self.isVisible,
                        externalTarget: target.processIdentifier != ProcessInfo.processInfo.processIdentifier
                      ) else { return false }
                guard self.pendingStackPastes.count < 32 else { return true }
                // Never read promised clipboard data in the consuming tap.
                self.pendingStackPastes.append((target, plainText, self.state.stackOrder))
                self.drainStackPastes()
                return true
            }
            return stackPasteMonitor.start()
        }, stop: {
            stackPasteMonitor.onPaste = nil
            stackPasteMonitor.stop()
            stackPasteTask?.cancel()
            pendingStackPastes.removeAll()
        })
        state.stackNotice = ""
    }

    private func drainStackPastes() {
        guard state.stackRouting == .enabled, stackPasteTask == nil else { return }
        stackPasteTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                stackPasteTask = nil
                // A new stack session may queue input while the cancelled worker exits.
                if !pendingStackPastes.isEmpty, stackPanel?.isVisible == true { drainStackPastes() }
            }
            while !Task.isCancelled, !pendingStackPastes.isEmpty {
                let (target, plainText, order) = pendingStackPastes.removeFirst()
                guard order == state.stackOrder, let id = state.nextStackID,
                      let next = store.entries.first(where: { $0.id == id }) else { continue }
                store.poll()
                await store.finishPendingCaptures()
                // An older cancelled worker must not clear the new session's events.
                guard !Task.isCancelled else { return }
                guard state.shouldRouteStackPaste(stackVisible: stackPanel?.isVisible == true, historyVisible: isVisible,
                                                  externalTarget: ClipboardStackPasteMonitor.isFrontmost(target)) else {
                    pendingStackPastes.removeAll()
                    return
                }
                state.pruneStack(in: store.entries)
                // Waiting for a capture must not retarget a keypress to a
                // different, newly arrived or rearranged item.
                guard state.isCurrentStackRequest(next, order: order, in: store.entries) else {
                    state.stackNotice = "Queue changed. Press ⌘V again."
                    continue
                }
                do {
                    let version = try store.writeVersion(entryIDs: [next.id],
                        plainText: plainText || store.settings.pastesPlainText(into: target.bundleIdentifier), playSound: false)
                    guard NSPasteboard.general.changeCount == version,
                          ClipboardStackPasteMonitor.sendPaste(to: target) else {
                        // 9.3.1: the ⌘V was taken and nothing said why nothing came.
                        state.stackNotice = "Not pasted. Press ⌘V again."
                        continue
                    }
                    state.completeStackItem(next, expected: order)
                    // Advance rapid, explicitly pressed repeats only over our
                    // own delivery. An intervening user edit still cancels them.
                    let advanced = state.stackOrder
                    for index in pendingStackPastes.indices where pendingStackPastes[index].order == order {
                        pendingStackPastes[index].order = advanced
                    }
                    ClipboardAudioFeedback.paste()
                    state.status = state.stack.isEmpty ? "Stack finished." : "\(state.stack.count) items remaining — press ⌘V."
                    // Consumers retrieve pasteboard data after processing their
                    // event. Serialize rapid repeats instead of replacing it
                    // immediately after posting the first key pair.
                    try await Task.sleep(for: .milliseconds(180))
                } catch is CancellationError { return }
                catch {
                    state.stackNotice = error.localizedDescription
                    pendingStackPastes.removeAll()
                    return
                }
            }
        }
    }

    func stopStack() {
        state.stackMode = false
        state.resetStackProgress()
        if pasteTaskIsStack { pasteTask?.cancel() }
        setStackRouting(false)
        store.onCapture = nil
        stackPanel?.orderOut(nil)
        // 9.2: its view followed every copy for as long as AOM ran after one
        // stack. The shelf stays, so that it opens at once.
        stackPanel = nil
    }

    /// Clear selected cards with Escape before dismissing the history.
    /// A sheet or inline title editor must receive Escape itself.
    @discardableResult
    func handleEscape() -> Bool {
        guard isVisible else { return false }
        // The preview owns Escape while its editor or discard prompt is active.
        if state.editor != nil || state.preview != nil || state.editingTitleID != nil { return false }
        if !state.pendingDeletion.isEmpty {
            state.pendingDeletion = []
        } else if state.filtersExpanded {
            state.filtersExpanded = false
        } else if state.searchExpanded {
            state.query = ""
            state.searchExpanded = false
            state.searchFieldActive = false
            _ = panel?.makeFirstResponder(nil)
            state.clearSelection()
        } else if !state.selected.isEmpty {
            state.clearSelection()
        } else {
            hide()
        }
        return true
    }

    func isHistoryWindow(_ window: NSWindow?) -> Bool { window != nil && window === panel }

    func selectCard(_ id: UUID, modifiers: NSEvent.ModifierFlags) {
        guard isVisible, !slidingOut,
              state.editor == nil, state.editingTitleID == nil, state.preview == nil else { return }
        state.select(id, in: state.displayedResults(in: store),
                     extend: modifiers.contains(.shift), toggle: modifiers.contains(.command))
        // Clear the native field editor too, so arrows/Space act on this card
        // immediately after the user leaves the search field.
        if panel?.firstResponder is NSTextView { _ = panel?.makeFirstResponder(nil) }
    }

    /// Keyboard and menu actions must not expand a locked card into an
    /// unredacted preview, browser, or editor. Copy and paste stay explicit.
    private func mayDisplayContent(_ entry: ClipboardEntry) -> Bool {
        guard !ClipboardSecretDisplay.conceals(entry, revealed: state.revealedSecrets) else {
            state.status = "Choose Show Secret on this item to reveal its contents."
            return false
        }
        return true
    }

    func openPreview(_ entry: ClipboardEntry) {
        guard mayDisplayContent(entry) else { return }
        previewNavigationGeneration += 1
        state.searchFieldActive = false
        state.select(entry.id, in: state.displayedResults(in: store))
        _ = panel?.makeFirstResponder(nil)
        state.preview = entry
    }

    func closePreview() {
        previewNavigationGeneration += 1
        state.preview = nil
        // 9.3.1: a title still being typed went with the preview, and every
        // key and click on the shelf waited for it to be finished.
        if state.editingTitleID != nil { state.editingTitleID = nil }
        state.searchFieldActive = false
        // Editing a colour from the detached preview comes here too, and
        // brought back a shelf that no key or click could close.
        guard isVisible else { return }
        panel?.makeKeyAndOrderFront(nil)
        _ = panel?.makeFirstResponder(nil)
    }

    func movePreview(from id: UUID, offset: Int) {
        let entries = state.displayedResults(in: store)
        guard let index = entries.firstIndex(where: { $0.id == id }),
              entries.indices.contains(index + offset) else { return }
        let next = entries[index + offset]
        closePreview()
        let generation = previewNavigationGeneration
        state.select(next.id, in: entries)
        state.keyboardScrollTarget = next.id
        // Let the lazy shelf materialize the new card before attaching its popover.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            guard let self, self.previewNavigationGeneration == generation,
                  self.isVisible, self.state.focusedID == next.id,
                  self.state.preview == nil, self.state.editor == nil,
                  self.state.displayedResults(in: self.store).contains(where: { $0.id == next.id }) else { return }
            self.openPreview(next)
        }
    }

    func show() {
        teardown?.cancel()
        teardown = nil
        // 7.34: a history waiting for its Keychain key asks again now that
        // someone is here.
        ClipboardStore.shared.retryLockedStorage()
        // 7.0: the launcher, menu bar panel, switcher or drop shelf goes first.
        AOMOverlayCoordinator.shared.present(.clipboardShelf, dismiss: { [weak self] in
            self?.hideImmediately(cancelPendingPaste: false)
        }) { [weak self] in self?.overlay.hold($0) }
        pasteTask?.cancel()
        dismissalGeneration += 1
        slidingOut = false
        if !isVisible {
            let front = NSWorkspace.shared.frontmostApplication
            destination = front?.processIdentifier == ProcessInfo.processInfo.processIdentifier ? nil : front
        }
        if panel == nil {
            let window = ClipboardHistoryPanel(contentRect: .zero,
                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            window.level = .floating
            AOMHUDWindow.configure(window)
            window.hidesOnDeactivate = false
            window.isReleasedWhenClosed = false
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            // No system zoom-in when ordered front: AOM fades the shelf itself.
            window.animationBehavior = .none
            // A plain container is the window's initial first responder, so
            // ordering the shelf front never asks SwiftUI to walk its whole
            // focus graph for a "first key view" (≈200 ms per ⇧⌘V).
            let container = ClipboardPanelContainerView()
            let hosting = NSHostingView(rootView: ClipboardPanelView(store: store, state: state, controller: self))
            // The controller owns both dimensions. Intrinsic min/ideal/max
            // sizing needlessly measures the SwiftUI shelf while AppKit
            // orders the panel front (including its lazy card hierarchy).
            hosting.sizingOptions = []
            hosting.autoresizingMask = [.width, .height]
            hosting.frame = container.bounds
            container.addSubview(hosting)
            window.contentView = container
            window.initialFirstResponder = container
            window.autorecalculatesKeyViewLoop = false
            panel = window
        }
        guard let panel else { return }
        panel.sharingType = ClipboardPreferences.shared.showInScreenCapture ? .readOnly : .none
        if let container = panel.contentView as? ClipboardPanelContainerView, panel.firstResponder !== container,
           !((panel.firstResponder as? NSTextView)?.isEditable ?? false) {
            _ = panel.makeFirstResponder(container)
        }
        // A new presentation may interrupt a previous slide-out animation.
        panel.alphaValue = 1
        let wasVisible = panel.isVisible
        let screen = NSScreen.underPointer
        var target = panel.frame
        if let bounds = screen?.visibleFrame {
            let storedHeight = CGFloat(UserDefaults.standard.double(forKey: "AOMClipboardPanelHeight"))
            let targetHeight = Self.clampedHeight(ClipboardPreferences.shared.compact ? Self.minimumHeight : (storedHeight > 0 ? storedHeight : Self.defaultHeight),
                                                  visibleHeight: bounds.height)
            target = NSRect(x: bounds.minX + 8, y: bounds.minY + 8,
                            width: max(1, bounds.width - 16), height: targetHeight)
        }
        // Stale messages from an earlier session must not greet the user.
        if !state.status.isEmpty { state.status = "" }
        if !wasVisible {
            // Suggestions are computed off the main thread and slot in while
            // the shelf slides up; opening never waits on Accessibility IPC.
            if !state.suggestedIDs.isEmpty { state.suggestedIDs = [] }
            ClipboardIntelligence.shared.suggestionsAsync(for: destination, store: store) { [weak self] ids in
                guard let self, self.isVisible, !self.slidingOut, self.state.suggestedIDs != ids else { return }
                self.state.suggestedIDs = ids
            }
            ClipboardIntelligence.shared.refineClassesWithModel(in: store)
        }
        DispatchQueue.main.async { [weak self] in self?.store.poll() }
        let expandSearch = !state.query.isEmpty
        if state.searchExpanded != expandSearch { state.searchExpanded = expandSearch }
        state.setCommandHeld(NSEvent.modifierFlags.contains(ClipboardPreferences.shared.quickModifier.flags))
        if wasVisible || !Self.animatesPanel {
            panel.setFrame(target, display: true)
            panel.makeKeyAndOrderFront(nil)
        } else {
            var start = target
            // Keep the complete window on its own display during animation.
            start.origin.y = max(screen?.frame.minY ?? target.minY, target.minY - 28)
            panel.alphaValue = 0
            panel.setFrame(start, display: true)
            panel.makeKeyAndOrderFront(nil)
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.15
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().setFrame(target, display: true)
                panel.animator().alphaValue = 1
            }
        }
        store.defersBackgroundUpdates = true
        installMonitors()
    }

    // 9.0-h (spec §8; Paste's strip): square cards 180 by default, dragged
    // from 140 to 240. The strip is its grip and header, then the card and
    // the space around it.
    static let cardChrome: CGFloat = AOMSpace.x10 + AOMSpace.x1
    static let stripChrome: CGFloat = AOMSpace.x1 + AOMSize.rowDetail
    static let defaultHeight: CGFloat = stripChrome + AOMSize.clipCard + cardChrome
    static let minimumHeight: CGFloat = stripChrome + AOMSize.clipCardRange.lowerBound + cardChrome
    static let maximumHeight: CGFloat = stripChrome + AOMSize.clipCardRange.upperBound + cardChrome
    static func clampedHeight(_ height: CGFloat, visibleHeight: CGFloat) -> CGFloat {
        min(max(height, minimumHeight), min(maximumHeight, max(120, (visibleHeight - 36) / 2)))
    }

    /// The square card's side for a strip of `height`.
    static func cardSide(height: CGFloat, compact: Bool) -> CGFloat {
        let side = height - (compact ? AOMSpace.x6 : cardChrome)
        return min(AOMSize.clipCardRange.upperBound, max(AOMSize.clipCardRange.lowerBound - AOMSpace.x6, side))
    }
    private static var animatesPanel: Bool {
        !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion && !PresetManager.isRunningTests
    }

    /// Dismisses with Paste's slide-down. Use `hideImmediately` when another
    /// window must take over the screen at once.
    func hide() { pasteTask?.cancel(); slideDownAndHide() }

    func hideImmediately(cancelPendingPaste: Bool = true) {
        overlay.release()
        if cancelPendingPaste { pasteTask?.cancel() }
        dismissalGeneration += 1
        slidingOut = false
        panel?.orderOut(nil)
        panel?.alphaValue = 1
        clearPanelInteractionState()
    }

    private func clearPanelInteractionState() {
        removeInteractionMonitors()
        resetPanelState()
    }

    /// Immediate part of dismissal: stop reacting to input.
    private func removeInteractionMonitors() {
        previewNavigationGeneration += 1
        for token in [keyMonitor, outsideMonitor, localClickMonitor].compactMap({ $0 }) {
            NSEvent.removeMonitor(token)
        }
        keyMonitor = nil
        outsideMonitor = nil
        localClickMonitor = nil
    }

    /// Deferred part: everything that re-renders the cards runs once the
    /// shelf is off screen, never during its slide-out animation.
    private func resetPanelState() {
        if state.editor != nil { state.editor = nil }
        if state.preview != nil { state.preview = nil }
        if state.editingTitleID != nil { state.editingTitleID = nil }
        // 9.3.1: a question or the filters left open were there again the next
        // time, about items that nobody had chosen any more.
        if !state.pendingDeletion.isEmpty { state.pendingDeletion = [] }
        if state.filtersExpanded { state.filtersExpanded = false }
        state.clearSelection()
        state.setCommandHeld(false)
        if !state.suggestedIDs.isEmpty { state.suggestedIDs = [] }
        if !state.revealedSecrets.isEmpty { state.revealedSecrets = [] }
        // Releases deferred work: copy-time reordering and image OCR results.
        store.defersBackgroundUpdates = false
        releaseLater()
    }

    private func slideDownAndHide(completion: @escaping () -> Void = {}) {
        guard let panel, panel.isVisible, !slidingOut else {
            if !slidingOut { hideImmediately() }
            completion(); return
        }
        dismissalGeneration += 1
        let generation = dismissalGeneration
        slidingOut = true
        removeInteractionMonitors()

        // Paste sits just above the bottom screen edge; exit beneath that edge.
        guard Self.animatesPanel else { hideImmediately(); completion(); return }
        var finished = false
        let finish: () -> Void = { [weak self, weak panel] in
            guard !finished, let self, let panel, self.dismissalGeneration == generation else { return }
            finished = true
            panel.orderOut(nil)
            // 7.37 (C3): the showing ends once the shelf is off screen; while
            // it slides another surface still hides it at once.
            self.overlay.release()
            panel.alphaValue = 1
            self.slidingOut = false
            self.resetPanelState()
            completion()
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.20
            var target = panel.frame
            target.origin.y = max(panel.screen?.frame.minY ?? target.minY, target.minY - 28)
            panel.animator().setFrame(target, display: true)
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0
        } completionHandler: {
            Task { @MainActor in finish() }
        }
        // The shelf must never linger half-faded if the completion is late.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { MainActor.assumeIsolated { finish() } }
    }

    func pasteSelected(plainText: Bool = false) {
        _ = state.displayedResults(in: store)
        guard !state.isSearchPending else { return }
        var ids = state.selectedIDs(in: store)
        if ids.isEmpty, let first = state.displayedResults(in: store).first { ids = [first.id] }
        paste(ids: ids, plainText: plainText, dismissAfterCopy: true)
    }

    /// 9.4 (U17): what the chosen clip can be pasted as, under its card.
    func convertSelected() {
        let shown = state.displayedResults(in: store)
        guard !state.isSearchPending else { return }
        var ids = state.selectedIDs(in: store)
        if ids.isEmpty, let first = shown.first { state.selectNeighbor(at: 0, in: store); ids = [first.id] }
        let entries = ids.compactMap { id in store.entries.first { $0.id == id } }
        guard let last = entries.last else { return }
        guard !entries.contains(where: { ClipboardSecretDisplay.conceals($0, revealed: state.revealedSecrets) }) else {
            state.status = "Show the secret first to paste it as something else."
            return
        }
        let texts = entries.compactMap(\.text), saved = PasteRecipeStore.shared
        let own = saved.recipes.filter { $0.isEnabled && saved.problem(in: $0) == nil }
        convertTask?.cancel()
        convertTask = Task { [weak self] in
            let fitting = texts.count == entries.count
                ? await Task.detached(priority: .userInitiated) { ClipboardConvertMenu.fitting(texts, own: own) }.value : []
            guard !Task.isCancelled, let self, self.isVisible, self.state.preview == nil, self.state.editor == nil else { return }
            guard !fitting.isEmpty else {
                self.state.status = entries.count == 1 ? "No recipe changes this clip." : "No recipe changes these clips."
                return
            }
            ClipboardConvertMenu.show(fitting, under: last.id) { [weak self] in self?.paste(ids: ids, recipe: $0, dismissAfterCopy: true) }
        }
    }
    private var convertTask: Task<Void, Never>?

    func pasteNext(expected: ClipboardStackOrder? = nil, displayed: ClipboardEntry? = nil) {
        guard let entry = state.stackHead(in: store.entries, expected: expected, displayed: displayed) else {
            let message = state.stack.isEmpty ? "The paste stack is empty." : "The queue changed. Choose the item again."
            state.status = message
            tellWithoutShelf("Not Pasted", message, fromStack: true)
            return
        }
        // A stack shortcut may run with the panel closed, so its target is the
        // current foreground application, not an older panel session.
        if !isVisible {
            let front = NSWorkspace.shared.frontmostApplication
            destination = front?.processIdentifier == ProcessInfo.processInfo.processIdentifier ? nil : front
        }
        paste(ids: [entry.id], stackRequest: (state.stackOrder, entry))
    }

    func enqueueSelection() {
        state.queueSelection(state.selectedIDs(in: store))
        showStack(startCollecting: false)
        state.status = "\(state.stack.count) items queued. Choose Paste Next or enable ⌘V in Paste Stack."
    }

    /// 9.3.1: the shelf goes before its item is pasted, and Paste Next runs
    /// without it, so what went wrong was written on a shelf nobody could see
    /// and was gone when it opened again.
    private func tellWithoutShelf(_ title: String, _ detail: String, fromStack: Bool) {
        guard !isVisible, !(fromStack && stackPanel?.isVisible == true) else { return }
        GestureHUD.shared.show(title: title, detail: detail)
    }

    func paste(ids: [UUID], plainText: Bool = false, recipe: ClipboardRewrite? = nil, dismissAfterCopy: Bool = false,
               autoRecipe: Bool = true,
               stackRequest: (order: ClipboardStackOrder, entry: ClipboardEntry)? = nil) {
        guard !ids.isEmpty, !slidingOut, !state.isSearchPending else { return }
        pasteTask?.cancel()
        pasteTaskIsStack = stackRequest != nil
        let target = destination
        let canPaste = store.settings.pasteDirectly && target.map { !$0.isTerminated } == true && AXIsProcessTrusted()
        let versionAtRequest = dismissalGeneration
        // 8.17 (U01): an app with a recipe of its own gets it, unless a recipe,
        // plain text or Original was asked for. Never a secret or Paste Once item.
        var recipe = recipe
        var autoApplied: String?
        if recipe == nil, !plainText, autoRecipe, stackRequest == nil {
            let entries = ids.compactMap { id in store.entries.first { $0.id == id } }
            if let auto = PasteRecipeStore.shared.autoRewrite(for: target?.bundleIdentifier, entries: entries,
                                                              isSecret: { ClipboardIntelligence.shared.itemClass($0) == .secret || $0.pastesOnce }) {
                recipe = auto
                autoApplied = auto.title
            }
        }
        self.pasteTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let stillCurrent = { [self] in
                guard let request = stackRequest else { return true }
                return self.state.isCurrentStackRequest(request.entry, order: request.order, in: self.store.entries)
            }
            let report: (String) -> Void = { [self] message in
                self.state.status = message
                if stackRequest != nil { self.state.stackNotice = message }
            }
            let conclude: (String, String, String) -> Void = { [self] message, title, detail in
                report(message)
                self.tellWithoutShelf(title, detail, fromStack: stackRequest != nil)
            }
            let complete = { [self] in
                if let request = stackRequest { self.state.completeStackItem(request.entry, expected: request.order) }
            }
            guard !Task.isCancelled, stillCurrent() else { return }
            let clipboardVersion: Int
            do {
                clipboardVersion = try await store.writeAsync(entryIDs: ids,
                    plainText: plainText || store.settings.pastesPlainText(into: target?.bundleIdentifier, forDirectPaste: canPaste),
                    recipe: recipe, playSound: false,
                    shouldCommit: { [self] in self.dismissalGeneration == versionAtRequest && stillCurrent() })
            } catch is CancellationError { return }
            catch let error as ClipboardRecipeError {
                conclude("Not pasted because \(error.localizedDescription).", "Not Pasted", "Because \(error.localizedDescription).")
                return
            }
            catch let error as PasteRecipeError {
                let reason = "because \(error.localizedDescription)" + (autoApplied.map { " (recipe “\($0)”). Paste As › Original skips it." } ?? ".")
                conclude("Not pasted " + reason, "Not Pasted", "B" + reason.dropFirst())
                return
            }
            catch { conclude(error.localizedDescription, "Not Pasted", error.localizedDescription); return }
            guard !Task.isCancelled, dismissalGeneration == versionAtRequest, stillCurrent() else { return }
            guard canPaste, let target, !target.isTerminated else {
                ClipboardAudioFeedback.copy()
                complete()
                conclude("Copied to clipboard.", "Copied", "Press ⌘V to paste it")
                if dismissAfterCopy { slideDownAndHide() }
                return
            }
            let result = await ClipboardPasteDelivery.deliver(version: clipboardVersion, environment: .init(
                relinquishFocus: { [self] in self.hideImmediately(cancelPendingPaste: false) },
                targetIsAlive: { !target.isTerminated && stillCurrent() },
                targetIsFrontmost: { ClipboardStackPasteMonitor.isFrontmost(target) },
                // macOS 14+ activation is cooperative: AOM (still the active
                // app) yields first; ignoringOtherApps no longer has an effect.
                activateTarget: { NSApp.yieldActivation(to: target); return target.activate(options: []) },
                clipboardVersion: { NSPasteboard.general.changeCount },
                send: { !PresetManager.isUIPreview && !PresetManager.isRunningTests && ClipboardStackPasteMonitor.sendPaste(to: target) }))
            switch result {
            case .pasted:
                ClipboardIntelligence.shared.recordPaste(entryIDs: ids, destination: target, store: store)
                ClipboardAudioFeedback.paste()
                complete()
                if let autoApplied { report("Pasted with recipe “\(autoApplied)”. Paste As › Original skips it.") }
            case .clipboardChanged:
                conclude("Clipboard changed before pasting. Choose the item again.", "Clipboard Changed", "Choose the item again.")
            case .permissionDenied:
                conclude("Item copied. Enable Accessibility access to paste directly.", "Copied", "Press ⌘V to paste it")
            case .unavailable, .activationTimedOut:
                conclude("Destination unavailable. Item copied without pasting.", "Copied", "Press ⌘V to paste it")
            case .cancelled: break
            }
        }
    }

    /// "Paste to Safari" when direct paste can reach the destination.
    var pasteActionTitle: String {
        if store.settings.pasteDirectly, let name = destination?.localizedName, destination?.isTerminated == false {
            return "Paste to \(name)"
        }
        return "Paste"
    }

    /// Rename in place on the card, as Paste does (3.4.0; until then a
    /// "Rename Item" sheet). A card that is not on screen cannot take it, so
    /// the sheet still opens when no card started editing.
    func requestRename(_ item: ClipboardEntry) {
        state.renameRequestID = item.id
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self, self.state.renameRequestID == item.id else { return }
            self.state.renameRequestID = nil
            guard let current = self.store.entries.first(where: { $0.id == item.id }) else { return }
            let title = ClipboardSecretDisplay.conceals(current) ? "" : current.title
            self.state.editor = .init(operation: .renameEntry(item.id), title: "Rename Item", text: title)
        }
    }

    /// `isShown`: what it holds is on screen already, in the detached preview.
    func editEntry(_ item: ClipboardEntry, isShown: Bool = false) {
        guard isShown || mayDisplayContent(item) else { return }
        guard let editor = ClipEditing(item, in: store) else {
            // Nothing opens over a shelf that isn't there.
            if isVisible { openPreview(item) }
            return
        }
        switch editor {
        case .picture: hideImmediately()
        case .color: closePreview()
        case .words: break
        }
        editor.open(item, in: store) { request in
            if isVisible { state.editor = request } else { editorWithoutShelf.update(request: request, store: store) {} }
        }
    }

    /// 9.3 (U2): what can be done to a card, or to all the chosen ones when it
    /// is one of several: the menu, and VoiceOver's actions.
    func actions(on entry: ClipboardEntry) -> [AOMBarAction] { actionList(actionTargets(for: entry))?.actions ?? [] }

    func actionList(_ ids: [UUID]) -> ClipActionList? {
        let find: @MainActor (UUID) -> ClipboardEntry? = { [store] id in store.entries.first { $0.id == id } }
        let entries = ids.compactMap(find)
        guard let clips = ClipSelectionSnapshot(entries, revealed: state.revealedSecrets) else { return nil }
        let places: [ClipActionList.Place] = entries.count > 1 ? [] : ClipboardPanelState.showInTargets(for: entries[0], viewing: state.board,
                                                                               searching: state.isSearching,
                                                                               boards: store.boards).compactMap { id in
            guard let id else { return ClipActionList.Place(board: nil, title: "History") }
            return store.boards.first { $0.id == id }.map { ClipActionList.Place(board: id, title: $0.name) }
        }
        return ClipActionList(
            store: store, clips: clips,
            page: ClipActionList.Page(
                paste: { [weak self] entries, form in
                    var recipe: ClipboardRewrite?
                    if case .rewritten(let rewrite) = form { recipe = rewrite }
                    self?.paste(ids: entries.map(\.id), plainText: form == .plain, recipe: recipe, dismissAfterCopy: true, autoRecipe: form != .original)
                },
                pasteTitle: pasteActionTitle + (clips.isSingle ? "" : " \(clips.count.formatted()) Items"),
                copy: { [weak self] entries, form in self?.copy(entries.map(\.id), plainText: form == .plain) },
                look: { [weak self] in self?.openPreview($0) },
                lookKey: .init(.space, modifiers: []),
                places: places,
                show: { [weak self] in self?.state.showIn($1.board, entryID: $0.id) },
                edit: { [weak self] in self?.editEntry($0) },
                share: { [weak self] in AOMShare.show($0, in: self?.panel) },
                open: { [weak self] in self?.openExternally($0) },
                rename: { [weak self] in self?.requestRename($0) },
                removeBackground: { [weak self] in self?.removeBackground($0) },
                reveal: { [weak self] entry, shows in
                    if shows { self?.state.revealedSecrets.insert(entry.id) } else { self?.state.revealedSecrets.remove(entry.id) }
                },
                newPinboard: { [weak self] entries in
                    self?.state.editor = .init(operation: .newBoard, title: "New Pinboard", text: "", pins: Set(entries.map(\.id)))
                },
                delete: { [weak self] entries in
                    if entries.count > 1 { self?.state.pendingDeletion = entries.map(\.id) } else { self?.delete(entries.map(\.id)) }
                },
                say: { [weak self] text, _, undo in
                    self?.state.status = text + (text.hasSuffix(".") ? "" : ".") + (undo?.isDeletion == true ? " Press ⌘Z to undo." : "")
                }),
            live: { [weak self] in
                guard let now = clips.current(find) else {
                    self?.state.status = "The item changed. Choose it again."
                    return nil
                }
                return now
            })
    }

    private func copy(_ ids: [UUID], plainText: Bool) {
        do {
            _ = try store.write(entryIDs: ids, plainText: plainText)
            state.status = ClipboardPanelState.multiCopyStatus(count: ids.count)
        } catch { state.status = error.localizedDescription }
    }

    private func installMonitors() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
            guard let self, event.window === self.panel, self.state.editor == nil, self.state.preview == nil else { return event }
            if event.type == .flagsChanged {
                self.state.setCommandHeld(event.modifierFlags.contains(ClipboardPreferences.shared.quickModifier.flags))
                return event
            }
            if self.state.editingTitleID != nil { return event }
            if event.modifierFlags.contains(.command), event.keyCode == 3 {
                self.state.searchFocusToken = UUID()
                return nil
            }
            if self.state.searchFieldActive && [48, 125].contains(event.keyCode),
               event.modifierFlags.intersection([.command, .option, .control]).isEmpty {
                self.state.searchFieldActive = false
                _ = self.panel?.makeFirstResponder(nil)
                self.state.selectNeighbor(at: 0, in: self.store)
                return nil
            }
            if event.keyCode == 53 {
                // Inline text renaming uses its own Escape-to-cancel behavior.
                if self.state.editingTitleID != nil { return event }
                return self.handleEscape() ? nil : event
            }
            // Selection commands must work even if SwiftUI's search field still
            // owns the NSTextView first responder after a card mouse-down.
            // Ordinary typing/editing in the search field remains untouched.
            if (self.panel?.firstResponder as? NSTextView)?.isEditable == true {
                let hasSelection = !self.state.selectedIDs(in: self.store).isEmpty
                let command = event.modifierFlags.contains(.command)
                let digit = Int(event.charactersIgnoringModifiers ?? "") ?? 0
                let quickPaste = ClipboardPreferences.shared.isQuick(event.modifierFlags) && (1...9).contains(digit)
                let selectedAction = hasSelection && !self.state.searchFieldActive && (
                    [36, 76].contains(event.keyCode) ||
                    (command && event.keyCode == 8) ||
                    ClipboardHistoryKeyboard.selectionAction(
                        keyCode: event.keyCode,
                        characters: event.charactersIgnoringModifiers,
                        modifiers: event.modifierFlags) != nil)
                guard quickPaste || selectedAction || ClipboardConvertMenu.isAsked(event) else { return event }
            }
            return self.handleKey(event) ? nil : event
        }
        outsideMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.state.editor == nil, self.state.preview == nil else { return }
                self.hide()
            }
        }
        localClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            if let self, event.window !== self.panel, event.window?.level != .popUpMenu,
               !self.state.filtersExpanded, self.state.editor == nil, self.state.preview == nil { self.hide() }
            return event
        }
    }

    /// Deletes and keeps a neighbouring card selected; ⌘Z restores.
    func delete(_ ids: [UUID]) {
        let before = state.displayedResults(in: store)
        store.delete(entryIDs: ids)
        state.pendingDeletion = []
        state.clearSelection()
        if let index = before.firstIndex(where: { ids.contains($0.id) }) {
            state.selectNeighbor(at: index, in: store)
        }
        state.status = ids.count == 1 ? "Item deleted. Press ⌘Z to undo." : "\(ids.count) items deleted. Press ⌘Z to undo."
    }

    /// ⌘Z, and Undo Delete in the menu. 9.3.1: the menu's said nothing.
    func undoDelete() {
        let undone = store.undoLastDeletion()
        state.selected = Set(undone.entryIDs)
        state.focusedID = undone.entryIDs.first
        state.status = ClipboardPanelState.restoredStatus(items: undone.entryIDs.count, boards: undone.boardCount)
    }

    /// Targets of a card action: the whole selection when the card is part of
    /// it, otherwise just that card (Paste's context-menu behaviour).
    func actionTargets(for entry: ClipboardEntry) -> [UUID] {
        let selected = state.selectedIDs(in: store)
        return selected.contains(entry.id) ? selected : [entry.id]
    }

    /// Paste 7's Edit Image ▸ Remove Background: the cut-out is a new item
    /// right after the original, which is kept untouched.
    func removeBackground(_ entry: ClipboardEntry) {
        state.status = "Removing background…"
        Task { @MainActor in
            let source = await Task.detached(priority: .userInitiated) { entry.imageData.flatMap { NSBitmapImageRep(data: $0)?.cgImage } }.value
            guard let source else {
                state.status = "This item has no image to edit."
                return
            }
            do {
                let output = try await BackgroundRemoval.removingBackground(source)
                guard let created = await store.createImageItem(output, from: entry) else {
                    state.status = store.lastError ?? "Could not add the image."
                    return
                }
                state.selected = [created.id]
                state.focusedID = created.id
                state.status = "Background removed — added as a new item."
            } catch {
                state.status = error.localizedDescription
            }
        }
    }

    /// Paste's "Erase History": unpinned items go, pinboards stay; asks first.
    func confirmEraseHistory() {
        let review = store.reviewHistoryErase()
        let unpinned = review.count
        guard unpinned > 0 else { return }
        guard AOMDelete.ask(.several, "Erase clipboard history?", ClipboardEraseCopy.message(unpinned: unpinned),
                            button: "Erase History") else { return }
        state.status = "Erasing history…"
        Task { @MainActor in
            // 7.53.6: "erased" only once the encrypted history is written.
            guard let saved = await store.eraseHistorySaving(ifUnchanged: review) else {
                state.status = "Clipboard changed. Nothing was erased."
                return
            }
            state.selected.removeAll()
            state.status = saved == .saved ? "History erased. Pinned items were kept — Undo Delete brings the rest back."
                                           : ClipboardEraseCopy.result(saved)
        }
    }

    func togglePause() {
        if store.paused { store.resume() } else { store.pause() }
        state.status = store.paused ? "Clipboard history paused." : "Clipboard history resumed."
    }

    /// Paste's "Pause Paste ▸" durations. `nil` pauses until resumed.
    func pause(for minutes: Int?) {
        store.pause(for: (minutes ?? 0) * 60)
        guard let minutes else { state.status = "Clipboard history paused."; return }
        state.status = "Clipboard history paused for \(minutes >= 60 ? "\(minutes / 60) hour\(minutes >= 120 ? "s" : "")" : "\(minutes) minutes")."
    }

    func openSettings() {
        guard !PresetManager.isUIPreview else { return }
        hideImmediately()
        AppDelegate.current?.openSettingsWindow()
    }

    /// ⌘O: open a link in the browser or a file in its default app.
    func openExternally(_ entry: ClipboardEntry) {
        guard !PresetManager.isUIPreview, mayDisplayContent(entry) else { return }
        if !entry.fileURLs.isEmpty {
            hide()
            for url in entry.fileURLs.prefix(10) { NSWorkspace.shared.open(url) }
        } else if entry.kind == .link, let text = entry.text, let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
                  ["https", "http"].contains(url.scheme?.lowercased() ?? "") {
            hide()
            NSWorkspace.shared.open(url)
        }
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        let command = event.modifierFlags.contains(.command)
        let shift = event.modifierFlags.contains(.shift)
        let plain = ClipboardPreferences.shared.isPlain(event.modifierFlags)
        if event.keyCode == 53 { hide(); return true }
        if command && event.keyCode == 3 { state.searchFocusToken = UUID(); return true }
        if command && !shift && event.keyCode == 6 { undoDelete(); return true }
        if command && event.keyCode == 45 {
            if shift {
                state.editor = .init(operation: .newBoard, title: "New Pinboard", text: "")
            } else {
                state.editor = .init(operation: .newText, title: "New Text Item", text: "")
            }
            return true
        }
        let activeEntries = state.displayedResults(in: store)
        if command && event.keyCode == 8 {
            let ids = state.selectedIDs(in: store)
            guard !ids.isEmpty else { return false }
            copy(ids, plainText: plain)
            return true
        }
        if command && event.keyCode == 17 {
            togglePause()
            return true
        }
        if command && !shift && event.keyCode == 43 {   // ⌘, Settings
            openSettings()
            return true
        }
        if command && !shift && event.keyCode == 31,     // ⌘O Open link / file
           let item = activeEntries.first(where: { state.selected.contains($0.id) }) {
            openExternally(item)
            return true
        }
        if command && event.keyCode == 5,
           state.selected.count == 1, let id = state.selected.first,
           let entry = store.entries.first(where: { $0.id == id }) {
            state.showIn(ClipboardPanelState.home(of: entry, viewing: state.board, searching: state.isSearching,
                                                  boards: store.boards), entryID: id)
            return true
        }
        if event.keyCode == 48 {
            state.searchFocusToken = UUID()
            return true
        }
        if let action = ClipboardHistoryKeyboard.selectionAction(
            keyCode: event.keyCode, characters: event.charactersIgnoringModifiers,
            modifiers: event.modifierFlags),
           let item = activeEntries.first(where: { $0.id == state.focusedID && state.selected.contains($0.id) })
                ?? activeEntries.first(where: { state.selected.contains($0.id) }) {
            switch action {
            case .preview:
                if !event.isARepeat { openPreview(item) }
            case .edit:
                editEntry(item)
            case .rename:
                requestRename(item)
            }
            state.searchFieldActive = false
            return true
        }
        if command && (event.keyCode == 123 || event.keyCode == 124) {
            let boards: [UUID?] = [nil] + store.boards.map { Optional($0.id) }
            let index = boards.firstIndex(of: state.board) ?? 0
            state.selectBoard(boards[(index + (event.keyCode == 124 ? 1 : boards.count - 1)) % boards.count])
            return true
        }
        let entries = state.displayedResults(in: store)
        if ClipboardPreferences.shared.isQuick(event.modifierFlags), let text = event.charactersIgnoringModifiers, let number = Int(text),
           (1...9).contains(number) {
            let quickIDs = state.quickPasteIDs(in: store)
            if quickIDs.indices.contains(number - 1) {
                paste(ids: [quickIDs[number - 1]], plainText: plain, dismissAfterCopy: true); return true
            }
        }
        if ClipboardConvertMenu.isAsked(event) { convertSelected(); return true }
        if event.keyCode == 36 || event.keyCode == 76 { pasteSelected(plainText: plain); return true }
        let editingText = (panel?.firstResponder as? NSTextView)?.isEditable == true
        if !editingText && (event.keyCode == 123 || event.keyCode == 124),
           event.modifierFlags.intersection([.command, .option, .control]).isEmpty, !entries.isEmpty {
            let current = entries.firstIndex { $0.id == state.focusedID }
                ?? entries.firstIndex { state.selected.contains($0.id) } ?? -1
            let next = min(max(current + (event.keyCode == 124 ? 1 : -1), 0), entries.count - 1)
            state.select(entries[next].id, in: entries, extend: shift)
            state.keyboardScrollTarget = entries[next].id
            return true
        }
        // ⌘↑/⌘↓ (and Home/End) jump to the first/last item, as in Paste.
        if !editingText, !entries.isEmpty,
           (command && (event.keyCode == 126 || event.keyCode == 125)) || event.keyCode == 115 || event.keyCode == 119 {
            let target = (event.keyCode == 126 || event.keyCode == 115) ? entries[0] : entries[entries.count - 1]
            state.select(target.id, in: entries, extend: shift)
            state.keyboardScrollTarget = target.id
            return true
        }
        if !editingText && command && event.keyCode == 0 { state.selectAll(in: entries); return true }
        if !editingText && (event.keyCode == 51 || event.keyCode == 117),
           event.modifierFlags.intersection([.option, .control]).isEmpty {
            let selectedIDs = state.selectedIDs(in: store)
            guard !selectedIDs.isEmpty else { return false }
            if selectedIDs.count > 1 { state.pendingDeletion = selectedIDs } else { delete(selectedIDs) }
            return true
        }
        if event.modifierFlags.intersection([.command, .control]).isEmpty,
           let characters = event.characters, !characters.isEmpty,
           characters.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) && $0.value < 0xF700 }) {
            state.query += characters
            state.searchFocusToken = UUID()
            return true
        }
        return false
    }
}
