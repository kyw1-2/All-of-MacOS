import AOMCore
import AppKit
import CryptoKit
import Darwin
import Foundation

// 7.27: split out of ClipboardMCP.swift (one type per file).

@MainActor
final class ClipboardMCPSettings: ObservableObject {
    static let shared = ClipboardMCPSettings(defaults: PresetManager.isUIPreview || PresetManager.isRunningTests
        ? UserDefaults(suiteName: "AOMMCP.\(UUID().uuidString)")! : .standard)
    static let enabledKey = "AOMMCPEnabled"
    static let toolsKey = "AOMMCPTools"

    private let defaults: UserDefaults
    @Published var enabled: Bool { didSet { defaults.set(enabled, forKey: Self.enabledKey); ClipboardMCPServer.shared.refresh() } }
    @Published private(set) var tools: [ClipboardMCPTool] { didSet { save(); ClipboardMCPServer.shared.refresh() } }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        enabled = defaults.bool(forKey: Self.enabledKey)
        tools = (defaults.data(forKey: Self.toolsKey)).flatMap { try? JSONDecoder().decode([ClipboardMCPTool].self, from: $0) } ?? []
    }

    private func save() {
        if let data = try? JSONEncoder().encode(tools) { defaults.set(data, forKey: Self.toolsKey) }
    }

    static func hash(_ token: String) -> String {
        SHA256.hash(data: Data(token.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    enum TokenError: LocalizedError, Equatable {
        case randomnessUnavailable
        var errorDescription: String? {
            switch self {
            case .randomnessUnavailable:
                return "A secure token could not be generated because the system random number generator failed. No AI tool was connected."
            }
        }
    }

    /// The only source of token entropy. Injectable so a test can prove the
    /// fail-closed path; production always reads `SecRandomCopyBytes`.
    nonisolated static func secureRandomBytes(_ count: Int) -> [UInt8]? {
        var bytes = [UInt8](repeating: 0, count: count)
        guard SecRandomCopyBytes(kSecRandomDefault, count, &bytes) == errSecSuccess else { return nil }
        return bytes
    }

    /// Creates a tool and returns its token. The token is shown once.
    /// Throws — and connects nothing — if the CSPRNG fails, so a degenerate
    /// all-zero token can never be minted.
    @discardableResult
    func connect(name: String, client: String,
                 randomBytes: (Int) -> [UInt8]? = ClipboardMCPSettings.secureRandomBytes) throws -> String {
        guard let bytes = randomBytes(32), bytes.count == 32 else { throw TokenError.randomnessUnavailable }
        let token = "aom_" + Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        tools.append(.init(name: trimmed.isEmpty ? client : String(trimmed.prefix(60)), client: client, tokenHash: Self.hash(token)))
        if !enabled { enabled = true }
        return token
    }

    func disconnect(_ id: UUID) {
        tools.removeAll { $0.id == id }
        ClipboardMCPServer.shared.dropConnections(of: id)
    }

    func setAutomationAccess(_ enabled: Bool, for id: UUID) {
        guard let index = tools.firstIndex(where: { $0.id == id }) else { return }
        tools[index].automationAccess = enabled
        ClipboardMCPServer.shared.dropConnections(of: id)
    }

    func tool(forToken token: String) -> ClipboardMCPTool? {
        let hash = Self.hash(token)
        return tools.first { $0.tokenHash == hash }
    }

    func markUsed(_ id: UUID) {
        guard let index = tools.firstIndex(where: { $0.id == id }) else { return }
        if let last = tools[index].lastUsed, Date().timeIntervalSince(last) < 60 { return }
        tools[index].lastUsed = Date()
    }

    nonisolated static var socketURL: URL {
        let base = PresetManager.previewDirectory ?? (PresetManager.isRunningTests
            ? FileManager.default.temporaryDirectory
            : FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("AllOfMacOS", isDirectory: true))
        return base.appendingPathComponent("mcp.sock")
    }

    static var executablePath: String { Bundle.main.executablePath ?? "/Applications/All of MacOS.app/Contents/MacOS/AllOfMacOS" }

    enum Client: String, CaseIterable, Identifiable {
        case claudeCode = "Claude Code", codex = "Codex", cursor = "Cursor", claudeDesktop = "Claude Desktop", custom = "Custom Tool"
        var id: String { rawValue }
    }

    /// What the on-screen snippet shows in place of the token.
    static let hiddenToken = "‹token: use Copy with Token›"

    /// 7.6 (Codex SEC01): the setup text with its token goes on the clipboard
    /// marked concealed and transient (nspasteboard.org), so clipboard
    /// histories that honour the markers — AOM's own included — skip it, and
    /// it is cleared after `seconds` only if nothing else was copied since.
    @MainActor
    static func copyPrivately(_ text: String, seconds: Double = 90, pasteboard: NSPasteboard = .general) {
        pasteboard.clearContents()
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        item.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        item.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
        pasteboard.writeObjects([item])
        let written = pasteboard.changeCount
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
            if pasteboard.changeCount == written { pasteboard.clearContents() }
        }
    }

    /// Setup instructions for `client` with a freshly created `token`.
    static func instructions(for client: Client, token: String) -> (summary: String, snippet: String) {
        let exe = executablePath
        let json = """
        {
          "mcpServers": {
            "all-of-macos": {
              "command": "\(exe)",
              "args": ["--mcp"],
              "env": { "AOM_MCP_TOKEN": "\(token)" }
            }
          }
        }
        """
        switch client {
        case .claudeCode:
            return ("Run this command in Terminal, then start Claude Code and check /mcp.",
                    "claude mcp add --scope user all-of-macos --env AOM_MCP_TOKEN=\(token) -- \"\(exe)\" --mcp")
        case .codex:
            return ("Run this command in Terminal. Codex starts the server when it needs it.",
                    "codex mcp add all-of-macos --env AOM_MCP_TOKEN=\(token) -- \"\(exe)\" --mcp")
        case .cursor:
            return ("Add this to ~/.cursor/mcp.json (merge with existing servers).", json)
        case .claudeDesktop:
            return ("Add this to ~/Library/Application Support/Claude/claude_desktop_config.json, then restart Claude Desktop.", json)
        case .custom:
            return ("Add this stdio server to your AI tool's MCP configuration.", json)
        }
    }
}
