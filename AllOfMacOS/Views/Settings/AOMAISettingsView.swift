import AppKit
import SwiftUI

/// Settings › AI (7.0): which model the launcher asks, how hard it thinks,
/// and each provider's key, address and models. Keys go to the Keychain
/// and are shown masked; nothing here is sent anywhere until a question is.
struct AOMAISettingsView: View {
    /// 9.3.1: the section a search result was opened for.
    /// The section, or the row of a helper, that search leads to.
    var visit: String?
    /// 9.4: the rows of the helpers that live here (Agent Limits, the command
    /// in Terminal). They answered search and were on no page.
    var helpers = AnyView(EmptyView())
    @ObservedObject private var chat = PaletteAIChat.shared
    @State private var effort = AOMAIConfig.effort
    @State private var instructions = AOMAIConfig.customInstructions
    @State private var recordsMode = AOMAIRecordsMode.current
    @State private var onDeviceReadsMac = AOMAIRecordsMode.onDeviceReadsMac
    @State private var importing = false
    @State private var importResult: String?
    @State private var refresh = 0
    @State private var savingInstructions: Task<Void, Never>?

    var body: some View {
        ScrollViewReader { proxy in
            sections
                .onAppear {
                    guard let visit else { return }
                    DispatchQueue.main.async { proxy.scrollTo(visit, anchor: .top) }
                }
        }
    }

    private var sections: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: AOMSpace.sectionGap) {
                defaults.aiSection(.model, visit: visit)
                VStack(alignment: .leading, spacing: AOMSpace.titleGap) {
                    HStack {
                        AOMSectionTitle("Providers", detail: "Ready providers appear in the launcher's model menu (⌘P).")
                        Spacer()
                        Button {
                            importing = true
                            Task {
                                let found = await AOMAIConfig.importFromShell()
                                importing = false
                                importResult = found.isEmpty ? "No AI keys found in your shell environment."
                                    : "Imported: " + found.joined(separator: ", ")
                                refresh &+= 1
                            }
                        } label: {
                            if importing { ProgressView().controlSize(.small) } else { Text("Import from Shell…") }
                        }
                        .help("Copy the API keys your login shell exports into the Keychain")
                        .disabled(importing)
                    }
                    if let importResult {
                        Text(importResult).font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                    }
                    VStack(spacing: 0) {
                        ForEach(AOMAIProvider.allCases) { provider in
                            AOMAIProviderSettingsRow(provider: provider, refresh: refresh)
                            if provider != AOMAIProvider.allCases.last { Divider().padding(.leading, 52) }
                        }
                    }
                    .aomContentCard(radius: AOMRadius.card, padding: 0)
                }
                .aiSection(.providers, visit: visit)
                VStack(alignment: .leading, spacing: AOMSpace.titleGap) {
                    AOMSectionTitle("Your Instructions", detail: "Added to every question (tone, language, what you do).")
                    TextEditor(text: $instructions)
                        .font(AOMFont.body)
                        .frame(minHeight: 70)
                        .scrollContentBackground(.hidden)
                        .padding(8)
                        .aomContentCard(radius: AOMRadius.card, padding: 0)
                        .onChange(of: instructions) { _, _ in saveInstructionsSoon() }
                }
                .aiSection(.instructions, visit: visit)
                VStack(alignment: .leading, spacing: AOMSpace.titleGap) {
                    AOMSectionTitle("Your Mac's Records", detail: "What a question may read — only what it names.")
                    VStack(alignment: .leading, spacing: AOMSpace.x2) {
                        Picker("Records", selection: $recordsMode) {
                            Text("Only what a question mentions").tag(AOMAIRecordsMode.mentions)
                            Text("Never").tag(AOMAIRecordsMode.never)
                        }
                        .pickerStyle(.radioGroup)
                        .onChange(of: recordsMode) { _, value in AOMAIRecordsMode.current = value }
                        AOMFootnote("Mention sources with @ in a question", detail: "Write @wiki, @memories, @docs (@mac is all three), @claude, @codex, @chats, @shell, @ssh, @files (a folder you choose, or @~/path) or @clip in a question, or press ⌘⇧M in Ask AI to choose them on the Records screen (there ⌘⇧M adds the last question's records again). A question without one reads nothing. What it reads goes to the model you chose; the line under each answer says where it went and what was read. Private keys, keychains and credential files are never opened, and tokens and passwords in results are hidden.")
                            .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                            .fixedSize(horizontal: false, vertical: true)
                        Toggle(isOn: $onDeviceReadsMac) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("On-device models may read @mac without a mention")
                                AOMFootnote("Only a local Ollama model counts as on-device", detail: "Only a local Ollama model on 127.0.0.1. The Local Proxy forwards to other services (its Haiku route goes to DeepSeek), so it always counts as outside this Mac.")
                                    .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .toggleStyle(.switch)
                        .disabled(recordsMode == .never)
                        .onChange(of: onDeviceReadsMac) { _, value in AOMAIRecordsMode.onDeviceReadsMac = value }
                    }
                    .padding(AOMSpace.x3)
                    .aomContentCard(radius: AOMRadius.card, padding: 0)
                }
                .aiSection(.records, visit: visit)
                AOMFootnote("Agents use your own subscription, read-only here", detail: "Agents (Claude Code, Codex) use your own subscription through their CLI and stay read-only in the launcher; ⌘J continues the conversation in Terminal, where they can edit and run with your permission. AOM never reads their sign-in.")
                    .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                    .fixedSize(horizontal: false, vertical: true)
                    .aiSection(.agents, visit: visit)
                helpers
            }
            .aomSettingsSheetContent()
        }
        .task { await AOMAIConfig.probeLocalProxy(); refresh &+= 1 }
        .onReceive(NotificationCenter.default.publisher(for: AOMAIConfig.didChange)) { _ in refresh &+= 1 }
        .onDisappear(perform: saveInstructions)
    }

    /// Half a second after the last letter (9.2): each one was written.
    private func saveInstructionsSoon() {
        savingInstructions?.cancel()
        savingInstructions = Task {
            try? await Task.sleep(nanoseconds: 500_000_000)
            if !Task.isCancelled { saveInstructions() }
        }
    }

    private func saveInstructions() {
        savingInstructions?.cancel()
        savingInstructions = nil
        if AOMAIConfig.customInstructions != instructions { AOMAIConfig.customInstructions = instructions }
    }

    private var defaults: some View {
        VStack(alignment: .leading, spacing: AOMSpace.titleGap) {
            AOMSectionTitle("Ask AI", detail: "In the launcher, open Ask AI to draft a question. ⌘P changes the model.")
            VStack(alignment: .leading, spacing: AOMSpace.x3) {
                HStack {
                    Text("Model")
                    Spacer()
                    // 9.3.1: made again by itself. With the card made again at
                    // each change, Effort lost the keyboard after one arrow key.
                    AOMAIModelMenu(chat: chat, model: chat.model).id(refresh)
                }
                Divider()
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Effort")
                        Text("Claude 5 models: how long they think before answering.")
                            .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                    }
                    Spacer()
                    AOMSegmented("Effort", selection: $effort, AOMAIConfig.Effort.allCases) { Text($0.title).tag($0) }
                    .labelsHidden()
                    .fixedSize()
                    .onChange(of: effort) { _, value in AOMAIConfig.effort = value }
                }
            }
            .aomContentCard(radius: AOMRadius.card, padding: 14)
        }
    }
}

