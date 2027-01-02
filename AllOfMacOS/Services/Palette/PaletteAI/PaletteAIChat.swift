import AOMCore
import AppKit
import Combine

/// The launcher's conversation (7.0). Shared, so closing and reopening the
/// launcher keeps it; after ten quiet minutes a question starts a new one
/// (Raycast's auto-new chat). Answers come from the chosen model: a native
/// provider streams over HTTP (or on-device), an agent through its CLI —
/// Claude Code in one warm session that stays up between questions, so
/// only the first question pays for its start-up.
@MainActor
final class PaletteAIChat: ObservableObject {
    static let shared = PaletteAIChat()

    struct Message: Identifiable, Equatable {
        enum Role: Equatable { case user, assistant, error }
        let id = UUID()
        let role: Role
        var text: String
        /// The model that answered ("Claude Opus 5.5").
        var model: String? = nil
        /// Whose mark it shows; the one chosen now may be another's.
        var provider: AOMAIProvider? = nil
        /// Why an answer stopped early.
        var notice: String? = nil
        /// Reasoning before the first word.
        var thinking = false
        /// 7.3: a question's records ("LLM Wiki, ~/Projects") and the
        /// clipboard text it carries; an answer's receipt.
        var scopeSummary: String? = nil
        /// The records this question was allowed (Ask Again uses the same).
        var scope: AOMAIRecordScope? = nil
        /// 7.4: @clip, @window, @screen text, read when it was sent.
        var attachments: [AOMAIAttachment] = []
        var receipt: AOMAIReceipt? = nil

        /// What goes to the model: the question and its attachments.
        var sentText: String { text + attachments.map(\.sent).joined() }
    }

    @Published private(set) var messages: [Message] = []
    @Published private(set) var isRunning = false
    /// 7.0: provider and model, persisted. Switching keeps the conversation.
    @Published var model: AOMAIModelRef {
        didSet {
            guard oldValue != model else { return }
            AOMAIConfig.selectedModel = model
            if oldValue.provider != model.provider || oldValue.provider.isAgent {
                // 9.3.1: an answer under way ends with its session. It stayed
                // "still answering", and no question could be asked until Stop.
                if agentSession.isBusy { cancel() }
                agentSession.stop()
            }
            // 7.3 (Codex 7.2.3 report): a conversation doesn't follow the
            // person to another provider unasked. Turns before the switch
            // stay on this Mac until "Include Earlier Turns".
            if oldValue.provider != model.provider, messages.contains(where: { $0.role == .user }) {
                historyStart = messages.count
            }
        }
    }
    @Published private(set) var chatID = UUID()
    /// 7.3: turns before this index aren't sent (a switch to another provider).
    @Published private(set) var historyStart = 0
    /// 7.3: records chosen for the next question (the Records screen); they
    /// go with that question only.
    @Published var pendingScope = AOMAIRecordScope.none
    /// The last question's records (⌘⇧M uses them again).
    @Published private(set) var lastScope = AOMAIRecordScope.none
    /// Folders chosen for @files before, offered again.
    @Published var recentFolders: [String] = UserDefaults.standard.stringArray(forKey: "AOMAIRecentFolders") ?? [] {
        didSet { UserDefaults.standard.set(Array(recentFolders.prefix(8)), forKey: "AOMAIRecentFolders") }
    }

    /// Earlier turns held back since the switch to this provider.
    var heldTurns: Int { messages.prefix(historyStart).filter { $0.role != .error && !$0.text.isEmpty }.count }

    func includeEarlierTurns() { historyStart = 0 }

    func reuseLastScope() { pendingScope = pendingScope.union(lastScope) }

    func clearPendingScope() { pendingScope = .none }

    func toggle(_ source: AOMAIRecordSource) {
        if pendingScope.sources.contains(source) {
            pendingScope.sources.remove(source)
            if source == .files { pendingScope.folders = [] }
        } else {
            pendingScope.sources.insert(source)
        }
    }

    func addFolder(_ url: URL) {
        let path = url.standardizedFileURL.path
        pendingScope.sources.insert(.files)
        if !pendingScope.folders.contains(path) { pendingScope.folders.append(path) }
        recentFolders.removeAll { $0 == path }
        recentFolders.insert(path, at: 0)
    }

    /// Where the current model sends a question.
    var egress: AOMAIEgress { model.provider.egress(model: model.model, baseURL: AOMAIConfig.baseURL(for: model.provider)) }

