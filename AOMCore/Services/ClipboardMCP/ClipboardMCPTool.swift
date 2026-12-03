import AppKit
import CryptoKit
import Darwin
import Foundation

// 7.27: split out of ClipboardMCP.swift (one type per file).

public struct ClipboardMCPTool: Codable, Identifiable, Equatable {
    public var id = UUID()
    public var name: String
    public var client: String
    public var tokenHash: String
    public var createdAt = Date()
    public var lastUsed: Date?
    /// Absent in older registrations: existing clipboard clients retain their
    /// original access until the user explicitly enables automation for them.
    public var automationAccess: Bool?

    public init(id: UUID = UUID(), name: String, client: String, tokenHash: String, createdAt: Date = Date(),
                lastUsed: Date? = nil, automationAccess: Bool? = nil) {
        self.id = id; self.name = name; self.client = client; self.tokenHash = tokenHash; self.createdAt = createdAt
        self.lastUsed = lastUsed; self.automationAccess = automationAccess
    }
}
