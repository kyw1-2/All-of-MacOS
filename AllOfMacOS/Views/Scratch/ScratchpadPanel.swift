import AOMCore
import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// 7.28 (SideNotes): the Scratchpad slides in at the right edge of the
/// screen under the pointer and takes typing without switching apps. It
/// hides when another window gets the keyboard, unless kept open.
/// Optionally the pointer resting at the edge opens it.
@MainActor
final class ScratchpadController: NSObject, NSWindowDelegate {
    static let shared = ScratchpadController()
    static let edgeKey = "AOMScratchpadEdgeOpen"
    static let keepOpenKey = "AOMScratchpadKeepOpen"
    static let width: CGFloat = 340

    private var panel: SnippetCaretPanel?
    private var keyMonitor: Any?
    private var letGo: DispatchWorkItem?
    /// How long a hidden panel's view stays (9.3.1): the notes are the store's,
    /// but the editor, its undo and the list stayed for the day after one look.
    private static let keptSeconds: TimeInterval = 300

    var isVisible: Bool { panel?.isVisible == true }
    var keepsOpen: Bool { UserDefaults.standard.bool(forKey: Self.keepOpenKey) }

    func toggle() { isVisible ? hide() : show() }

    func show(newNote text: String? = nil) {
        if let text { ScratchpadStore.shared.add(text) }
        letGo?.cancel()
        letGo = nil
        let screen = NSScreen.underPointer
        let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1_440, height: 900)
        let height = min(620, visible.height - 40)
        let frame = CGRect(x: visible.maxX - Self.width - 8, y: visible.midY - height / 2, width: Self.width, height: height)
        let panel = self.panel ?? makePanel()
        if !panel.isVisible {
            // Slide in from the edge.
            panel.setFrame(frame.offsetBy(dx: Self.width / 2, dy: 0), display: false)
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.16
                panel.animator().setFrame(frame, display: true)
                panel.animator().alphaValue = 1
            }
        }
        panel.makeKey()
        installKeyMonitor()
    }

    func hide() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        ScratchpadStore.shared.save()
        guard let panel else { return }
        panel.orderOut(nil)
        letGo?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, let panel = self.panel, !panel.isVisible else { return }
            panel.contentView = nil
            self.panel = nil
        }
        letGo = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.keptSeconds, execute: work)
    }

    func newFromClipboard() {
        guard let text = NSPasteboard.general.string(forType: .string), !text.isEmpty else {
            GestureHUD.shared.show(title: "Nothing to paste", detail: "The clipboard has no text.", icon: "note.text")
            return
        }
        show(newNote: text)
    }

    private func makePanel() -> SnippetCaretPanel {
        let panel = SnippetCaretPanel.make(contentRect: CGRect(origin: .zero, size: CGSize(width: Self.width, height: 560)))
        panel.level = .floating
        panel.isMovableByWindowBackground = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = NSHostingView(rootView: ScratchpadView(store: ScratchpadStore.shared, close: { [weak self] in self?.hide() }))
        panel.delegate = self
        panel.setAccessibilityLabel("Scratchpad")
        self.panel = panel
        return panel
    }

    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === self.panel else { return event }
            if event.keyCode == 53 {
                if (self.panel?.firstResponder as? NSTextView)?.hasMarkedText() == true { return event }
                self.hide()
                return nil
            }
            if event.modifierFlags.contains(.command), AOMKeyLetter.of(event) == "n" {
                // Held down, one new note and not ten (9.3.1).
                if !event.isARepeat { ScratchpadStore.shared.add() }
                return nil
            }
            return event
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        guard !keepsOpen else { return }
        // A sheet or menu of the panel itself takes key briefly; check after it settles.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, let panel = self.panel, !panel.isKeyWindow, panel.attachedSheet == nil else { return }
                self.hide()
            }
        }
    }

    // MARK: Screen edge

    func refreshEdgeTrigger() {
        let on = UserDefaults.standard.bool(forKey: Self.edgeKey) && !PresetManager.isRunningTests && !PresetManager.isUIPreview
        let edge = AOMRestZones.Zone(area: Self.edge(of:), delay: 0.25) { [weak self] in
            guard let self, !self.isVisible else { return }
            self.show()
        }
        AOMRestZones.shared.set(on ? edge : nil, for: "scratchpad")
    }

    /// The right edge's middle 60 %, the last two points of the screen (the
    /// corners stay for hot corners).
    nonisolated static func edge(of screen: CGRect) -> CGRect {
        CGRect(x: screen.maxX - 2, y: screen.minY + screen.height * 0.2, width: 2, height: screen.height * 0.6)
    }
}

struct ScratchpadView: View {
    @ObservedObject var store: ScratchpadStore
    let close: () -> Void
    @AppStorage(ScratchpadController.keepOpenKey) private var keepOpen = false
    @FocusState private var editorFocused: Bool
    @Environment(\.undoManager) private var undoManager
    @StateObject private var toast = AOMToastModel()

