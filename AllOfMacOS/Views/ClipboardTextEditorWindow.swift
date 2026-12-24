import AOMCore
import AppKit
import SwiftUI

/// Presents text composition independently of the clipboard shelf. Non-text
/// naming dialogs retain their existing sheet presentation.
@MainActor
struct ClipboardTextEditorPresenter: NSViewRepresentable {
    @Binding var request: ClipboardEditorRequest?
    let store: ClipboardStore

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> NSView { NSView(frame: .zero) }
    func updateNSView(_ nsView: NSView, context: Context) {
        let binding = $request
        context.coordinator.update(request: request, store: store) { binding.wrappedValue = nil }
    }
    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) { coordinator.close() }

    private final class ClipboardTextPanel: NSPanel {
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { false }
    }

    @MainActor
    final class Coordinator: NSObject, NSWindowDelegate, AOMUnsavedWork {
        private var panel: NSPanel?
        private var requestID: UUID?
        private var editor: ClipboardRichTextModel?
        private var onDismiss: (() -> Void)?

        func update(request: ClipboardEditorRequest?, store: ClipboardStore, dismiss: @escaping () -> Void) {
            guard let request, request.isTextEditor else { close(); return }
            guard requestID != request.id else { return }
            close()
            requestID = request.id
            onDismiss = dismiss
            let model = ClipboardRichTextModel(request: request, store: store)
            editor = model
            let size: NSSize
            if case .newText = request.operation { size = NSSize(width: 500, height: 360) }
            else { size = NSSize(width: 390, height: 316) }
            let window = ClipboardTextPanel(contentRect: NSRect(origin: .zero, size: size),
                                 styleMask: [.borderless, .resizable, .nonactivatingPanel], backing: .buffered, defer: false)
            window.sharingType = ClipboardPreferences.shared.showInScreenCapture ? .readOnly : .none
            window.level = .floating
            AOMHUDWindow.configure(window)
            window.isReleasedWhenClosed = false
            window.hidesOnDeactivate = false
            window.isMovableByWindowBackground = true
            window.minSize = NSSize(width: 350, height: 240)
            window.delegate = self
            let content = ClipboardRichTextEditor(model: model, request: request, store: store) { [weak self] in
                self?.finish()
            }
            window.contentView = NSHostingView(rootView: content)
            panel = window
            window.center()
            // It takes the keys by itself; the app at work stays in front.
            AOMHUDWindow.present(window, makeKey: true)
        }

        func unsavedWork(in window: NSWindow) -> String? { editor?.hasChanges == true ? "Clipboard Text" : nil }

        func windowShouldClose(_ sender: NSWindow) -> Bool {
            guard let editor, editor.hasChanges else { finish(); return false }
            let alert = NSAlert()
            alert.messageText = "Discard changes?"
            alert.informativeText = "Your changes to this clipboard item have not been saved."
            alert.addButton(withTitle: "Keep Editing")
            alert.addButton(withTitle: "Discard")
            alert.beginSheetModal(for: sender) { [weak self] response in
                if response == .alertSecondButtonReturn { self?.finish() }
            }
            return false
        }

        private func finish() {
            let callback = onDismiss
            close()
            callback?()
        }
        func close() {
            if let panel {
                panel.delegate = nil
                AOMHUDWindow.dismiss(panel) { panel.close() }
            }
            panel = nil
            requestID = nil
            editor = nil
            onDismiss = nil
        }
    }
}

@MainActor
final class ClipboardRichTextModel: NSObject, ObservableObject, NSTextViewDelegate {
    enum Formatting { case bold, italic, underline, strike }
    /// What the line under the text says and whether there is something to
    /// save, counted off the main thread once the typing rests. 9.2 (re-review
    /// 04-16): each letter copied the whole document and counted its words.
    @Published private(set) var summary = ""
    @Published private(set) var canSave = false
    @Published private(set) var bold = false
    @Published private(set) var italic = false
    @Published private(set) var underline = false
    @Published private(set) var strike = false
    let original: NSAttributedString
    weak var textView: NSTextView?
    private var isEdited = false
    private var counting: Task<Void, Never>?

