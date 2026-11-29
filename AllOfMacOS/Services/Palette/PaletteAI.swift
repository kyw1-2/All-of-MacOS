import AppKit
import Combine

// AOM 6.9: Raycast's Quick AI on the user's own agents.
//
// Raycast AI answers in the launcher (Tab from the root search), keeps a
// conversation for follow-ups, pastes the answer into the app you were in
// with ↩, and moves a conversation into a full chat with ⌘J
// (manual.raycast.com/ai/quick-ai). AOM has no model of its own: it runs
// the CLIs already on this Mac — Claude Code (`claude -p … --output-format
// stream-json`) and Codex (`codex exec --json`) — so answers come from the
// accounts and settings the user already has. In the launcher they run
// read-only (Claude Code's plan mode, Codex's read-only sandbox); anything
// that should edit files or run commands continues in Terminal (⌘J), in an
// interactive session where the CLI asks for each permission itself.
