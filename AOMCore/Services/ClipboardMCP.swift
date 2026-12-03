import AppKit
import CryptoKit
import Darwin
import Foundation

// AOM MCP — lets local AI tools (Claude Code, Codex, Cursor, Claude Desktop…)
// search and manage the clipboard history, like Paste 7's "Paste MCP".
//
// Transport: AI tools launch `AllOfMacOS --mcp` as a stdio MCP server. That
// bridge process connects to the running app over a Unix-domain socket in
// ~/Library/Application Support/AllOfMacOS (directory 0700, socket 0600) and
// authenticates with a per-tool token. Only SHA-256 hashes of tokens are
// stored. Nothing listens on the network. MCP is off until the user turns it
// on and connects a tool; secrets detected by Intelligent Clipboard are never
// returned.

// MARK: - In-app socket server

// MARK: - JSON-RPC / MCP tools

// MARK: - stdio bridge (`AllOfMacOS --mcp`)