    init(request: ClipboardEditorRequest, store: ClipboardStore) {
        var initial: NSAttributedString?
        if case .editEntry(let id) = request.operation,
           let entry = store.entries.first(where: { $0.id == id }),
           // Only this one is read; the clip's HTML and pictures aren't needed.
           let data = entry.items.indices.lazy.compactMap({ entry.payload(NSPasteboard.PasteboardType.rtf.rawValue, in: $0) }).first {
            initial = try? NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil)
        }
        let attributed = initial ?? NSAttributedString(string: request.text, attributes: [
            .font: NSFont.systemFont(ofSize: 14), .foregroundColor: NSColor.black
        ])
        original = attributed
        super.init()
        count(after: .zero)
    }

    /// A copy of the text as it stands, for saving and for asking before it is lost.
    var value: NSAttributedString { textView.map { NSAttributedString(attributedString: $0.attributedString()) } ?? original }
    var hasChanges: Bool { isEdited && !value.isEqual(to: original) }

    nonisolated static func isSavable(_ text: String) -> Bool {
        text.contains { !$0.isWhitespace } && text.utf8.count <= ClipboardStore.maximumEntryBytes
    }

    private func count(after delay: Duration) {
        counting?.cancel()
        counting = Task { [weak self] in
            if delay > .zero { try? await Task.sleep(for: delay) }
            guard !Task.isCancelled, let self else { return }
            let text = textView?.string ?? original.string
            let (line, savable) = await Task.detached(priority: .userInitiated) {
                (ClipboardPreviewCache.summary(of: text).line, Self.isSavable(text))
            }.value
            guard !Task.isCancelled else { return }
            if summary != line { summary = line }
            if canSave != savable { canSave = savable }
        }
    }
    func textDidChange(_ notification: Notification) { synchronize() }

    @available(macOS 15.2, *)
    func showWritingTools() {
        guard let textView else { return }
        textView.window?.makeFirstResponder(textView)
        if textView.selectedRange().length == 0 { textView.selectAll(nil) }
        textView.showWritingTools(nil)
    }
    func textViewDidChangeSelection(_ notification: Notification) { synchronizeFormatting() }
    private func synchronize() {
        guard let textView else { return }
        isEdited = true
        // The first letter turns Save on at once; the count comes after a rest.
        let hasText = textView.textStorage?.length != 0
        if !hasText || !canSave { canSave = hasText }
        count(after: .milliseconds(200))
        synchronizeFormatting()
    }
    private func synchronizeFormatting() {
        guard let textView else { return }
        let selection = textView.selectedRange()
        let attrs: [NSAttributedString.Key: Any]
        if selection.length > 0, selection.location < textView.attributedString().length {
            attrs = textView.attributedString().attributes(at: selection.location, effectiveRange: nil)
        } else { attrs = textView.typingAttributes }
        let traits = NSFontManager.shared.traits(of: attrs[.font] as? NSFont ?? .systemFont(ofSize: 14))
        func set(_ button: ReferenceWritableKeyPath<ClipboardRichTextModel, Bool>, _ on: Bool) {
            if self[keyPath: button] != on { self[keyPath: button] = on }
        }
        set(\.bold, traits.contains(.boldFontMask))
        set(\.italic, traits.contains(.italicFontMask))
        set(\.underline, ((attrs[.underlineStyle] as? NSNumber)?.intValue ?? 0) != 0)
        set(\.strike, ((attrs[.strikethroughStyle] as? NSNumber)?.intValue ?? 0) != 0)
    }

    func toggle(_ formatting: Formatting) {
        guard let textView else { return }
        let selection = textView.selectedRange()
        let wasEnabled: Bool
        switch formatting {
        case .bold: wasEnabled = bold
        case .italic: wasEnabled = italic
        case .underline: wasEnabled = underline
        case .strike: wasEnabled = strike
        }
        func converted(_ attrs: [NSAttributedString.Key: Any]) -> [NSAttributedString.Key: Any] {
            var result = attrs
            switch formatting {
            case .bold, .italic:
                let trait: NSFontTraitMask = formatting == .bold ? .boldFontMask : .italicFontMask
                let font = attrs[.font] as? NSFont ?? .systemFont(ofSize: 14)
                result[.font] = wasEnabled ? NSFontManager.shared.convert(font, toNotHaveTrait: trait) : NSFontManager.shared.convert(font, toHaveTrait: trait)
            case .underline: result[.underlineStyle] = wasEnabled ? 0 : NSUnderlineStyle.single.rawValue
            case .strike: result[.strikethroughStyle] = wasEnabled ? 0 : NSUnderlineStyle.single.rawValue
            }
            return result
        }
        if selection.length == 0 {
            textView.typingAttributes = converted(textView.typingAttributes)
        } else {
            let previous = NSAttributedString(attributedString: textView.attributedString())
            let updated = NSMutableAttributedString(attributedString: previous)
            previous.enumerateAttributes(in: selection) { attrs, range, _ in
                updated.setAttributes(converted(attrs), range: range)
            }
            replace(updated, selection: selection)
            textView.undoManager?.setActionName("Format Text")
        }
        textView.window?.makeFirstResponder(textView)
        synchronizeFormatting()
    }

    private func replace(_ attributed: NSAttributedString, selection: NSRange) {
        guard let textView else { return }
        let before = NSAttributedString(attributedString: textView.attributedString())
        let priorSelection = textView.selectedRange()
        textView.undoManager?.registerUndo(withTarget: self) { model in
            model.replace(before, selection: priorSelection)
        }
        textView.textStorage?.setAttributedString(attributed)
        textView.setSelectedRange(selection)
        textView.didChangeText()
        synchronize()
    }
}

