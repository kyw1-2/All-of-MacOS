import AOMCore
import AppKit
import SwiftUI

/// A page's search field as a toolbar item, in place of
/// `.searchable(placement: .toolbar)`: inside `aomPageToolbar` it exists only
/// while its page is selected, which `.searchable` cannot do without changing
/// the page's identity. Put it last among the page's items so it sits at the
/// trailing end, where the system field sat.
struct AOMToolbarSearchItem: ToolbarContent {
    @Binding var text: String
    let prompt: String
    /// Setting it to true focuses the field, which sets it back to false.
    var focusRequest: Binding<Bool>?

    init(text: Binding<String>, prompt: String, focusRequest: Binding<Bool>? = nil) {
        self._text = text
        self.prompt = prompt
        self.focusRequest = focusRequest
    }

    var body: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            AOMToolbarSearchField(text: $text, prompt: prompt, focusRequest: focusRequest)
        }
    }
}

/// The same field inside a page, as a soft capsule with the accent round it
/// while it has the keyboard: a page has one search, and a capsule says which.
struct AOMPageSearchField: View {
    @Binding var text: String
    let prompt: String
    var focusRequest: Binding<Bool>?
    @State private var focused = false
    @ObservedObject private var focusVisibility = AOMFocusVisibility.shared
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        AOMToolbarSearchField(text: $text, prompt: prompt, focusRequest: focusRequest, bezel: false, focusChanged: { focused = $0 })
            .padding(.horizontal, AOMSpace.x2)
            .frame(height: AOMButtonMetrics.height(.regular))
            .background(AOMColor.controlFill(scheme), in: Capsule())
            .overlay { if focused { Capsule().aomInnerLine(focusVisibility.keyboardDriven ? AOMColor.focusRing : AOMColor.strongLine.opacity(0.6), width: focusVisibility.keyboardDriven ? 1.5 : 1) } }
    }
}

/// 9.16: a list's own search, in the same capsule. It dresses a `TextField`,
/// so that Return, the arrows and the field's focus stay the list's.
private struct AOMSearchBox: ViewModifier {
    @Binding var text: String
    @FocusState private var focused: Bool
    @ObservedObject private var focusVisibility = AOMFocusVisibility.shared
    @Environment(\.colorScheme) private var scheme
    @Environment(\.controlSize) private var controlSize

    func body(content: Content) -> some View {
        HStack(spacing: AOMSpace.x1) {
            Image(systemName: "magnifyingglass").foregroundStyle(AOMColor.textSecondary).accessibilityHidden(true)
            content
                .textFieldStyle(.plain).focusEffectDisabled()
                .font(AOMFont.body)
                .focused($focused)
            if !text.isEmpty {
                AOMIconButton("xmark.circle.fill", label: "Clear search") { text = ""; focused = true }
            }
        }
        .padding(.leading, AOMSpace.x3)
        .padding(.trailing, text.isEmpty ? AOMSpace.x3 : AOMSpace.x1)
        .frame(height: AOMButtonMetrics.height(controlSize))
        .background(AOMColor.controlFill(scheme), in: Capsule())
        .overlay { if focused { Capsule().aomInnerLine(focusVisibility.keyboardDriven ? AOMColor.focusRing : AOMColor.strongLine.opacity(0.6), width: focusVisibility.keyboardDriven ? 1.5 : 1) } }
        .contentShape(Capsule())
        .simultaneousGesture(TapGesture().onEnded { focused = true })
    }
}

extension View {
    /// Put it on the `TextField` after its own `onSubmit`, `onKeyPress` and `focused`.
    func aomSearchBox(_ text: Binding<String>) -> some View { modifier(AOMSearchBox(text: text)) }
}

/// `NSSearchField` with the system search field's behaviour: it filters as
/// you type, Edit › Find… (⌘F) focuses it through `focusRequest`, and
/// Escape clears it and gives up focus.
struct AOMToolbarSearchField: NSViewRepresentable {
    @Binding var text: String
    let prompt: String
    var focusRequest: Binding<Bool>?
    /// The system's own box; off where the page draws the field's shape.
    var bezel = true
    var focusChanged: ((Bool) -> Void)?

    static let widthRange: ClosedRange<CGFloat> = 160...320
    static let idealWidth: CGFloat = 240

    /// Isolated previews (`--aom-preview-search`): the field on screen takes
    /// the posted text as if it had been typed.
    static let previewSearch = Notification.Name("AOMPreviewToolbarSearch")

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> Field {
        let field = Field(frame: .zero)
        field.placeholderString = prompt
        field.sendsSearchStringImmediately = true
        field.sendsWholeSearchString = false
        field.stringValue = text
        field.delegate = context.coordinator
        field.target = context.coordinator
        field.action = #selector(Coordinator.searchChanged(_:))
        field.coordinator = context.coordinator
        if !bezel {
            field.isBezeled = false
            field.isBordered = false
            field.drawsBackground = false
            field.focusRingType = .none
        }
        return field
    }