    /// 6.9 API kept for the agent paths and the tests.
    var provider: PaletteAIProvider { model.provider == .codex ? .codex : model.provider == .deepSeekHarness ? .dsh : .claude }
    var agent: PaletteAIProvider? {
        switch model.provider {
        case .claudeCode: return .claude
        case .codex: return .codex
        case .deepSeekHarness: return .dsh
        default: return nil
        }
    }

    private var sessions: [PaletteAIProvider: String] = [:]
    private var process: Process?
    private var task: Task<Void, Never>?
    private let agentSession = PaletteAgentSession()
    private var lastActivity = Date.distantPast
    /// What came between two screen updates: more of the answer, or
    /// (on-device) the whole of it so far.
    private var pending = ""
    private var whole: String?
    private var flushScheduled = false
    static let idleReset: TimeInterval = 600

    init() {
        model = AOMAIConfig.selectedModel
        agentSession.isInUse = { AOMLauncherController.shared.isVisible || AOMAIChatWindowController.shared.isOpen }
        agentSession.onEvents = { [weak self] events in self?.applyAgent(events, from: .claude) }
        agentSession.onExit = { [weak self] status, stderr in self?.finishAgent(status: status, stderr: stderr) }
    }

    var session: String? { sessions[provider] }
    /// The answer to the latest question, or nil while it has none — still
    /// running, stopped or failed. 7.53.6 (Astra 7.53.5 review): an earlier
    /// turn's answer used to stand in, so Return on a failed question pasted
    /// the answer to the one before it.
    var lastAnswer: String? { Self.latestTurnAnswer(messages) }
    /// Whether the latest question ended without an answer.
    var latestTurnFailed: Bool { !isRunning && lastAnswer == nil && messages.contains { $0.role == .user } }

    /// Pure: the latest question's own answer; never an earlier turn's.
    static func latestTurnAnswer(_ messages: [Message]) -> String? {
        guard let question = messages.lastIndex(where: { $0.role == .user }) else {
            return messages.last { $0.role == .assistant && !$0.text.isEmpty }?.text
        }
        let turn = messages[messages.index(after: question)...]
        guard !turn.contains(where: { $0.role == .error }) else { return nil }
        return turn.last { $0.role == .assistant && !$0.text.isEmpty }?.text
    }
    var lastQuestion: String? { messages.last { $0.role == .user }?.text }
    var title: String { messages.first { $0.role == .user }.map { String($0.text.prefix(60)) } ?? "New Chat" }

    func newChat() {
        cancel()
        AOMAIChatHistory.shared.save(self)
        messages = []
        sessions = [:]
        chatID = UUID()
        historyStart = 0
        // Records chosen for a question go with that chat's next question only.
        pendingScope = .none
        agentSession.stop()
    }

    /// Opens a saved conversation (AI Chat's sidebar).
    func load(_ record: AOMAIChatHistory.Record) {
        cancel()
        AOMAIChatHistory.shared.save(self)
        agentSession.stop()
        chatID = record.id
        messages = record.messages.map {
            Message(role: $0.role == "user" ? .user : .assistant, text: $0.text, model: $0.model,
                    provider: $0.provider.flatMap(AOMAIProvider.init(rawValue:)), receipt: $0.receipt)
        }
        sessions = [:]
        lastActivity = Date()
        if let ref = record.model.flatMap(AOMAIModelRef.init(key:)) { model = ref }
        // After the model: its didSet holds earlier turns back on a change of
        // provider, but a chat opened to continue it sends its own turns.
        historyStart = 0
        // 7.60 (line audit W15): records chosen in the chat that was open go
        // with that chat's next question, not this one's.
        pendingScope = .none
    }

    func cancel() {
        let answering = isRunning
        task?.cancel()
        task = nil
        if let process, process.isRunning { process.terminate() }
        process = nil
        turn += 1
        failure = nil
        if agentSession.isBusy { agentSession.stop() }
        flush()
        clearPassing()
        if isRunning, let last = messages.last, last.role == .assistant, last.text.isEmpty {
            messages.removeLast()
            messages.append(Message(role: .error, text: "Stopped."))
        }
        // Stopped while @window or @screen was being read: the question goes back unsent.
        if isRunning, let last = messages.last, last.role == .user, last.scopeSummary?.hasPrefix("Reading ") == true {
            messages.removeLast()
        }
        isRunning = false
        // What was written until now is kept (the end of the answer, which
        // saved it, no longer runs for one that was stopped).
        if answering { lastActivity = Date(); AOMAIChatHistory.shared.save(self) }
    }