/// The sections of Settings › AI, by the ids search knows them by.
enum AOMAISettingsSection: String, CaseIterable {
    case model = "ai-model", providers = "ai-providers", instructions = "ai-instructions"
    case records = "ai-records", agents = "ai-agents"
}

enum AOMAIAddressField {
    /// Pure: what the field shows once the settings changed. 9.3.1: an address
    /// that isn't saved yet stays; saving the key, or another provider's change,
    /// put the saved one back over it.
    static func shown(typed: String, saved: String, now: String) -> String {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty || typed == saved || text == now ? now : typed
    }
}

private extension View {
    /// A place search leads to, marked while it is the one asked for.
    func aiSection(_ section: AOMAISettingsSection, visit: String?) -> some View {
        background(visit == section.rawValue ? AOMColor.accent.opacity(0.12) : .clear)
            .id(section.rawValue)
    }
}

private struct AOMAIProviderSettingsRow: View {
    let provider: AOMAIProvider
    let refresh: Int
    @State private var key = ""
    @State private var baseURL = ""
    @State private var fetching = false
    @State private var message: String?
    @State private var expanded = false
    @State private var ready = false
    @State private var status = ""
    @State private var hasKey = false
    @State private var savedURL = ""
    @State private var models: [AOMAIModelOption] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                AOMAIProviderGlyph(provider: provider, size: 28)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(provider.title).font(AOMFont.body.weight(.medium))
                        if provider.isAgent {
                            Text("Agent").font(AOMFont.badge.weight(.semibold)).foregroundStyle(AOMColor.textGuide)
                                .padding(.horizontal, 5).padding(.vertical, 1)
                                .background(AOMCraftColor.well, in: Capsule())
                        }
                    }
                    Text(status).font(AOMFont.caption)
                        .foregroundStyle(ready ? AOMColor.successText : AOMColor.textGuide)
                        .lineLimit(1)
                }
                Spacer()
                if hasDetails {
                    let verb = expanded ? "Done" : (ready ? "Edit" : "Set Up")
                    Button(verb) { expanded.toggle() }
                        .accessibilityLabel("\(verb), \(provider.title)")
                        .controlSize(.small)
                }
            }
            if expanded { details }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .onAppear(perform: read)
        .onChange(of: refresh) { read() }
    }

    /// Once per change of the settings (9.2, re-review 06-30): drawing the row,
    /// at every letter typed in it, looked for the app and its program on the
    /// disk and read its models.
    private func read() {
        let url = AOMAIConfig.baseURL(for: provider)
        baseURL = AOMAIAddressField.shown(typed: baseURL, saved: savedURL, now: url)
        savedURL = url
        models = AOMAIConfig.models(for: provider)
        ready = AOMAIConfig.isReady(provider)
        hasKey = hasDetails && AOMAIKeychain.hasStoredKey(for: provider)
        status = words(ready: ready)
    }

    private var hasDetails: Bool { !provider.isAgent && provider != .apple }

    private func words(ready: Bool) -> String {
        if hasKey, !AOMAIKeychain.hasKey(for: provider) { return "Address changed · save the key again to use it here" }
        switch provider {
        case .apple: return AOMAppleIntelligence.status
        case .anthropic, .openAI, .deepSeek:
            return AOMAIKeychain.key(for: provider).map { "Key saved (\(AOMAIKeychain.masked($0))) · \(Self.count(models.count))" } ?? "No API key"
        case .localProxy: return ready ? "Answering at \(savedURL)" : "Nothing at \(savedURL)"
        case .ollama: return ready ? "\(Self.count(models.count))\(provider.egress(model: "", baseURL: savedURL).leavesMac ? " · at \(savedURL)" : " · on this Mac")" : "Not running, or no models fetched"
        case .claudeCode: return PaletteAIProvider.claude.executable.map { "Installed — \($0)" } ?? "Ask AI requires the Claude CLI. Usage tracking works separately."
        case .codex: return PaletteAIProvider.codex.executable.map { "Installed — \($0)" } ?? "Ask AI requires the Codex CLI. Usage tracking works separately."
        case .deepSeekHarness: return AOMDeepSeekHarness.appURL.map { "Installed — \($0.path) · \(AOMDeepSeekHarness.version)" } ?? "Not installed"
        }
    }

    @ViewBuilder private var details: some View {
        VStack(alignment: .leading, spacing: 8) {
            if provider.needsKey || provider == .localProxy {
                HStack {
                    SecureField(provider.needsKey ? "API key" : "API key (optional)", text: $key)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(saveKey)
                    Button("Save", action: saveKey).disabled(key.trimmingCharacters(in: .whitespaces).isEmpty)
                    if hasKey {
                        Button("Remove") {
                            message = AOMAIKeychain.setKey(nil, for: provider) ? "Key removed" : "The Keychain kept the key. Try again."
                        }
                    }
                }
                if let url = provider.keyHelpURL {
                    Link("Get a key…", destination: url).font(AOMFont.caption)
                }
            }
            HStack {
                TextField("Address", text: $baseURL)
                    .textFieldStyle(.roundedBorder)
                    .font(AOMFont.callout.monospaced())
                    .onSubmit(saveAddress)
                Button("Use", action: saveAddress)
                    .disabled(baseURL == savedURL)
                Button("Fetch Models") { fetchModels() }.disabled(fetching)
                if fetching { ProgressView().controlSize(.small) }
            }
            if let message { Text(message).font(AOMFont.caption).foregroundStyle(AOMColor.textGuide) }
            if !models.isEmpty {
                Text(models.prefix(8).map(\.title).joined(separator: ", ") + (models.count > 8 ? " …" : ""))
                    .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide).lineLimit(2)
            }
        }
        .padding(.leading, 40)
    }

    private func saveKey() {
        let typed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let address = typed.isEmpty ? provider.defaultBaseURL : typed
        guard AOMAICredential(key: key, base: address) != nil else {
            message = AOMAICredential.addressProblem
            return
        }
        let saved = AOMAIKeychain.setKey(key, for: provider, approvedBase: address)
        message = saved ? "Saved to the Keychain" : "The Keychain refused the key. Try again."
        // 9.3.1: one that wasn't saved is still there to try again.
        if saved { AOMAIConfig.setBaseURL(address, for: provider); key = "" }
    }

    private func saveAddress() {
        AOMAIConfig.setBaseURL(baseURL, for: provider)
        message = "Address saved"
        // The line above it says whether the proxy answers: at the new address.
        if provider == .localProxy { Task { await AOMAIConfig.probeLocalProxy() } }
    }

    private static func count(_ models: Int) -> String { models == 1 ? "1 model" : "\(models) models" }

    private func fetchModels() {
        AOMAIConfig.setBaseURL(baseURL, for: provider)
        fetching = true
        Task {
            do {
                let models = try await AOMAIClient.fetchModels(provider)
                if !models.isEmpty { AOMAIConfig.setFetchedModels(models, for: provider) }
                message = models.isEmpty ? "No chat models listed" : Self.count(models.count)
                if provider == .localProxy { await AOMAIConfig.probeLocalProxy() }
            } catch {
                message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            fetching = false
        }
    }
}
