import AOMCore
import AppKit
import SwiftUI

/// 9.2.1: ⇧⌘6 shows the captures in a strip along the top of the screen, as
/// ⇧⌘V shows the clips along the bottom. 7.65 had taken the strip away and
/// opened the gallery in a window. It is the clipboard's strip, turned over:
/// the same glass, header, cards, height, keys and way out.
private final class CaptureShelfPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// The keys go to the plain view under the strip, not into SwiftUI's
    /// search for a view that takes them (as the clipboard's strip does).
    override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
        if responder == nil, let contentView { return super.makeFirstResponder(contentView) }
        return super.makeFirstResponder(responder)
    }

    // The key tap holds Esc back only while the strip shows.
    override func makeKeyAndOrderFront(_ sender: Any?) {
        KeyTap.set(.captureShelf, takesKeys: true)
        super.makeKeyAndOrderFront(sender)
    }

    override func orderOut(_ sender: Any?) {
        super.orderOut(sender)
        KeyTap.set(.captureShelf, takesKeys: false)
    }
}

private final class CaptureShelfContainer: NSView {
    override var acceptsFirstResponder: Bool { true }
}

/// What the strip shows and what is chosen in it. Pure but for the history.
@MainActor
final class CaptureShelfState: ObservableObject {
    typealias Filter = CaptureStudioView.CaptureFilter

    @Published var query = ""
    @Published var filter = Filter.all
    @Published private(set) var chosen = CaptureGallerySelection.Result(anchor: nil, others: [])
    @Published var searchExpanded = false
    @Published var searchActive = false
    @Published var searchFocusToken: UUID?
    @Published var scrollTarget: UUID?
    @Published var preview: UUID?
    @Published var pendingRemoval: CaptureRemovalReview?
    @Published var status = ""
    private let search = CaptureGallerySearch()

    /// The same search and the same filters as the gallery.
    func entries(in history: [CaptureHistoryEntry]) -> [CaptureHistoryEntry] {
        search.results(in: history, query: query).entries(in: filter)
    }

    func contains(_ id: UUID) -> Bool { chosen.anchor == id || chosen.others.contains(id) }
    var count: Int { chosen.others.count + (chosen.anchor == nil ? 0 : 1) }

    func chosenEntries(in shown: [CaptureHistoryEntry]) -> [CaptureHistoryEntry] {
        count == 0 ? [] : shown.filter { contains($0.id) }
    }

    func click(_ id: UUID, command: Bool = false, shift: Bool = false, in shown: [CaptureHistoryEntry]) {
        chosen = CaptureGallerySelection.click(id, command: command, shift: shift, anchor: chosen.anchor,
                                               others: chosen.others, order: shown.map(\.id))
    }

    func chooseAll(in shown: [CaptureHistoryEntry]) {
        guard let first = shown.first(where: { $0.id == chosen.anchor }) ?? shown.first else { return }
        chosen = .init(anchor: first.id, others: Set(shown.map(\.id)).subtracting([first.id]))
    }

    /// `step`: from the one with the keys; ⇧ takes those on the way too.
    func move(_ step: Int, extending: Bool = false, in shown: [CaptureHistoryEntry]) {
        guard !shown.isEmpty else { return }
        let from = shown.firstIndex { $0.id == lastMoved } ?? shown.firstIndex { $0.id == chosen.anchor }
        let to = from.map { min(max($0 + step, 0), shown.count - 1) } ?? 0
        click(shown[to].id, shift: extending && chosen.anchor != nil, in: shown)
        (lastMoved, scrollTarget) = (shown[to].id, shown[to].id)
    }

    func clear() {
        chosen = .init(anchor: nil, others: [])
        lastMoved = nil
    }

    /// What isn't shown isn't chosen: Delete must never reach what nobody sees.
    func reconcile(with shown: [CaptureHistoryEntry]) {
        let next = CaptureGallerySelection.reconcile(anchor: chosen.anchor, others: chosen.others, order: shown.map(\.id), stage: false)
        if next != chosen { chosen = next }
        if let preview, !shown.contains(where: { $0.id == preview }) { self.preview = nil }
        if let lastMoved, !shown.contains(where: { $0.id == lastMoved }) { self.lastMoved = nil }
    }

    /// The others stay as they are; the one that was chosen by itself hands on
    /// to the card that takes its place.
    func willRemove(_ ids: Set<UUID>, from shown: [CaptureHistoryEntry]) {
        let order = shown.map(\.id)
        if ids.count == 1, let id = ids.first {
            chosen = CaptureGallerySelection.removing(id, anchor: chosen.anchor, others: chosen.others, order: order)
        } else {
            chosen = CaptureGallerySelection.reconcile(anchor: chosen.anchor, others: chosen.others,
                                                       order: order.filter { !ids.contains($0) }, stage: false)
        }
        lastMoved = chosen.anchor
    }