    /// `quoting`: the words come from a selection or the clipboard. 9.6.2: an
    /// "@mac" or "@clip" in them is text, not a wish to send that too.
    func ask(_ prompt: String, quoting: Bool = false) {
        let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isRunning else { return }
        if Date().timeIntervalSince(lastActivity) > Self.idleReset, !messages.isEmpty {
            AOMAIChatHistory.shared.save(self)
            messages = []
            sessions = [:]
            chatID = UUID()
            historyStart = 0
            agentSession.stop()
        }
        lastActivity = Date()
        // 7.3: the question's @ mentions and the Records screen's choices
        // make its scope, fixed now; the choices go with this question only.
        let parsed: (question: String, scope: AOMAIRecordScope, unknown: [String]) = quoting ? (text, .none, [])
            : AOMAIRecordScope.parse(text, lastFolders: recentFolders.prefix(1).map { $0 })
        var scope = quoting ? .none : parsed.scope.union(pendingScope)
        if !quoting { pendingScope = .none }
        if !scope.isEmpty || scope.attachesAnything { lastScope = scope }
        let message = Message(role: .user, text: parsed.question.isEmpty ? text : parsed.question)
        let wanted = scope.attachments
        scope.sources.subtract(AOMAIRecordSource.attachments)
        var notes: [String] = []
        if scope.sources.contains(.files), scope.folders.isEmpty {
            scope.sources.remove(.files)
            notes.append("@files needs a folder: choose one in Records or write @~/path")
        }
        var clip: AOMAIAttachment?
        if wanted.contains(.clip) {
            switch AOMAIRecordScope.clipboardText() {
            case .success(let text): clip = .clipboard(text)
            case .failure(let error): notes.append(error.message)
            }
        }
        let screen = wanted.filter { $0 != .clip }
        guard !screen.isEmpty else {
            send(message, attachments: clip.map { [$0] } ?? [], scope: scope, notes: notes)
            return
        }
        // @window and @screen are read now, before the question goes, and
        // from the app the launcher opened over.
        isRunning = true
        var reading = message
        reading.scopeSummary = "Reading " + screen.map(\.title).joined(separator: ", ") + "…"
        messages.append(reading)
        let frontApp = AOMLauncherController.shared.frontApp ?? PaletteSession.previousApp()
        let asked = model, goes = egress
        task = Task { [weak self] in
            let clipboardAttachments = clip.map { [$0] } ?? []
            var attached = clipboardAttachments
            var notes = notes
            let reading = AOMScreenAttachmentSession()
            for source in screen {
                switch await AOMAIAttachment.capture(source, frontApp: frontApp, session: reading) {
                case .success(let attachment): attached.append(attachment)
                case .failure(let error): notes.append(error.message)
                }
            }
            guard let self, !Task.isCancelled, self.messages.last?.id == message.id else { return }
            self.messages.removeLast()
            self.isRunning = false
            // 9.6.2: what was read for one model isn't sent to another that was
            // chosen meanwhile.
            guard self.model == asked, self.egress == goes else {
                self.messages.append(message)
                self.messages.append(Message(role: .error, text: "Nothing was sent: the model changed while \(screen.map(\.title).joined(separator: " and ")) was read. Ask again to send it to \(self.model.title)."))
                return
            }
            if attached.count > clipboardAttachments.count, !reading.allowsRead {
                // A prior screen read must not leak into a later turn after a
                // lock/unlock or permission change during another attachment.
                attached = clipboardAttachments
                notes.append("Screen attachments were dropped because the screen session changed. Attach them again when ready.")
            }
            self.send(message, attachments: attached, scope: scope, notes: notes)
        }
    }

    private func send(_ question: Message, attachments: [AOMAIAttachment], scope: AOMAIRecordScope, notes: [String]) {
        var message = question
        message.attachments = attachments
        message.scope = scope
        let parts = (scope.summary == "Nothing" ? [] : [scope.summary]) + attachments.map(\.label)
        message.scopeSummary = parts.isEmpty ? nil : parts.joined(separator: ", ")
        messages.append(message)
        answer(scope: scope, note: notes.isEmpty ? nil : notes.joined(separator: " · "))
    }

