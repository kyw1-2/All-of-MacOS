import AppKit
import CryptoKit
import Darwin
import Foundation

public struct ClipboardMCPTool: Codable, Identifiable, Equatable {
    // connect() encodes 32 bytes as unpadded base64url. A token pasted
    // into prose or a command need not look like a standalone password.
    public static func containsToken(_ text: String) -> Bool {
        text.utf8.count >= 47 && text.range(of: "aom_", options: .literal) != nil
            && text.range(of: #"aom_[A-Za-z0-9_-]{43}"#, options: .regularExpression) != nil
    }

    public var id = UUID()
    public var name: String
    public var client: String
    public var tokenHash: String
    public var createdAt = Date()
    public var lastUsed: Date?
    /// Absent in older registrations: existing clipboard clients retain their
    /// original access until the user explicitly enables automation for them.
    public var automationAccess: Bool?

    /// Missing legacy permissions and explicit denials never grant automation.
    public var allowsAutomation: Bool { automationAccess == true }

    public init(id: UUID = UUID(), name: String, client: String, tokenHash: String, createdAt: Date = Date(),
                lastUsed: Date? = nil, automationAccess: Bool? = nil) {
        self.id = id; self.name = name; self.client = client; self.tokenHash = tokenHash; self.createdAt = createdAt
        self.lastUsed = lastUsed; self.automationAccess = automationAccess
    }
}

extension ClipboardSecretScanner {
    public static func containsAISecret(inText text: String) -> Bool {
        ClipboardMCPTool.containsToken(text) || containsSecret(inText: text)
    }
}