    func updateNSView(_ field: Field, context: Context) {
        context.coordinator.parent = self
        if field.placeholderString != prompt { field.placeholderString = prompt }
        if field.stringValue != text { field.stringValue = text }
        field.updateFocusRequest(focusRequest)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: Field, context: Context) -> CGSize? {
        let width = proposal.width.map { min(max($0, Self.widthRange.lowerBound), Self.widthRange.upperBound) }
            ?? Self.idealWidth
        return CGSize(width: width, height: nsView.intrinsicContentSize.height)
    }

    static func dismantleNSView(_ field: Field, coordinator: Coordinator) {
        field.cancelFocusRequest()
        field.coordinator = nil
    }

    @MainActor
    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var parent: AOMToolbarSearchField

        init(_ parent: AOMToolbarSearchField) { self.parent = parent }

        func set(_ value: String) {
            if parent.text != value { parent.text = value }
        }

        @objc func searchChanged(_ sender: NSSearchField) { set(sender.stringValue) }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSSearchField else { return }
            set(field.stringValue)
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard selector == #selector(NSResponder.cancelOperation(_:)) else { return false }
            control.stringValue = ""
            set("")
            control.window?.makeFirstResponder(nil)
            return true
        }
    }

    final class Field: NSSearchField {
        weak var coordinator: Coordinator?
        private var previewObserver: NSObjectProtocol?
        private let deferredFocus = AOMDeferredWindowFocus()
        private var hadWindow = false

        func focus() {
            guard let window, isEnabled, !isHiddenOrHasHiddenAncestor, currentEditor() == nil else { return }
            window.makeFirstResponder(self)
        }

        func updateFocusRequest(_ request: Binding<Bool>?) {
            guard let request, request.wrappedValue, let window else { deferredFocus.cancel(); return }
            // A detached field must not replay its old request in a new window.
            deferredFocus.schedule(in: window) { [weak self, weak window] in
                guard let self, let window, self.window === window,
                      let liveRequest = self.coordinator?.parent.focusRequest, liveRequest.wrappedValue else { return }
                self.focus()
                liveRequest.wrappedValue = false
            }
        }

        func cancelFocusRequest() { deferredFocus.cancel() }

        override func becomeFirstResponder() -> Bool {
            let became = super.becomeFirstResponder()
            if became { tellFocus(true) }
            return became
        }

        override func textDidEndEditing(_ notification: Notification) {
            super.textDidEndEditing(notification)
            tellFocus(false)
        }

        /// Next turn: AppKit can move the focus while SwiftUI updates.
        private func tellFocus(_ focused: Bool) {
            guard let changed = coordinator?.parent.focusChanged else { return }
            DispatchQueue.main.async { changed(focused) }
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if window !== newWindow { cancelFocusRequest() }
            super.viewWillMove(toWindow: newWindow)
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stopListening()
            if window != nil {
                startListening()
                if !hadWindow { updateFocusRequest(coordinator?.parent.focusRequest) }
                hadWindow = true
            }
        }

        /// 7.40.2: ⌘F is Edit › Find… (`AOMPageCommands`), which the page
        /// routes to `focusRequest`; the hidden key monitor that took ⌘F
        /// on four pages while the menu said otherwise is gone.
        private func startListening() {
            if AOMUIPreview.isActive {
                previewObserver = NotificationCenter.default.addObserver(
                    forName: AOMToolbarSearchField.previewSearch, object: nil, queue: .main) { [weak self] note in
                    guard let text = note.object as? String else { return }
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        self.stringValue = text
                        self.coordinator?.set(text)
                    }
                }
            }
        }

        private func stopListening() {
            if let previewObserver { NotificationCenter.default.removeObserver(previewObserver) }
            previewObserver = nil
        }

        deinit {
            if let previewObserver { NotificationCenter.default.removeObserver(previewObserver) }
        }
    }
}

/// The magnifier at the head of the clipboard's and the captures' strips: a
/// capsule that says Search and its key until the field beside it is open.
struct AOMStripSearchButton: View {
    let title: String
    let isOpen: Bool
    let isFocused: Bool
    let action: () -> Void

    init(_ title: String, isOpen: Bool, isFocused: Bool, action: @escaping () -> Void) {
        self.title = title
        self.isOpen = isOpen
        self.isFocused = isFocused
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: AOMSpace.x2) {
                Image(systemName: "magnifyingglass").font(AOMFont.body.weight(.medium))
                if !isOpen {
                    Text("Search").font(AOMFont.body)
                    AOMKeycap(text: "⌘F")
                }
            }
            .foregroundStyle(isFocused ? AOMColor.text : AOMColor.textGuide)
            .padding(.horizontal, isOpen ? AOMSpace.x1 : AOMSpace.x3)
            .frame(height: AOMSize.rowStandard)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help("\(title) (⌘F)")
        .accessibilityLabel(title)
    }
}