    /// ⌘R: the last question again (the old answer is replaced).
    func regenerate() {
        guard !isRunning, messages.contains(where: { $0.role == .user }) else { return }
        while let last = messages.last, last.role != .user { messages.removeLast() }
        // An agent remembers the turn it answered; it gets the question as new.
        if agent != nil { agentSession.stop(); sessions = [:] }
        // 7.60 (line audit W20): a question asked before a switch to another
        // provider goes to the new one as its words only; its attachments and
        // records were allowed for where it went first.
        let question = messages.count - 1
        guard question < historyStart, !messages[question].attachments.isEmpty || messages[question].scope?.isEmpty == false else {
            answer(scope: messages[question].scope ?? .none, note: nil); return
        }
        messages[question].attachments = []
        messages[question].scope = nil
        messages[question].scopeSummary = nil
        answer(scope: .none, note: "Asked again without its attachments and records, which were for another provider")
    }

    /// The turns that may go with the question: from `historyStart` on.
    private var sendableEarlier: ArraySlice<Message> {
        let start = min(historyStart, max(0, messages.count - 2))
        return messages[start..<max(start, messages.count - 2)]
    }

    private func answer(scope asked: AOMAIRecordScope, note: String?) {
        guard let questionMessage = messages.last(where: { $0.role == .user }) else { return }
        let question = questionMessage.sentText
        let ref = model
        let egress = self.egress
        let scope = AOMAIRecordsMode.effective(asked, egress: egress, mode: .current, onDeviceReadsMac: AOMAIRecordsMode.onDeviceReadsMac)
        var receipt = AOMAIReceipt(destination: egress.label(ref.provider), leavesMac: egress.leavesMac, allowed: scope.summary,
                                   clipboardAttached: questionMessage.attachments.contains { $0.label == "Clipboard" },
                                   attached: questionMessage.attachments.isEmpty ? nil : questionMessage.attachments.map(\.label), note: note)
        if !scope.isEmpty, !ref.provider.takesRecordTools {
            receipt.note = [note, ref.provider.isAgent ? "\(ref.provider.title) reads with its own read-only access, not AOM's records" :
                                "\(ref.provider.title) can't read records; only attached text goes with it"].compactMap { $0 }.joined(separator: " · ")
            receipt.allowed = "Nothing"
        }
        if AOMAIRecordsMode.current == .never, !asked.isEmpty {
            receipt.note = [receipt.note, "Records are off in Settings › AI & Agents"].compactMap { $0 }.joined(separator: " · ")
        }
        messages.append(Message(role: .assistant, text: "", model: ref.title, provider: ref.provider, receipt: receipt))
        // Counted with the answer in place: everything before the question.
        messages[messages.count - 1].receipt?.earlierTurns = sendableEarlier.filter { $0.role != .error && !$0.text.isEmpty }.count
        isRunning = true
        if let agent {
            guard let executable = agent.executable else {
                replaceLast(with: Message(role: .error, text: "\(agent.title) isn't installed on this Mac (looked in \(agent.candidates.prefix(3).joined(separator: ", ")))."))
                isRunning = false
                return
            }
            if agent == .claude {
                // Without a session to resume (Ask Again, a chat opened from
                // history) the earlier turns go with the question.
                let sent = session == nil ? Self.withHistory(question, sendableEarlier) : question
                agentSession.start(executable: executable, model: ref.model, system: systemPrompt, resume: session)
                agentSession.send(sent)
            } else if agent == .dsh {
                // dsh keeps its own session; a new one gets the earlier turns.
                let session = sessions[.dsh]
                let sent = session == nil ? Self.withHistory(question, sendableEarlier) : question
                setPassing("Starting DeepSeek Harness…")
                // 7.27: kept as `task`, so Cancel stops it, and tied to this
                // chat: a cancelled start no longer runs its old question later.
                let ticket = chatID
                task = Task { [weak self] in
                    do {
                        let runtime = try await Task.detached(priority: .userInitiated) { try AOMDeepSeekHarness.prepareRuntime() }.value
                        guard let self, !Task.isCancelled, self.isRunning, self.chatID == ticket else { return }
                        self.run(runtime.executable.path, arguments: agent.arguments(prompt: sent, session: session, model: ref.model, harness: runtime),
                                 agent: .dsh, harness: runtime)
                    } catch {
                        guard let self, !Task.isCancelled, self.chatID == ticket else { return }
                        self.clearPassing()
                        self.replaceLast(with: Message(role: .error, text: (error as? LocalizedError)?.errorDescription ?? error.localizedDescription))
                        self.isRunning = false
                    }
                }
            } else {
                // Codex has no warm session here: earlier turns go with the question.
                let sent = Self.withHistory(question, sendableEarlier)
                run(executable, arguments: agent.arguments(prompt: sent, session: nil, model: ref.model), agent: .codex)
            }
            return
        }
        let turns = (Array(sendableEarlier) + [questionMessage]).compactMap { message -> AOMAITurn? in
            switch message.role {
            case .user: return AOMAITurn(role: .user, text: message.sentText)
            case .assistant: return message.text.isEmpty ? nil : AOMAITurn(role: .assistant, text: message.text)
            case .error: return nil
            }
        }
        let stream = AOMAIClient.stream(ref, system: systemPrompt, turns: Self.alternating(turns),
                                        scope: ref.provider.takesRecordTools ? scope : .none)
        task = Task { [weak self] in
            do {
                for try await piece in stream {
                    guard let self, !Task.isCancelled else { return }
                    switch piece {
                    case .text(let delta): self.buffer(delta)
                    case .snapshot(let full): self.whole = full; self.flushSoon()
                    case .thinking: self.setThinking(true)
                    case .notice(let notice): self.flush(); self.setNotice(notice)
                    case .used(let items): self.addUsed(items)
                    }
                }
                // 9.3.1: a stopped answer ends here too, and ended the question
                // asked in its place.
                guard !Task.isCancelled else { return }
                self?.finishNative(error: nil)
            } catch {
                guard !Task.isCancelled else { return }
                self?.finishNative(error: error)
            }
        }
    }