    /// The end that ⇧ and an arrow move.
    private var lastMoved: UUID?

    /// Esc goes out one level at a time. False: the strip itself closes.
    func stepBack() -> Bool {
        if searchExpanded || !query.isEmpty {
            query = ""
            searchExpanded = false
            searchActive = false
        } else if count > 0 {
            clear()
        } else {
            return false
        }
        return true
    }
}

@MainActor
final class CaptureShelfController {
    static let shared = CaptureShelfController()
    let state = CaptureShelfState()
    private var panel: CaptureShelfPanel?
    private var overlay = AOMOverlayCoordinator.Slot()
    /// The app a capture is pasted into: the one in front when the strip came.
    private var destination: NSRunningApplication?
    private var monitors: [Any] = []
    private var pasteTask: Task<Void, Never>?
    private var generation = 0
    private var isLeaving = false
    private var history: CaptureHistory { .shared }
    private init() {}

    var isVisible: Bool { panel?.isVisible == true }
    var shown: [CaptureHistoryEntry] { state.entries(in: history.entries) }
    private static var animates: Bool {
        !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion && !PresetManager.isRunningTests
    }

    func toggle() { isVisible && !isLeaving ? hide() : show() }

    /// Along the top of `visible`, as high as the clipboard's strip.
    static func frame(in visible: CGRect, height: CGFloat) -> CGRect {
        CGRect(x: visible.minX + 8, y: visible.maxY - 8 - height, width: max(1, visible.width - 16), height: height)
    }

    /// Slid in from here: on its own display, and never past its top edge.
    static func start(of target: CGRect, on display: CGRect) -> CGRect {
        CGRect(x: target.minX, y: min(target.minY + 28, max(target.minY, display.maxY - target.height)),
               width: target.width, height: target.height)
    }

