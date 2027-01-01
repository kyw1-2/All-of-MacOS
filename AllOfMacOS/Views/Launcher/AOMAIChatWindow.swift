import AOMCore
import AppKit
import SwiftUI

/// 7.0: AI Chat, Raycast's chat window — the launcher's conversation in a
/// window of its own (⌘J on Ask AI with a native model), with earlier chats
/// in the sidebar, the model menu in the toolbar and a composer that keeps
/// what you typed while the answer streams.
@MainActor
final class AOMAIChatWindowController: NSObject, NSWindowDelegate {
    static let shared = AOMAIChatWindowController()
    private var window: NSWindow?
    var isOpen: Bool { window != nil }

    func show() {
        if let window {
            AOMOverlayActivation.present(window)
            return
        }
        let hosting = NSHostingController(rootView: AOMAIChatWindowView(chat: .shared, history: .shared))
        let window = NSWindow(contentViewController: hosting)
        window.title = "AI Chat"
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.setContentSize(NSSize(width: 860, height: 620))
        window.minSize = NSSize(width: 560, height: 420)
        window.isReleasedWhenClosed = false
        // 9.3.1: centred only the first time; it forgot its place at each opening.
        if !window.setFrameUsingName("AOMAIChatWindow") { window.center() }
        window.setFrameAutosaveName("AOMAIChatWindow")
        window.delegate = self
        self.window = window
        AOMOverlayActivation.present(window)
    }

    func windowWillClose(_ notification: Notification) {
        guard let closing = window else { return }
        window = nil
        // 9.3.1: the chat's views go with the window even if AppKit keeps the
        // closed one a moment longer (as `AOMToolWindows` does).
        closing.setFrameAutosaveName("")
        DispatchQueue.main.async { closing.contentViewController = nil }
    }
}

struct AOMAIChatWindowView: View {
    let chat: PaletteAIChat
    let history: AOMAIChatHistory
    @FocusState private var composerFocused: Bool

    // 9.2 (re-review 05-15): each part follows only what it shows. The list of
    // chats was made again for every letter typed and every word of an answer.
    var body: some View {
        NavigationSplitView {
            AOMAIChatList(chat: chat, history: history) { composerFocused = true }
                .navigationSplitViewColumnWidth(min: 190, ideal: 230, max: 320)
        } detail: {
            VStack(spacing: 0) {
                AOMAIChatConversation(chat: chat)
                AOMAIChatComposer(chat: chat, focused: $composerFocused)
            }
            .background(AOMColor.canvas)
        }
        .onAppear { composerFocused = true }
    }
}

/// The earlier chats, and New Chat.
private struct AOMAIChatList: View {
    let chat: PaletteAIChat
    @ObservedObject var history: AOMAIChatHistory
    let compose: () -> Void
    @State private var current: UUID?

    var body: some View {
        List(selection: Binding<UUID?>(get: { current }, set: { id in
            if let id, id != chat.chatID, let record = history.records.first(where: { $0.id == id }) { chat.load(record) }
        })) {
            // 7.3: a chats.json that couldn't be read is kept, never replaced.
            if let problem = history.problem {
                AOMNotice(problem.blocksSaving ? .error : .warning, problem.title, detail: problem.detail) {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([problem.file]) }
                }
            }
            Section {
                ForEach(history.records) { record in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(record.title).lineLimit(1).help(record.title)
                        Text(record.date.aomStamp)
                            .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                    }
                    .tag(record.id)
                    .aomRowPlate(current == record.id, tint: .indigo)
                    .contextMenu {
                        Button("Delete Chat…", role: .destructive) { delete(record) }
                    }
                }
            } header: {
                Text("Chats")
            } footer: {
                if history.records.count >= AOMAIChatHistory.limit - 5 {
                    Text("The newest \(AOMAIChatHistory.limit) chats are kept.")
                        .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                }
            }
        }
        .listStyle(.sidebar)
        .aomSoftSelection()
        .onReceive(chat.$chatID) { current = $0 }
        .toolbar {
            ToolbarItem {
                Button { chat.newChat(); compose() } label: { Image(systemName: "square.and.pencil") }
                    .help("New Chat (⌘N)")
                    .accessibilityLabel("New Chat")
                    .keyboardShortcut("n", modifiers: .command)
            }
        }
    }

    /// 9.3.1: a chat can't come back, so it is asked for. The one that is open
    /// ends with it: what was written in it afterwards was never kept.
    private func delete(_ record: AOMAIChatHistory.Record) {
        guard AOMDelete.ask(.forGood, "Delete “\(record.title)”?", "The conversation can’t be brought back.", button: "Delete Chat") else { return }
        history.delete(record.id)
        if chat.chatID == record.id { chat.newChat() }
    }
}

private struct AOMAIChatConversation: View {
    @ObservedObject var chat: PaletteAIChat

    var body: some View {
        Group {
            if chat.messages.isEmpty {
                VStack(spacing: 10) {
                    AOMAIProviderGlyph(provider: chat.model.provider, size: 44)
                    Text("Ask \(chat.model.title)").font(AOMFont.pageTitle)
                        .foregroundStyle(AOMCraftColor.ink)
                    Text("⌘↩ sends · ⌘N new chat · ⌘R asks again")
                        .font(AOMFont.callout).foregroundStyle(AOMCraftColor.inkSecondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                AOMAITranscriptView(chat: chat, fontSize: 14, horizontalPadding: 28)
            }
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) { AOMAIModelMenu(chat: chat, model: chat.model) }
            ToolbarItem(placement: .primaryAction) {
                Button { chat.regenerate() } label: { Image(systemName: "arrow.clockwise") }
                    .help("Ask Again (⌘R)")
                    .accessibilityLabel("Ask Again")
                    .keyboardShortcut("r", modifiers: .command)
                    .disabled(chat.isRunning || chat.messages.isEmpty)
            }
        }
        .navigationTitle(chat.title)
    }
}

/// What is typed stays while the answer streams.
private struct AOMAIChatComposer: View {
    let chat: PaletteAIChat
    let focused: FocusState<Bool>.Binding
    @State private var draft = ""
    @State private var isRunning = false

    var body: some View {
        HStack(alignment: .bottom, spacing: 10) {
            TextField("Ask a follow-up…", text: $draft, axis: .vertical)
                .textFieldStyle(.plain).focusEffectDisabled()
                .font(AOMFont.entry)
                .lineLimit(1...8)
                .focused(focused)
                .onSubmit(send)
            if isRunning {
                Button { chat.cancel() } label: {
                    Image(systemName: "stop.circle.fill").font(AOMFont.hero.weight(.regular))
                }
                .buttonStyle(LauncherChipPressStyle())
                .help("Stop (⌘.)")
                .accessibilityLabel("Stop")
                .keyboardShortcut(".", modifiers: .command)
            } else {
                Button(action: send) {
                    Image(systemName: "arrow.up.circle.fill").font(AOMFont.hero.weight(.regular))
                        .foregroundStyle(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? AOMColor.textSecondary : Color.accentColor)
                }
                .buttonStyle(LauncherChipPressStyle())
                .keyboardShortcut(.return, modifiers: .command)
                .help("Send (↩, ⌘↩)")
                .accessibilityLabel("Send")
            }
        }
        .padding(12)
        .aomCard(padding: 0)
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .onReceive(chat.$isRunning.removeDuplicates()) { isRunning = $0 }
    }

    private func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !chat.isRunning else { return }
        draft = ""
        chat.ask(text)
    }
}