    /// Pure: consecutive turns of one role merged (an error between two
    /// questions leaves them adjacent), starting with the user.
    nonisolated static func alternating(_ turns: [AOMAITurn]) -> [AOMAITurn] {
        var result: [AOMAITurn] = []
        for turn in turns {
            if let last = result.last, last.role == turn.role {
                result[result.count - 1] = AOMAITurn(role: turn.role, text: last.text + "\n\n" + turn.text)
            } else if result.isEmpty, turn.role == .assistant {
                continue
            } else {
                result.append(turn)
            }
        }
        return result
    }

    private var systemPrompt: String {
        AOMAIConfig.systemPrompt(frontApp: AOMLauncherController.shared.frontApp?.localizedName)
    }

    /// Pure: earlier turns as context for a CLI without a resumable session.
    nonisolated static func withHistory(_ prompt: String, _ earlier: ArraySlice<Message>) -> String {
        let turns = earlier.filter { $0.role != .error && !$0.text.isEmpty }.suffix(6)
        guard !turns.isEmpty else { return prompt }
        let history = turns.map { ($0.role == .user ? "User: " : "Assistant: ") + $0.text }.joined(separator: "\n\n")
        return "Conversation so far:\n\(history)\n\nUser: \(prompt)"
    }

    // MARK: Streaming into the transcript

    private func buffer(_ text: String) {
        pending += text
        flushSoon()
    }