    func show() {
        guard let screen = NSScreen.underPointer ?? NSScreen.main else { return }
        AOMOverlayCoordinator.shared.present(.captureShelf, dismiss: { [weak self] in self?.hideNow() }) { [weak self] in
            self?.overlay.hold($0)
        }
        history.applyRetention()
        pasteTask?.cancel()
        generation += 1
        isLeaving = false
        let wasVisible = isVisible
        if !wasVisible {
            let front = NSWorkspace.shared.frontmostApplication
            destination = front?.processIdentifier == ProcessInfo.processInfo.processIdentifier ? nil : front
            state.status = ""
        }
        let panel = panel ?? makePanel()
        self.panel = panel
        panel.applyCaptureVisibilityPreference()
        if (panel.firstResponder as? NSTextView)?.isEditable != true { _ = panel.makeFirstResponder(nil) }
        let stored = CGFloat(UserDefaults.standard.double(forKey: "AOMClipboardPanelHeight"))
        let height = ClipboardPanelController.clampedHeight(stored > 0 ? stored : ClipboardPanelController.defaultHeight,
                                                            visibleHeight: screen.visibleFrame.height)
        let target = Self.frame(in: screen.visibleFrame, height: height)
        if wasVisible || !Self.animates {
            panel.alphaValue = 1
            panel.setFrame(target, display: true)
            panel.makeKeyAndOrderFront(nil)
        } else {
            panel.alphaValue = 0
            panel.setFrame(Self.start(of: target, on: screen.frame), display: true)
            panel.makeKeyAndOrderFront(nil)
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.15
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().setFrame(target, display: true)
                panel.animator().alphaValue = 1
            }
        }
        installMonitors()
    }

    private func makePanel() -> CaptureShelfPanel {
        let panel = CaptureShelfPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .floating
        AOMHUDWindow.configure(panel)
        panel.title = "Capture History"
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.animationBehavior = .none
        let container = CaptureShelfContainer()
        let hosting = NSHostingView(rootView: CaptureShelfView(state: state, controller: self))
        hosting.sizingOptions = []
        hosting.autoresizingMask = [.width, .height]
        hosting.frame = container.bounds
        container.addSubview(hosting)
        panel.contentView = container
        panel.initialFirstResponder = container
        panel.autorecalculatesKeyViewLoop = false
        return panel
    }

    /// Up and away.
    func hide() {
        pasteTask?.cancel()
        slideAway()
    }

    /// Another surface takes the screen now.
    func hideNow(cancelsPaste: Bool = true) {
        if cancelsPaste { pasteTask?.cancel() }
        generation += 1
        finish()
    }

    private func slideAway() {
        guard let panel, panel.isVisible, !isLeaving else {
            if !isLeaving { hideNow(cancelsPaste: false) }
            return
        }
        generation += 1
        let leaving = generation
        removeMonitors()
        guard Self.animates else { return finish() }
        isLeaving = true
        let done: @MainActor () -> Void = { [weak self] in
            guard let self, self.isLeaving, self.generation == leaving else { return }
            self.finish()
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.2
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().setFrame(Self.start(of: panel.frame, on: panel.screen?.frame ?? panel.frame), display: true)
            panel.animator().alphaValue = 0
        } completionHandler: {
            Task { @MainActor in done() }
        }
        // Never left half-faded where the completion is late.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { MainActor.assumeIsolated { done() } }
    }

    private func finish() {
        isLeaving = false
        removeMonitors()
        overlay.release()
        panel?.orderOut(nil)
        panel?.alphaValue = 1
        state.preview = nil
        state.pendingRemoval = nil
        state.query = ""
        state.searchExpanded = false
        state.searchActive = false
        state.clear()
    }

    // MARK: Keys and clicks

    @discardableResult
    func handleEscape() -> Bool {
        guard isVisible, state.pendingRemoval == nil else { return false }
        if state.preview != nil {
            closePreview()
        } else if state.stepBack() {
            _ = panel?.makeFirstResponder(nil)
        } else {
            hide()
        }
        return true
    }

    private var isTyping: Bool { (panel?.firstResponder as? NSTextView)?.isEditable == true }

    private func installMonitors() {
        guard monitors.isEmpty else { return }
        let keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.isVisible, !self.isLeaving, self.state.pendingRemoval == nil else { return event }
            if self.state.preview != nil {
                guard [49, 53].contains(event.keyCode), !(event.window?.firstResponder is NSTextView) else { return event }
                if !event.isARepeat { self.closePreview() }
                return nil
            }
            guard event.window === self.panel else { return event }
            return self.handleKey(event) ? nil : event
        }
        let outside = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.state.preview == nil, self.state.pendingRemoval == nil else { return }
                self.hide()
            }
        }
        let clicks = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            if let self, event.window !== self.panel, event.window?.level != .popUpMenu,
               self.state.preview == nil, self.state.pendingRemoval == nil { self.hide() }
            return event
        }
        monitors = [keys, outside, clicks].compactMap { $0 }
    }

    private func removeMonitors() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        let held = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let key = event.keyCode, entries = shown
        if key == 53 { return handleEscape() }
        if held == .command, key == 3 { return focusSearch() }
        if isTyping {
            // Down, or Return, leaves the field for the first card.
            guard [125, 36, 76].contains(key), held.isEmpty, (panel?.firstResponder as? NSTextView)?.hasMarkedText() != true else { return false }
            leaveSearch()
            if let first = entries.first { state.click(first.id, in: entries); state.scrollTarget = first.id }
            return true
        }
        let chosen = state.chosenEntries(in: entries)
        switch key {
        case 123, 124:
            guard held.subtracting(.shift).isEmpty else { return false }
            state.move(key == 124 ? 1 : -1, extending: held.contains(.shift), in: entries)
            return true
        case 115, 119, 125, 126:
            // Home and End, ⌘↑ and ⌘↓.
            guard held == (key > 120 ? .command : []) else { return false }
            state.move(key == 119 || key == 125 ? entries.count : -entries.count, in: entries)
            return true
        case 48:
            return held.isEmpty && focusSearch()
        case 49 where held.isEmpty: // Space
            if !event.isARepeat, let entry = chosen.first ?? entries.first { openPreview(entry) }
            return true
        case 36, 76:
            guard held.isEmpty, !event.isARepeat else { return false }
            paste(chosen.isEmpty ? Array(entries.prefix(1)) : chosen)
            return true
        case 51, 117:
            guard held.subtracting(.command).isEmpty, !chosen.isEmpty else { return false }
            askToRemove(chosen)
            return true
        default: break
        }
        if held == .command {
            switch AOMKeyLetter.of(event) {
            case "a": state.chooseAll(in: entries)
            case "c": copy(chosen)
            case "e": if chosen.count == 1 { edit(chosen[0]) }
            case "s": if chosen.count == 1 { save(chosen[0]) }
            case "w": hide()
            default: return false
            }
            return true
        }
        // The rest is typed: it filters.
        guard held.subtracting(.shift).isEmpty, let characters = event.characters, !characters.isEmpty,
              characters.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) && $0.value < 0xF700 }) else { return false }
        state.query += characters
        return focusSearch()
    }

    private func focusSearch() -> Bool {
        state.searchFocusToken = UUID()
        return true
    }

    func leaveSearch() {
        state.searchActive = false
        _ = panel?.makeFirstResponder(nil)
    }

    func click(_ entry: CaptureHistoryEntry, modifiers: NSEvent.ModifierFlags) {
        guard isVisible, !isLeaving, state.preview == nil, state.pendingRemoval == nil else { return }
        state.click(entry.id, command: modifiers.contains(.command), shift: modifiers.contains(.shift), in: shown)
        if isTyping { leaveSearch() }
    }

    // MARK: What can be done

    /// All the chosen ones when `entry` is one of them, else it alone.
    func targets(_ entry: CaptureHistoryEntry) -> [CaptureHistoryEntry] {
        state.contains(entry.id) ? state.chosenEntries(in: shown) : [entry]
    }

    private var pastesDirectly: Bool {
        ClipboardStore.shared.settings.pasteDirectly && destination?.isTerminated == false && AXIsProcessTrusted()
    }

    /// "Paste to Pages" where it can get there; else it is copied.
    var pasteTitle: String {
        guard pastesDirectly, let name = destination?.localizedName else { return "Copy and Close" }
        return "Paste to \(name)"
    }

    /// Return and a double-click, as on a clip.
    func paste(_ entries: [CaptureHistoryEntry]) {
        guard !entries.isEmpty, !isLeaving, !PresetManager.isUIPreview else { return }
        pasteTask?.cancel()
        let asked = generation, target = destination, direct = pastesDirectly
        pasteTask = Task { @MainActor [weak self] in
            guard let self, await self.write(entries, isCurrent: { self.generation == asked }), !Task.isCancelled,
                  self.generation == asked else { return }
            guard direct, let target, !target.isTerminated else {
                self.slideAway()
                return
            }
            let version = NSPasteboard.general.changeCount
            let result = await ClipboardPasteDelivery.deliver(version: version, environment: .init(
                relinquishFocus: { self.hideNow(cancelsPaste: false) },
                targetIsAlive: { !target.isTerminated },
                targetIsFrontmost: { ClipboardStackPasteMonitor.isFrontmost(target) },
                activateTarget: { NSApp.yieldActivation(to: target); return target.activate(options: []) },
                clipboardVersion: { NSPasteboard.general.changeCount },
                send: { !PresetManager.isRunningTests && ClipboardStackPasteMonitor.sendPaste(to: target) }))
            if result != .pasted, result != .cancelled {
                GestureHUD.shared.show(title: "Copied, Not Pasted", detail: "Press ⌘V in \(target.localizedName ?? "the app") to paste it.")
            }
        }
    }

    func copy(_ entries: [CaptureHistoryEntry]) {
        guard !entries.isEmpty else { return }
        let asked = generation
        Task { @MainActor [weak self] in
            guard let self, await self.write(entries, isCurrent: { self.generation == asked }) else { return }
            self.state.status = entries.count == 1 ? "Copied." : "Copied \(entries.count) captures."
        }
    }

    /// Onto the clipboard, unless something else was copied meanwhile. False
    /// when it wasn't, and the strip says why.
    private func write(_ entries: [CaptureHistoryEntry], isCurrent: @escaping @MainActor () -> Bool) async -> Bool {
        if entries.count == 1 {
            let failure = await withCheckedContinuation { done in
                CapturePreviewActions.copyReporting(entries[0], includeVerifiedFile: true, isCurrent: isCurrent) { done.resume(returning: $0) }
            }
            if let failure { state.status = failure }
            return failure == nil
        }
        let request = CaptureGalleryClipboard(entries), change = NSPasteboard.general.changeCount
        do {
            let items = try await request.prepare()
            guard isCurrent(), request.matches(entries), NSPasteboard.general.changeCount == change else {
                state.status = "The captures or the clipboard changed. Nothing was copied."
                return false
            }
            NSPasteboard.general.clearContents()
            guard NSPasteboard.general.writeObjects(items) else { throw CaptureError.captureFailed("Couldn't copy the captures.") }
            return true
        } catch {
            state.status = error.localizedDescription
            return false
        }
    }

    func edit(_ entry: CaptureHistoryEntry) {
        guard entry.studioMediaAvailable else { state.status = "The recording's file isn't there any more."; return }
        hideNow()
        CapturePreviewActions.edit(entry)
    }

    func save(_ entry: CaptureHistoryEntry) { CapturePreviewActions.save(entry) }

    func saveAs(_ entry: CaptureHistoryEntry) {
        hideNow()
        CapturePreviewActions.saveAs(entry)
    }

    func showInFinder(_ entry: CaptureHistoryEntry) {
        guard let url = entry.currentCaptureURL else { state.status = "The saved file isn't there any more."; return }
        hide()
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func pin(_ entry: CaptureHistoryEntry) {
        hideNow()
        PinnedScreenshotController.shared.pin(entry: entry, url: entry.currentCaptureURL)
    }

    func reopen(_ entry: CaptureHistoryEntry) {
        hide()
        CaptureCoordinator.shared.restoreToQuickAccess(entry)
    }

    func toggleKept(_ entry: CaptureHistoryEntry) {
        history.togglePin(entry)
        state.status = entry.isPinned ? "Kept in history." : "No longer kept in history."
    }

    func openPreview(_ entry: CaptureHistoryEntry) {
        if state.count != 1 || !state.contains(entry.id) { state.click(entry.id, in: shown) }
        state.scrollTarget = entry.id
        state.preview = entry.id
    }

    func closePreview() {
        state.preview = nil
        panel?.makeKeyAndOrderFront(nil)
        _ = panel?.makeFirstResponder(nil)
    }

    func openGallery() {
        hideNow()
        AppDelegate.current?.showMainWindow(on: .capture)
    }

    /// Asks first, as the gallery does: a capture that was never saved is gone.
    func askToRemove(_ entries: [CaptureHistoryEntry]) {
        guard !entries.isEmpty else { return }
        state.pendingRemoval = entries.count == 1 ? CaptureRemovalReview(single: entries[0]) : CaptureRemovalReview(selection: entries)
    }

    func remove(_ review: CaptureRemovalReview) {
        state.pendingRemoval = nil
        guard review.stillMatches(history.entries) else {
            state.status = "History changed. Nothing was removed."
            return
        }
        let ids = Set(review.selectionIDs ?? [review.singleID].compactMap { $0 })
        state.willRemove(ids, from: shown)
        history.removeFromHistory(ids)
        state.status = ids.count == 1 ? "Removed from history." : "Removed \(ids.count) captures from history."
    }
}