    private var selected: ScratchpadStore.Note? { store.notes.first { $0.id == store.selection } }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            notesStrip
            Divider()
            if let note = selected {
                // 9.3.1: an editor for each note. One editor changed its text
                // under a history that went on, so ⌘Z after choosing another
                // note undid the last note's typing in this one.
                editor(note).id(note.id)
            } else {
                // 7.40: the shared empty state (glyph, title, one line, the action).
                AOMEmptyState("No notes yet", systemImage: "note.text",
                              message: "⌘N for a new note. A line ending in = shows its answer.") {
                    Button("New Note") { store.add(); editorFocused = true }
                }
            }
        }
        .background(.regularMaterial)
        .aomToast(toast)
        .onChange(of: store.selection) { _, _ in undoManager?.removeAllActions() }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "note.text").foregroundStyle(AOMColor.textSecondary)
            Text("Scratchpad").font(AOMFont.section)
            Spacer()
            Button { store.add(); editorFocused = true } label: { Image(systemName: "square.and.pencil") }
                .buttonStyle(.borderless).help("New note (⌘N)").accessibilityLabel("New note")
            Button { _ = store.addFromClipboard(); editorFocused = true } label: { Image(systemName: "doc.on.clipboard") }
                .buttonStyle(.borderless).help("New note from the clipboard").accessibilityLabel("New note from the clipboard")
            Toggle(isOn: $keepOpen) { Image(systemName: "pin") }
                .toggleStyle(.button).buttonStyle(.borderless)
                .help("Keep open when another app is used").accessibilityLabel("Keep the scratchpad open")
            Button(action: close) { Image(systemName: "xmark") }
                .buttonStyle(.borderless).help("Hide (Esc)").accessibilityLabel("Hide the scratchpad")
        }
        .padding(.horizontal, 12)
        .padding(.top, 10)
        .padding(.bottom, 8)
    }

    private var notesStrip: some View {
        ScrollView {
            VStack(spacing: 2) {
                ForEach(store.ordered) { note in
                    HStack(spacing: 6) {
                        Circle().fill(Self.color(note.color)).frame(width: 8, height: 8)
                        Text(note.title).lineLimit(1).font(AOMFont.callout)
                        Spacer()
                        if note.pinned { Image(systemName: "pin.fill").font(AOMFont.badge).foregroundStyle(AOMColor.textSecondary).accessibilityLabel("Pinned") }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(note.id == store.selection ? AOMFill.accent(.chosen) : Color.clear,
                                in: RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous))
                    .aomTapTarget(isSelected: note.id == store.selection) { store.selection = note.id }
                    .accessibilityElement(children: .combine)
                    .onDrag {
                        guard let url = store.exportFile(note) else { return NSItemProvider() }
                        return NSItemProvider(contentsOf: url) ?? NSItemProvider()
                    }
                    .contextMenu {
                        Button(note.pinned ? "Unpin" : "Pin to Top") { store.togglePin(note.id) }
                        Menu("Color") {
                            ForEach(ScratchpadStore.colors, id: \.self) { color in
                                Button(color.capitalized) { store.setColor(note.id, color) }
                            }
                        }
                        Button("Copy Text") {
                            AOMPlainText.write(note.text)
                        }
                        Divider()
                        Button("Delete", role: .destructive) { delete(note) }
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.aomSelected(note.id == store.selection))
                }
            }
            .padding(6)
        }
        .frame(maxHeight: 150)
    }

    /// With Undo (9.3.1): a note was gone for good, one line under Copy Text.
    private func delete(_ note: ScratchpadStore.Note) {
        guard !note.text.allSatisfy(\.isWhitespace) else { store.remove(note.id); return }
        // The window's own history is the editor's, and ends with each note;
        // the toast's Undo answers ⌘Z while it shows.
        AOMDelete.now("Delete Note", said: "Note deleted", undoManager: nil, toast: toast,
                      perform: { store.remove(note.id) }, revert: { Self.restore(note, in: store) })
    }

    /// The note again, with its words, its colour and its pin.
    static func restore(_ note: ScratchpadStore.Note, in store: ScratchpadStore) {
        let back = store.add(note.text)
        store.setColor(back.id, note.color)
        if note.pinned { store.togglePin(back.id) }
    }

    private func editor(_ note: ScratchpadStore.Note) -> some View {
        let answers = ScratchpadMath.answers(in: note.text)
        return VStack(spacing: 0) {
            TextEditor(text: Binding(get: { store.notes.first { $0.id == note.id }?.text ?? "" }, set: { store.update(note.id, text: $0) }))
                .font(.system(.body, design: .default))
                .scrollContentBackground(.hidden)
                .background(Self.color(note.color).opacity(0.08))
                .focused($editorFocused)
                .padding(8)
                .accessibilityLabel("Note text")
            if !answers.isEmpty {
                Divider()
                // 9.3.1: a long list of sums scrolls; it took the editor's room.
                if answers.count > 6 {
                    ScrollView { answerList(answers) }.frame(height: 150)
                } else {
                    answerList(answers)
                }
            }
        }
        // After the last note's editor has let go of the keys, and as a change:
        // true again would move nothing.
        .onAppear {
            editorFocused = false
            DispatchQueue.main.async { editorFocused = true }
        }
    }

    private func answerList(_ answers: [ScratchpadMath.Answer]) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(answers, id: \.line) { answer in
                HStack {
                    Text(answer.expression).foregroundStyle(AOMColor.textGuide).lineLimit(1).help(answer.expression)
                    Spacer()
                    Text("= " + answer.answer).font(AOMFont.body.monospacedDigit().weight(.semibold)).textSelection(.enabled)
                }
                .font(AOMFont.callout)
            }
        }
        .padding(10)
    }

    static func color(_ name: String) -> Color {
        switch name {
        case "blue": return .blue
        case "green": return .green
        case "pink": return .pink
        case "gray": return .gray
        default: return .yellow
        }
    }
}
