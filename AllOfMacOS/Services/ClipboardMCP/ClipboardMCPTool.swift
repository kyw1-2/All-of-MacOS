import AppKit
import CryptoKit
import Darwin
import Foundation

// 7.27: split out of ClipboardMCP.swift (one type per file).

struct ClipboardMCPTool: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var client: String
    var tokenHash: String
    var createdAt = Date()
    var lastUsed: Date?
    /// Absent in older registrations: existing clipboard clients retain their
    /// original access until the user explicitly enables automation for them.
    var automationAccess: Bool?
}