    private func flushSoon() {
        guard !flushScheduled else { return }
        flushScheduled = true
        // As often as words can be followed, however fast tokens arrive.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.07) { [weak self] in
            MainActor.assumeIsolated { self?.flush() }
        }
    }

    private func flush() {
        flushScheduled = false
        guard !pending.isEmpty || whole != nil else { return }
        let text = pending, answer = whole
        pending = ""
        whole = nil
        guard let index = messages.indices.last, messages[index].role == .assistant else { return }
        if let answer { messages[index].text = answer + text } else { messages[index].text += text }
        messages[index].thinking = false
    }

    private func setThinking(_ on: Bool) {
        guard let index = messages.indices.last, messages[index].role == .assistant, messages[index].text.isEmpty else { return }
        if messages[index].thinking != on { messages[index].thinking = on }
    }

    /// "LLM Wiki" read twice reads "LLM Wiki ×2" in the receipt.
    private func addUsed(_ items: [String]) {
        guard let index = messages.indices.last, messages[index].role == .assistant else { return }
        var used = messages[index].receipt?.used ?? []
        for item in items {
            if let at = used.firstIndex(where: { $0 == item || $0.hasPrefix(item + " ×") }) {
                let count = used[at] == item ? 1 : (used[at].components(separatedBy: " ×").last.flatMap(Int.init) ?? 1)
                used[at] = "\(item) ×\(count + 1)"
            } else {
                used.append(item)
            }
        }
        messages[index].receipt?.used = Array(used.prefix(12))
    }

    private func setNotice(_ notice: String) {
        guard let index = messages.indices.last, messages[index].role == .assistant else { return }
        messages[index].notice = notice
    }

    /// A notice that is true only while an agent works: what it does now, or
    /// a connection it makes again. 9.3.1: "Starting DeepSeek Harness…" stayed
    /// under the finished answer.
    private var passing: String?

    private func setPassing(_ notice: String) {
        setNotice(notice)
        passing = notice
    }

    private func clearPassing() {
        defer { passing = nil }
        guard let passing, let index = messages.indices.last, messages[index].notice == passing else { return }
        messages[index].notice = nil
    }

    private func finishNative(error: Error?) {
        flush()
        task = nil
        isRunning = false
        lastActivity = Date()
        if let error {
            let text = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            replaceLast(with: Message(role: .error, text: text))
        } else if let last = messages.last, last.role == .assistant, last.text.isEmpty {
            replaceLast(with: Message(role: .error, text: last.notice ?? "\(model.title) sent an empty answer."))
        }
        AOMAIChatHistory.shared.save(self)
    }

    private func appendToAnswer(_ text: String) {
        guard let index = messages.indices.last, messages[index].role == .assistant else { return }
        messages[index].text += text
        messages[index].thinking = false
    }

    private func replaceLast(with message: Message) {
        if let index = messages.indices.last, messages[index].role == .assistant, messages[index].text.isEmpty {
            messages[index] = message
        } else {
            messages.append(message)
        }
    }

    // MARK: Agents (Claude Code warm session, Codex per turn)

    /// What a CLI that answers one question (Codex, DeepSeek Harness) said
    /// went wrong. It may still get over it, so it counts once the CLI ends.
    private var failure: String?

    private func gotOver() {
        guard failure != nil else { return }
        failure = nil
        clearPassing()
    }

    /// `provider`: the agent that says it, which the model chosen now may no
    /// longer be.
    func applyAgent(_ events: [PaletteAIEvent], from provider: PaletteAIProvider) {
        for event in events {
            switch event {
            case .session(let id): sessions[provider] = id
            case .delta(let text): gotOver(); buffer(text)
            case .message(let text):
                gotOver()
                flush()
                appendToAnswer(messages.last?.text.isEmpty == false ? "\n\n" + text : text)
            case .done(let text):
                if provider == .codex || text?.isEmpty == false { gotOver() }
                flush()
                if let text, !text.isEmpty, messages.last?.role == .assistant, messages.last?.text.isEmpty == true {
                    appendToAnswer(text)
                }
                if provider == .claude, isRunning {
                    isRunning = false
                    lastActivity = Date()
                    if let last = messages.last, last.role == .assistant, last.text.isEmpty {
                        replaceLast(with: Message(role: .error, text: "Claude Code sent an empty answer."))
                    }
                    AOMAIChatHistory.shared.save(self)
                }
            case .failure(let text):
                flush()
                // 9.3.1: Codex says "Reconnecting… 1/5" as an error and goes on.
                // It took the answer's place, and the answer that came was lost;
                // a real failure, which it says twice, stood there twice.
                guard provider == .claude else {
                    failure = text
                    setPassing(text)
                    continue
                }
                replaceLast(with: Message(role: .error, text: text))
                isRunning = false
            case .activity(let text):
                setPassing(text)
            }
        }
    }

    private func finishAgent(status: Int32, stderr: String) {
        flush()
        guard isRunning, agent == .claude else { return }
        isRunning = false
        if let last = messages.last, last.role == .assistant, last.text.isEmpty {
            let reason = stderr.split(separator: "\n").last.map(String.init) ?? "exit \(status)"
            replaceLast(with: Message(role: .error, text: status == 15 ? "Stopped." : "Claude Code didn't answer (\(reason))."))
        }
    }

    /// 9.3.1: only the CLI of the question asked now may write or end its
    /// answer. One that was stopped takes a while to go, and what it still
    /// said, and its end, went to the next question.
    private var turn = 0

    private func run(_ executable: String, arguments: [String], agent provider: PaletteAIProvider, harness: AOMDeepSeekHarness.Runtime? = nil) {
        failure = nil
        turn += 1
        let asked = turn
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
        process.environment = harness.map { AOMDeepSeekHarness.environment(PaletteAgentSession.environment, standalone: $0.standalone) }
            ?? PaletteAgentSession.environment
        let output = Pipe(), errors = Pipe()
        process.standardOutput = output
        process.standardError = errors
        process.standardInput = FileHandle.nullDevice
        // 7.21: one locked reader (stderr was a raced `Data`; the last
        // stdout line was dropped when the process exited first).
        let reader = AgentPipeReader()
        output.onAgentData { [weak self] chunk in
            let events = reader.appendOutput(chunk).flatMap { PaletteAIEvent.parse($0, provider: provider) }
            guard !events.isEmpty else { return }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.turn == asked else { return }
                    self.applyAgent(events, from: provider)
                }
            }
        }
        errors.onAgentData { reader.appendError($0) }
        process.terminationHandler = { [weak self, harness] finished in
            defer { withExtendedLifetime(harness) {} }
            AgentPipeReader.stopReading(output: output, errors: errors)
            let status = finished.terminationStatus
            let tail = reader.finishOutput(output.fileHandleForReading.drainWithoutWaiting())
                .flatMap { PaletteAIEvent.parse($0, provider: provider) }
            let stderr = reader.errorText(errors.fileHandleForReading.drainWithoutWaiting())
            AOMMain.async {
                guard let self, self.turn == asked else { return }
                if !tail.isEmpty { self.applyAgent(tail, from: provider) }
                self.finish(status: status, stderr: stderr, title: provider.title)
            }
        }
        do {
            try process.run()
            self.process = process
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.agentTurnLimit) { [weak process] in
                if let process, process.isRunning { process.terminate() }
            }
        } catch {
            AgentPipeReader.stopReading(output: output, errors: errors)
            replaceLast(with: Message(role: .error, text: "Couldn't start \(provider.title): \(error.localizedDescription)"))
            isRunning = false
        }
    }

    /// The longest one question may take a CLI.
    static let agentTurnLimit: TimeInterval = 300

    private func finish(status: Int32, stderr: String, title: String) {
        flush()
        clearPassing()
        process = nil
        isRunning = false
        lastActivity = Date()
        // Stopped by hand it doesn't get here: a terminated one ran out of time.
        let ranOut = status == 15 ? "\(title) was stopped after \(Int(Self.agentTurnLimit / 60)) minutes" : nil
        if let failure {
            self.failure = nil
            replaceLast(with: Message(role: .error, text: failure))
        } else if let last = messages.last, last.role == .assistant, last.text.isEmpty {
            let reason = stderr.split(separator: "\n").last.map(String.init) ?? "exit \(status)"
            let reasonLine = stderr.split(separator: "\n").last { !$0.contains("node_main.cc") }.map(String.init) ?? reason
            replaceLast(with: Message(role: .error, text: ranOut.map { "\($0) without an answer." } ?? "\(title) didn't answer (\(reasonLine))."))
        } else if let ranOut {
            setNotice("\(ranOut); there may be more to say")
        }
        AOMAIChatHistory.shared.save(self)
    }

    /// ⌘J: the conversation in Terminal, interactive, where the CLI asks
    /// for each permission itself. A .command file needs no Automation access.
    /// With a native model the question starts a new Claude Code session.
    func continueInTerminal() -> Bool {
        if agent == .dsh { return AOMDeepSeekHarness.openApp() }
        let cli = agent ?? .claude
        let session = agent != nil ? sessions[cli] : nil
        let command = cli.terminalCommand(session: session, prompt: session == nil ? lastQuestion : nil, model: model.model)
        let folder = AOMSupportDirectory.folder("AI")
        let file = folder.appendingPathComponent("continue-\(cli.rawValue).command")
        // 7.27: the file (which quotes the last question) removes itself once
        // Terminal has read it, and the AI folder is private to the user.
        let script = "#!/bin/zsh -l\nrm -f -- \"$0\"\ncd ~\n\(command)\n"
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
            try script.write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
        } catch {
            return false
        }
        // The CLI picks the session up; the warm one here lets go of it.
        agentSession.stop()
        return NSWorkspace.shared.open(file)
    }
}