// MARK: - The strip

struct CaptureShelfView: View {
    @ObservedObject var state: CaptureShelfState
    @ObservedObject private var history = CaptureHistory.shared
    let controller: CaptureShelfController
    @FocusState private var searchFocused: Bool

    init(state: CaptureShelfState, controller: CaptureShelfController) {
        self.state = state
        self.controller = controller
    }

    var body: some View {
        let entries = state.entries(in: history.entries)
        VStack(spacing: 0) {
            header(count: entries.count)
            cards(entries)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .bottom) { message }
        .aomAnimation(.standard, value: state.status)
        .task(id: state.status) {
            guard !state.status.isEmpty else { return }
            let shown = state.status
            NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                                 userInfo: [.announcement: shown, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
            try? await Task.sleep(for: .seconds(ClipboardStatusTiming.seconds(for: shown)))
            if !Task.isCancelled, state.status == shown { state.status = "" }
        }
        .modifier(PastePanelBackground())
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("capture.shelf", ["count": entries.count, "chosen": state.count, "filter": state.filter.rawValue])
#endif
        .alert(state.pendingRemoval?.title ?? "", isPresented: Binding(
            get: { state.pendingRemoval != nil }, set: { if !$0 { state.pendingRemoval = nil } }
        ), presenting: state.pendingRemoval) { review in
            Button(review.action, role: .destructive) { controller.remove(review) }
            Button("Cancel", role: .cancel) { state.pendingRemoval = nil }
        } message: { Text($0.message) }
        .onChange(of: state.searchFocusToken) { _, _ in
            withAnimation(AOMMotion.quick) { state.searchExpanded = true }
            DispatchQueue.main.async { searchFocused = true }
        }
        .onChange(of: searchFocused) { _, focused in state.searchActive = focused }
        .onChange(of: state.searchActive) { _, active in searchFocused = active }
        .onChange(of: entries.map(\.id)) { _, _ in state.reconcile(with: state.entries(in: history.entries)) }
    }

    @ViewBuilder private var message: some View {
        if !state.status.isEmpty {
            Text(state.status)
                .aomText(AOMFont.callout.weight(.medium), AOMColor.text)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, AOMSpace.x4).frame(minHeight: AOMSize.rowSingle)
                .aomInPanelCapsule()
                .padding(.bottom, AOMSpace.x3)
                .transition(.opacity)
        }
    }

