import AOMCore
import AppKit
import SwiftUI

/// 7.23 (DeepSeek design reference 2026-11-25 §2.1, Things Quick Entry): a
/// small field over any app for what just came to mind. ⌃⌥N (Settings ›
/// Shortcuts) opens it without activating AOM; ⌘↩ saves and keeps the panel
/// open with an empty field for the next one; esc closes it and the app
/// underneath keeps its focus. A sentence with a time ("내일 3시 회의")
/// previews as an event or a reminder.
@MainActor
final class QuickEntryController: ObservableObject {
    typealias Destination = QuickEntryStore.Destination
    typealias Writer = @MainActor (String, Destination) async -> QuickEntryStore.Outcome

    static let shared = QuickEntryController(
        destination: QuickEntryStore.shared.lastDestination,
        remember: { QuickEntryStore.shared.lastDestination = $0 },
        write: { await QuickEntryStore.shared.save($0, to: $1) }
    )

    @Published var text = "" {
        didSet { if text != oldValue { draft &+= 1; invalidateDraft() } }
    }
    @Published var destination: Destination {
        didSet {
            guard destination != oldValue else { return }
            draft &+= 1
            invalidateDraft()
            remember(destination)
        }
    }
    @Published private(set) var outcome: QuickEntryStore.Outcome?
    @Published private(set) var saving = false
    private let remember: @MainActor (Destination) -> Void
    private let write: Writer
    private var revision: UInt64 = 0
    /// Changes with what is written and where it goes, not with the panel.
    private var draft: UInt64 = 0
    private var panel: SnippetCaretPanel?
    private var keyMonitor: Any?

    static let size = CGSize(width: 520, height: 132)

    init(destination: Destination, remember: @escaping @MainActor (Destination) -> Void, write: @escaping Writer) {
        self._destination = Published(initialValue: destination)
        self.remember = remember
        self.write = write
    }

    var isVisible: Bool { panel?.isVisible == true }

    private var composing: Bool {
        (panel?.firstResponder as? NSTextView)?.hasMarkedText() == true
    }

    enum KeyAction { case save, close }
    static func action(keyCode: UInt16, modifiers: NSEvent.ModifierFlags, composing: Bool) -> KeyAction? {
        guard !composing else { return nil }
        let chord = modifiers.intersection([.command, .option, .control, .shift])
        if keyCode == 53, chord.isEmpty { return .close }
        if (keyCode == 36 || keyCode == 76), chord == .command { return .save }
        return nil
    }

    func toggle() { isVisible ? close() : show() }

    func show() {
        if let panel { panel.orderFrontRegardless(); panel.makeKey(); return }
        let panel = SnippetCaretPanel.make(contentRect: CGRect(origin: .zero, size: Self.size))
        panel.contentView = NSHostingView(rootView: QuickEntryView(controller: self))
        let screen = NSScreen.underPointer
        let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1_440, height: 900)
        // Upper third, centred (Things and Spotlight sit there).
        panel.setFrameOrigin(CGPoint(x: visible.midX - Self.size.width / 2, y: visible.minY + visible.height * 0.66))
        self.panel = panel
        outcome = nil
        panel.orderFrontRegardless()
        panel.makeKey()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let panel = self.panel, event.window === panel,
                  panel.attachedSheet == nil, NSApp.modalWindow == nil,
                  let action = Self.action(keyCode: event.keyCode, modifiers: event.modifierFlags,
                                           composing: self.composing) else { return event }
            if !event.isARepeat {
                switch action {
                case .close: self.close()
                case .save: self.save()
                }
            }
            return nil
        }
    }

    func close() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        panel?.orderOut(nil)
        panel = nil
        invalidateDraft()
    }

    /// The same text can belong to a later edit or a reopened panel.
    private func invalidateDraft() {
        revision &+= 1
        if outcome != nil { outcome = nil }
    }

    /// What the field would become, for the preview line.
    var sentence: QuickEntrySentence? { QuickEntryParser.parse(text) }

    /// Only one write may be in flight. Freeze both arguments before the
    /// task starts, and never apply its receipt to a later draft or session.
    @discardableResult
    func save() -> Task<Void, Never>? {
        guard !saving, !composing else { return nil }
        let entry = text, target = destination, ticket = revision, written = draft
        saving = true
        outcome = nil
        return Task { @MainActor in
            let result = await write(entry, target)
            saving = false
            guard ticket == revision else {
                if written == draft, !composing { settleClosed(result) }
                return
            }
            guard !composing else { return }
            if case .saved = result { text = "" }
            outcome = result
        }
    }

    /// ⌘↩ and then esc, sooner than the calendar answered (9.3.1). What was
    /// saved came back at the next opening as if it had not been, ready to be
    /// saved twice; what failed was never said. A later session still gets no
    /// receipt of an earlier one.
    private func settleClosed(_ result: QuickEntryStore.Outcome) {
        switch result {
        case .saved: text = ""
        case .failed(let title, let why, _):
            guard !isVisible else { return }
            GestureHUD.shared.show(title: title, detail: why, icon: "square.and.pencil", kind: .failure)
        }
    }

    static func opensPrivacy(_ fix: String, destination: Destination) -> Bool {
        destination != .note && fix.hasPrefix("Allow it in System Settings")
    }
}