@MainActor
private struct ClipboardRichTextEditor: View {
    @ObservedObject var model: ClipboardRichTextModel
    let request: ClipboardEditorRequest
    let store: ClipboardStore
    let dismiss: () -> Void
    @State private var discardRequested = false
    @State private var error: String?

    private var saveTitle: String { if case .newText = request.operation { return "Create" }; return "Save" }
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: AOMSpace.x1) {
                Button("Cancel") { cancel() }
                    .buttonStyle(AOMSoftButtonStyle())
                    .controlSize(.small)
                    .keyboardShortcut(.cancelAction).help("Cancel (Esc)")
                Spacer(minLength: AOMSpace.x2)
                formatButton("bold", title: "Bold (⌘B)", active: model.bold, formatting: .bold)
                formatButton("italic", title: "Italic (⌘I)", active: model.italic, formatting: .italic)
                formatButton("underline", title: "Underline (⌘U)", active: model.underline, formatting: .underline)
                formatButton("strikethrough", title: "Strikethrough (⇧⌘X)", active: model.strike, formatting: .strike)
                if #available(macOS 15.2, *) {
                    Button { model.showWritingTools() } label: {
                        Image(systemName: "pencil.and.outline").font(AOMFont.callout)
                            .frame(width: AOMIcon.hitArea, height: AOMIcon.hitArea)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(AOMRowButtonStyle(radius: AOMRadius.control))
                    .help("Writing Tools (⇧⌘E)").accessibilityLabel("Writing Tools")
                    .keyboardShortcut("e", modifiers: [.command, .shift])
                }
                Spacer(minLength: AOMSpace.x2)
                Button(saveTitle) { save() }
                    .aomPrimaryButton()
                    .controlSize(.small)
                    .disabled(!model.canSave).keyboardShortcut("s", modifiers: .command)
                    .help("\(saveTitle) (⌘S)")
            }.padding(.horizontal, AOMSpace.x3).frame(height: AOMSize.rowStandard + AOMSpace.x1)
            ClipboardAttributedTextView(model: model)
                .clipShape(RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous))
                .padding(.horizontal, AOMSpace.x1).padding(.top, AOMSpace.x0_5)
            HStack {
                Text(error ?? model.summary).font(AOMFont.caption)
                    .foregroundStyle(error == nil ? AOMColor.textGuide : AOMColor.dangerText)
                Spacer(minLength: 0)
            }.padding(.horizontal, AOMSpace.x3).frame(height: AOMSize.rowStandard)
        }
        .background(AOMColor.canvas)
        .clipShape(RoundedRectangle(cornerRadius: AOMRadius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: AOMRadius.card, style: .continuous).strokeBorder(AOMColor.hairline, lineWidth: 0.5))
        .alert("Discard changes?", isPresented: $discardRequested) {
            Button("Keep Editing", role: .cancel) { model.textView?.window?.makeFirstResponder(model.textView) }
            Button("Discard", role: .destructive) { dismiss() }
        } message: { Text("Your changes to this clipboard item have not been saved.") }
    }
    private func formatButton(_ symbol: String, title: String, active: Bool, formatting: ClipboardRichTextModel.Formatting) -> some View {
        Button { model.toggle(formatting) } label: {
            Image(systemName: symbol).font(AOMFont.callout.weight(active ? .semibold : .regular))
                .foregroundStyle(active ? AOMColor.accent : AOMColor.text)
                .frame(width: AOMIcon.hitArea, height: AOMIcon.hitArea)
                .background(active ? AOMColor.accent.opacity(0.13) : .clear,
                            in: RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).help(title).accessibilityLabel(title).accessibilityAddTraits(.aomSelected(active))
    }
    private func cancel() {
        if model.hasChanges { discardRequested = true } else { dismiss() }
    }
    private func save() {
        // 9.3.1: ⌘S without a change keeps the clip as it was copied. Written
        // again it lost the forms the editor doesn't have, such as its HTML.
        if case .editEntry = request.operation, !model.hasChanges { return dismiss() }
        do {
            let value = model.value, text = value.string
            guard text.contains(where: { !$0.isWhitespace }) else { return }
            let rtf = try value.data(from: NSRange(location: 0, length: value.length),
                                     documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
            guard rtf.count + text.utf8.count <= ClipboardStore.maximumEntryBytes else {
                error = "Text exceeds the item size limit"; return
            }
            switch request.operation {
            case .newText:
                guard store.createTextItem(text, rtfData: rtf) != nil else {
                    error = store.lastError ?? "Could not create this clipboard item."; return
                }
            case .editEntry(let id):
                guard store.entries.contains(where: { $0.id == id }) else {
                    error = "This clipboard item is no longer available."; return
                }
                store.editText(entryID: id, text: text, rtfData: rtf)
            default: return
            }
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}

@MainActor
private struct ClipboardAttributedTextView: NSViewRepresentable {
    let model: ClipboardRichTextModel
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        // 7.56: a long text shows where it is while scrolling (it had no
        // scroller at all), and keeps the system's with "Always".
        scroll.hasVerticalScroller = true
        AOMScrollBars.apply(to: scroll)
        scroll.borderType = .noBorder
        scroll.drawsBackground = true
        scroll.backgroundColor = .textBackgroundColor
        let text = EditorTextView(frame: .zero)
        text.model = model
        text.isRichText = true
        text.importsGraphics = false
        text.allowsUndo = true
        // Apple Intelligence Writing Tools (rewrite, proofread, summarize) work
        // inline in the editor, as in Paste 7's text editor.
        if #available(macOS 15.0, *) { text.writingToolsBehavior = .complete }
        text.isVerticallyResizable = true
        text.isHorizontallyResizable = false
        text.autoresizingMask = [.width]
        text.minSize = .zero
        text.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        text.textContainer?.widthTracksTextView = true
        text.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        text.textContainerInset = NSSize(width: 9, height: 10)
        // The clip is a document with black text (it pastes that way), so it
        // sits on a white page in light and dark mode alike; a dark text
        // background made the black text unreadable in Dark Mode.
        text.drawsBackground = true
        text.backgroundColor = .white
        text.textColor = .black
        text.insertionPointColor = .black
        text.font = .systemFont(ofSize: 14)
        text.textStorage?.setAttributedString(model.value)
        text.typingAttributes = [.font: NSFont.systemFont(ofSize: 14), .foregroundColor: NSColor.black]
        text.delegate = model
        model.textView = text
        scroll.documentView = text
        DispatchQueue.main.async {
            text.window?.makeFirstResponder(text)
            text.setSelectedRange(NSRange(location: text.string.utf16.count, length: 0))
        }
        return scroll
    }
    func updateNSView(_ nsView: NSScrollView, context: Context) {}

    final class EditorTextView: NSTextView {
        weak var model: ClipboardRichTextModel?
        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
            let formatting: ClipboardRichTextModel.Formatting?
            switch (event.keyCode, modifiers) {
            case (11, .command): formatting = .bold
            case (34, .command): formatting = .italic
            case (32, .command): formatting = .underline
            case (7, [.command, .shift]): formatting = .strike
            default: formatting = nil
            }
            if let formatting { model?.toggle(formatting); return true }
            return super.performKeyEquivalent(with: event)
        }
    }
}

@MainActor
struct ClipboardReadOnlyTextPreview: NSViewRepresentable {
    let entry: ClipboardEntry
    var prepared: NSAttributedString? = nil
    final class Coordinator {
        var version: UUID?
        var isPrepared = false
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        // 7.56: a long text shows where it is while scrolling (it had no
        // scroller at all), and keeps the system's with "Always".
        scroll.hasVerticalScroller = true
        AOMScrollBars.apply(to: scroll)
        scroll.borderType = .noBorder
        scroll.drawsBackground = true
        scroll.backgroundColor = .textBackgroundColor
        let text = NSTextView(frame: .zero)
        text.isEditable = false
        text.isSelectable = true
        text.isRichText = true
        text.isVerticallyResizable = true
        text.isHorizontallyResizable = false
        text.autoresizingMask = [.width]
        text.textContainer?.widthTracksTextView = true
        text.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        text.textContainerInset = NSSize(width: 9, height: 10)
        // Plain clips preview as black text, so the page stays white (Dark Mode).
        text.backgroundColor = .white
        text.textColor = .black
        text.font = .systemFont(ofSize: 14)
        scroll.documentView = text
        updateNSView(scroll, context: context)
        return scroll
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let text = scroll.documentView as? NSTextView else { return }
        guard context.coordinator.version != entry.contentVersion || context.coordinator.isPrepared != (prepared != nil) else { return }
        context.coordinator.version = entry.contentVersion
        context.coordinator.isPrepared = prepared != nil
        // Full text and RTF are prepared by ClipboardPreviewCache's worker.
        // Until then, display a bounded plain preview without parsing rich data.
        let attributed = prepared ?? NSAttributedString(string: entry.previewText, attributes: [
            .font: NSFont.systemFont(ofSize: 14), .foregroundColor: NSColor.black
        ])
        text.textStorage?.setAttributedString(attributed)
    }
}