    // MARK: Header

    private func header(count: Int) -> some View {
        HStack(spacing: AOMSpace.x3) {
            search(count: count)
            HStack(spacing: AOMSpace.x1) {
                ForEach(CaptureShelfState.Filter.allCases) { filter in tab(filter) }
            }
            Spacer(minLength: AOMSpace.x2)
            Button { controller.openGallery() } label: { Label("Open Gallery", systemImage: "photo.on.rectangle.angled") }
                .buttonStyle(AOMSoftButtonStyle())
                .controlSize(.small)
                .fixedSize()
                .help("Open the Capture page")
        }
        .padding(.horizontal, AOMSpace.x5)
        .padding(.top, AOMSpace.x1)
        .frame(height: AOMSize.rowDetail + AOMSpace.x1)
    }

    private func search(count: Int) -> some View {
        HStack(spacing: AOMSpace.x2) {
            Button { state.searchFocusToken = UUID() } label: {
                HStack(spacing: AOMSpace.x2) {
                    Image(systemName: "magnifyingglass").font(AOMFont.body.weight(.medium))
                    if !state.searchExpanded {
                        Text("Search").font(AOMFont.body)
                        AOMKeycap(text: "⌘F")
                    }
                }
                .foregroundStyle(searchFocused ? AOMColor.text : AOMColor.textGuide)
                .padding(.horizontal, state.searchExpanded ? AOMSpace.x1 : AOMSpace.x3)
                .frame(height: AOMSize.rowStandard)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .fixedSize()
            .help("Search captures (⌘F)")
            .accessibilityLabel("Search captures")
            if state.searchExpanded {
                TextField("Search captures", text: $state.query)
                    .textFieldStyle(.plain).focusEffectDisabled()
                    .font(AOMFont.body)
                    .focused($searchFocused)
                    .frame(width: AOMFeatureSize.shelfSearchField.lowerBound)
                    .help("Search names, kinds and file names")
                if !state.query.isEmpty {
                    Text(count == 1 ? "1 result" : "\(count.formatted()) results")
                        .aomText(AOMFont.caption.monospacedDigit(), AOMColor.textGuide).fixedSize()
                }
            }
        }
    }

    /// As a pinboard's tab in the clipboard's strip.
    private func tab(_ filter: CaptureShelfState.Filter) -> some View {
        let isOn = state.filter == filter
        return Button {
            state.filter = filter
        } label: {
            HStack(spacing: AOMSpace.x1 + AOMSpace.x0_5) {
                Image(systemName: filter.symbol)
                    .aomText(AOMFont.caption, isOn ? AOMColor.text : AOMColor.textSecondary)
                if !state.searchExpanded || isOn {
                    Text(filter.rawValue).font(isOn ? AOMFont.pageStatus : AOMFont.body).lineLimit(1)
                }
            }
            .padding(.horizontal, AOMSpace.x3)
            .frame(height: AOMIcon.hitArea + AOMSpace.x0_5)
            .background(isOn ? AOMColor.groupHover : Color.clear, in: Capsule())
            .foregroundStyle(isOn ? AOMColor.text : AOMColor.textGuide)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help(filter.rawValue)
        .accessibilityLabel(filter.rawValue)
        .accessibilityAddTraits(.aomSelected(isOn))
    }

    // MARK: Cards

    private func cards(_ entries: [CaptureHistoryEntry]) -> some View {
        GeometryReader { geometry in
            let compact = geometry.size.height < AOMSize.clipCardRange.lowerBound + ClipboardPanelController.cardChrome
            let side = ClipboardPanelController.cardSide(height: geometry.size.height, compact: compact)
            if entries.isEmpty {
                empty.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal) {
                        LazyHStack(spacing: AOMSpace.x3 + AOMSpace.x0_5) {
                            ForEach(entries) { entry in
                                CaptureShelfCard(entry: entry, revision: .init(entry), side: side, compact: compact,
                                                 isChosen: state.contains(entry.id), searchActive: state.searchActive,
                                                 isPreviewing: state.preview == entry.id, controller: controller)
                                    .equatable()
                                    .id(entry.id)
                            }
                        }
                        .padding(.horizontal, ClipboardPanelView.shelfInset)
                        .padding(.top, compact ? AOMSpace.x2 : AOMSpace.x3)
                        .padding(.bottom, compact ? AOMSpace.x3 : AOMSpace.x6)
                        .frame(minHeight: geometry.size.height, alignment: .center)
                        .background(NativeScrollChrome(.hidden))
                    }
                    .scrollIndicators(.never)
                    .id(state.filter)
                    .onChange(of: state.scrollTarget) { _, id in if let id { proxy.scrollTo(id) } }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Captures")
    }

    /// The shortcut as it is now, not as AOM came with it.
    private var howToCapture: String {
        guard let keys = CaptureShortcuts.shared.shortcut(for: .captureArea)?.displayString else { return "What you capture comes here." }
        return "Press \(keys) to capture an area."
    }

    @ViewBuilder private var empty: some View {
        let isOff = CaptureSettings.historyCapacity == 0 && history.entries.isEmpty
        let isNarrowed = !state.query.isEmpty || state.filter != .all
        VStack(spacing: AOMSpace.x2) {
            Image(systemName: isNarrowed ? "magnifyingglass" : "photo.on.rectangle.angled")
                .font(AOMFont.hero.weight(.regular))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(AOMColor.textSecondary)
                .accessibilityHidden(true)
            Text(isOff ? "Capture history is off" : isNarrowed ? "Nothing found" : "No captures yet")
                .aomText(AOMFont.headline, AOMColor.text)
            Text(isOff ? "Captures are kept here once Capture Settings keeps some."
                 : isNarrowed ? "No capture matches the search and the filter." : howToCapture)
                .aomText(AOMFont.caption, AOMColor.textGuide)
            if isNarrowed {
                Button("Show All Captures") {
                    state.query = ""
                    state.filter = .all
                }
                .buttonStyle(AOMSoftButtonStyle()).controlSize(.small)
            }
        }
    }
}

// MARK: - A card

/// A clip's card with a capture on it: what it is and when over the picture.
struct CaptureShelfCard: View, Equatable {
    /// What can change of a capture while its card stays.
    struct Revision: Equatable {
        let thumbnail: String
        let isKept: Bool
        let isSaved: Bool
        @MainActor init(_ entry: CaptureHistoryEntry) {
            thumbnail = entry.thumbnailKey
            isKept = entry.isPinned
            isSaved = entry.hasExternalCopy
        }
    }

    let entry: CaptureHistoryEntry
    let revision: Revision
    let side: CGFloat
    let compact: Bool
    let isChosen: Bool
    let searchActive: Bool
    let isPreviewing: Bool
    let controller: CaptureShelfController
    @State private var isHovered = false

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.entry === rhs.entry && lhs.revision == rhs.revision && lhs.side == rhs.side && lhs.compact == rhs.compact
            && lhs.isChosen == rhs.isChosen && lhs.searchActive == rhs.searchActive && lhs.isPreviewing == rhs.isPreviewing
    }

    private var isVideo: Bool { entry.kind == .videoRecording }
    private var canSave: Bool { !revision.isSaved && !isVideo }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: ShelfCardMetrics.radius, style: .continuous)
        VStack(spacing: 0) {
            title
            picture
        }
        .frame(width: side, height: side)
        .background(AOMColor.surface)
        .clipShape(shape)
        .overlay { shape.strokeBorder(AOMColor.hairline, lineWidth: 0.5).allowsHitTesting(false) }
        .overlay {
            if isChosen {
                shape.strokeBorder(searchActive ? AOMColor.textGuide : AOMColor.accent, lineWidth: 2)
                    .padding(-2).allowsHitTesting(false)
            }
        }
        .contentShape(shape)
        // One recogniser: the first click chooses at once, the second pastes.
        .onTapGesture {
            let event = NSApp.currentEvent
            if (event?.clickCount ?? 1) >= 2 { controller.paste([entry]) } else { controller.click(entry, modifiers: event?.modifierFlags ?? []) }
        }
        .onHover { isHovered = $0 }
        .onDrag { CaptureItemActions.dragProvider(entry) }
        .contextMenu { menu }
        .aomPopover(isPresented: Binding(get: { isPreviewing }, set: { if !$0, isPreviewing { controller.closePreview() } }),
                    attachmentAnchor: .rect(.bounds), arrowEdge: .bottom) {
            CapturePreviewContent(entry: entry, onClose: { controller.closePreview() })
                .frame(width: AOMFeatureSize.capturePreview.width, height: AOMFeatureSize.capturePreview.height)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(entry.spokenName + (revision.isKept ? ", kept in history" : ""))
        .accessibilityAddTraits(.aomSelected(isChosen, base: .isButton))
        .accessibilityAction(.default) { controller.click(entry, modifiers: []) }
        .accessibilityAction(named: "Copy") { controller.copy([entry]) }
        .accessibilityAction(named: isVideo ? "Edit Recording" : "Annotate") { controller.edit(entry) }
        .accessibilityAction(named: "Preview") { controller.openPreview(entry) }
        .accessibilityAction(named: "Remove from History…") { controller.askToRemove([entry]) }
    }

    private var title: some View {
        HStack(spacing: AOMSpace.x2) {
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.displayName)
                    .aomText(compact ? AOMFont.callout.weight(.semibold) : AOMFont.headline, AOMColor.text)
                    .lineLimit(1).truncationMode(.middle)
                TimelineView(.everyMinute) { context in
                    Text(ClipboardRelativeDate.string(entry.capturedAt, now: context.date))
                        .aomText(compact ? AOMFont.caption : AOMFont.callout, AOMColor.textGuide).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if revision.isKept {
                Image(systemName: "bookmark.fill").font(AOMFont.caption).foregroundStyle(AOMColor.textSecondary)
                    .help("Kept in history").accessibilityHidden(true)
            }
            Image(systemName: entry.kind.shelfSymbol)
                .font(AOMFont.body).foregroundStyle(AOMColor.textSecondary)
                .help(entry.kind.displayName).accessibilityHidden(true)
        }
        .padding(.horizontal, AOMSpace.x3)
        .frame(height: compact ? ShelfCardMetrics.headerCompact : ShelfCardMetrics.header)
    }

    private var picture: some View {
        ZStack {
            AOMColor.sunken
            CaptureThumbnailView(entry: entry, interpolation: .high)
                .clipShape(RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous))
                .padding(AOMSpace.x2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .overlay(alignment: .bottomTrailing) {
            if !isHovered {
                HStack(spacing: AOMSpace.x1) {
                    if isVideo { Image(systemName: "play.fill") }
                    Text("\(entry.pixelWidth.formatted(.number.grouping(.never))) × \(entry.pixelHeight.formatted(.number.grouping(.never)))")
                        .monospacedDigit()
                }
                .font(AOMFont.caption.weight(.medium)).lineLimit(1)
                .padding(.horizontal, AOMSpace.x1 + AOMSpace.x0_5).frame(height: AOMIcon.row)
                .aomMediaBadge()
                .padding(AOMSpace.x2)
                .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .bottom) {
            // The four used most; the menu has them all.
            if isHovered {
                HStack(spacing: 0) {
                    AOMIconButton("doc.on.doc", label: "Copy (⌘C)") { controller.copy([entry]) }
                    if canSave { AOMIconButton("square.and.arrow.down", label: "Save (⌘S)") { controller.save(entry) } }
                    AOMIconButton(isVideo ? "scissors" : "pencil.tip.crop.circle", label: isVideo ? "Edit Recording (⌘E)" : "Annotate (⌘E)") {
                        controller.edit(entry)
                    }
                    AOMIconButton("pin", label: "Pin to Screen") { controller.pin(entry) }
                }
                .background(AOMColor.raised, in: Capsule())
                .overlay(Capsule().strokeBorder(AOMColor.hairline, lineWidth: 0.5))
                .padding(.bottom, AOMSpace.x2)
            }
        }
    }

    /// The gallery's words in the gallery's order. Of several that are chosen
    /// it has what can be done to all of them.
    @ViewBuilder private var menu: some View {
        let targets = controller.targets(entry)
        if targets.count > 1 {
            Button(controller.pasteTitle) { controller.paste(targets) }
            Button("Copy \(targets.count) Captures") { controller.copy(targets) }
            Divider()
            Button("Remove \(targets.count) from History…", role: .destructive) { controller.askToRemove(targets) }
        } else {
            Button(controller.pasteTitle) { controller.paste([entry]) }
            Button("Copy") { controller.copy([entry]) }.disabled(!entry.studioMediaAvailable)
            if canSave { Button("Save") { controller.save(entry) } }
            if !isVideo { Button("Save As…") { controller.saveAs(entry) } }
            if revision.isSaved { Button("Show in Finder") { controller.showInFinder(entry) } }
            Button(isVideo ? "Edit Recording" : "Annotate") { controller.edit(entry) }.disabled(!entry.studioMediaAvailable)
            Button("Pin to Screen") { controller.pin(entry) }
            Button("Preview") { controller.openPreview(entry) }
            Divider()
            Button("Reopen in Quick Access") { controller.reopen(entry) }
            Button(revision.isKept ? "Don't Keep in History" : "Keep in History") { controller.toggleKept(entry) }
            Divider()
            Button("Remove from History…", role: .destructive) { controller.askToRemove([entry]) }
        }
    }
}

private extension CaptureKind {
    var shelfSymbol: String {
        switch self {
        case .videoRecording: "video"
        case .scrolling: "arrow.up.and.down.text.horizontal"
        case .window, .windowUnderCursor: "macwindow"
        case .fullscreen: "display"
        case .area, .previousArea, .selection: "viewfinder"
        }
    }
}