struct QuickEntryView: View {
    @ObservedObject var controller: QuickEntryController
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            HStack(spacing: AOMSpace.x2) {
                AOMSegmented("Save to", selection: $controller.destination) {
                    ForEach(QuickEntryStore.Destination.allCases) { Label($0.title, systemImage: $0.symbol).tag($0) }
                }
                .labelsHidden()
                .controlSize(.small)
                .fixedSize()
                Spacer(minLength: 0)
                Text(controller.saving ? "Saving… · esc Close" : "⌘↩ Save · esc Close")
                    .aomText(AOMFont.caption, AOMColor.textGuide)
            }
            // 9.3.1: the examples are how to use it, so they are as dark as a
            // guide and not the system's faint placeholder.
            TextField("", text: $controller.text, prompt: Text(placeholder).foregroundStyle(AOMColor.textGuide), axis: .vertical)
                .textFieldStyle(.plain).focusEffectDisabled()
                .font(AOMFont.entry)
                .lineLimit(1...3)
                .focused($focused)
                .accessibilityLabel("Quick Entry")
            statusLine
        }
        .padding(AOMSpace.x4)
        .frame(width: QuickEntryController.size.width, alignment: .topLeading)
        .frame(minHeight: QuickEntryController.size.height, alignment: .topLeading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: AOMRadius.panel, style: .continuous))
        .onAppear { focused = true }
    }

    private var placeholder: String {
        switch controller.destination {
        case .note: "A note kept in Clipboard history…"
        case .reminder: "Remind me to… (내일 9시 약 먹기)"
        case .event: "Event and when (금요일 3시 회의, lunch tomorrow 12pm)"
        }
    }

    @ViewBuilder private var statusLine: some View {
        if let outcome = controller.outcome {
            switch outcome {
            case .saved(let text):
                Label(text, systemImage: "checkmark.circle.fill")
                    .font(AOMFont.callout).foregroundStyle(AOMColor.successText)
            case .failed(let title, let why, let fix):
                VStack(alignment: .leading, spacing: 2) {
                    Label(title, systemImage: "exclamationmark.triangle.fill")
                        .font(AOMFont.callout.weight(.semibold)).foregroundStyle(AOMColor.warningText)
                    Text(why).font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                    if let fix {
                        if QuickEntryController.opensPrivacy(fix, destination: controller.destination) {
                            Button(fix) { QuickEntryStore.openPrivacy(for: controller.destination) }
                                .buttonStyle(AOMSoftButtonStyle()).controlSize(.small)
                        } else {
                            Text(fix).font(AOMFont.caption)
                        }
                    }
                }
            }
        } else if controller.destination != .note, let sentence = controller.sentence {
            Label("\(sentence.title) · \(QuickEntryParser.describe(sentence))", systemImage: controller.destination.symbol)
                .font(AOMFont.callout).foregroundStyle(AOMColor.textGuide)
                .lineLimit(1)
        } else if controller.destination == .event, !controller.text.isEmpty {
            Text("Add a day or a time to make it an event")
                .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
        }
    }
}
