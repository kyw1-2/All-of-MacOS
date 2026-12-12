import AOMCore
import AOMTextProcessing
import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// 7.28 (SideNotes): the Scratchpad slides in at the right edge of the
/// screen under the pointer and takes typing without switching apps. It
/// hides when another window gets the keyboard, unless kept open.
/// Optionally the pointer resting at the edge opens it; that monitor
/// exists only while the setting is on.
@MainActor
final class ScratchpadController: NSObject, NSWindowDelegate {
    static let shared = ScratchpadController()
    static let edgeKey = "AOMScratchpadEdgeOpen"
    static let keepOpenKey = "AOMScratchpadKeepOpen"
    static let width: CGFloat = 340

    private var panel: SnippetCaretPanel?
    private var edgeMonitor: Any?
    private var edgeSince: TimeInterval?
    private var keyMonitor: Any?

    var isVisible: Bool { panel?.isVisible == true }
    var keepsOpen: Bool { UserDefaults.standard.bool(forKey: Self.keepOpenKey) }

    func toggle() { isVisible ? hide() : show() }

    func show(newNote text: String? = nil) {
        if let text { ScratchpadStore.shared.add(text) }
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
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
        ScratchpadStore.shared.saveNow()
        panel?.orderOut(nil)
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
            if event.keyCode == 53 { self.hide(); return nil }
            if event.modifierFlags.contains(.command), event.charactersIgnoringModifiers == "n" {
                ScratchpadStore.shared.add(); return nil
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
        if on, edgeMonitor == nil {
            edgeMonitor = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { _ in
                MainActor.assumeIsolated { ScratchpadController.shared.pointerMoved() }
            }
        } else if !on, let edgeMonitor {
            NSEvent.removeMonitor(edgeMonitor)
            self.edgeMonitor = nil
        }
    }

    private func pointerMoved() {
        let mouse = NSEvent.mouseLocation
        guard !isVisible, NSEvent.pressedMouseButtons == 0,
              let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }),
              Self.isAtEdge(mouse, screen: screen.frame) else { edgeSince = nil; return }
        let now = ProcessInfo.processInfo.systemUptime
        guard let since = edgeSince else { edgeSince = now; return }
        if now - since >= 0.25 { edgeSince = nil; show() }
    }

    /// Pure: the right edge's middle 60 %, the last two points of the screen
    /// (the corners stay for hot corners).
    static func isAtEdge(_ point: CGPoint, screen: CGRect) -> Bool {
        point.x >= screen.maxX - 2 && point.y > screen.minY + screen.height * 0.2 && point.y < screen.maxY - screen.height * 0.2
    }
}

struct ScratchpadView: View {
    @ObservedObject var store: ScratchpadStore
    let close: () -> Void
    @AppStorage(ScratchpadController.keepOpenKey) private var keepOpen = false
    @FocusState private var editorFocused: Bool

    private var selected: ScratchpadStore.Note? { store.notes.first { $0.id == store.selection } }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            notesStrip
            Divider()
            if let note = selected {
                editor(note)
            } else {
                // 7.40: the shared empty state (glyph, title, one line, the action).
                AOMEmptyState("No notes yet", systemImage: "note.text",
                              message: "⌘N for a new note. A line ending in = shows its answer.") {
                    Button("New Note") { store.add(); editorFocused = true }
                }
            }
        }
        .background(.regularMaterial)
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
                        Text(note.title).lineLimit(1).font(.callout)
                        Spacer()
                        if note.pinned { Image(systemName: "pin.fill").font(AOMFont.badge).foregroundStyle(AOMColor.textSecondary).accessibilityLabel("Pinned") }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(note.id == store.selection ? Color.accentColor.opacity(0.18) : Color.clear,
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
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(note.text, forType: .string)
                        }
                        Divider()
                        Button("Delete", role: .destructive) { store.remove(note.id) }
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.aomSelected(note.id == store.selection))
                }
            }
            .padding(6)
        }
        .frame(maxHeight: 150)
    }

    private func editor(_ note: ScratchpadStore.Note) -> some View {
        let answers = ScratchpadMath.answers(in: note.text)
        return VStack(spacing: 0) {
            TextEditor(text: Binding(get: { selected?.text ?? "" }, set: { store.update(note.id, text: $0) }))
                .font(.system(.body, design: .default))
                .scrollContentBackground(.hidden)
                .background(Self.color(note.color).opacity(0.08))
                .focused($editorFocused)
                .padding(8)
                .accessibilityLabel("Note text")
            if !answers.isEmpty {
                Divider()
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(answers, id: \.line) { answer in
                        HStack {
                            Text(answer.expression).foregroundStyle(AOMColor.textSecondary).lineLimit(1)
                            Spacer()
                            Text("= " + answer.answer).font(.body.monospacedDigit().weight(.semibold)).textSelection(.enabled)
                        }
                        .font(.callout)
                    }
                }
                .padding(10)
            }
        }
        .onAppear { editorFocused = true }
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
