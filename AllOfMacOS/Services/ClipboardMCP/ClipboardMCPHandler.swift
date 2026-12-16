import AOMCore
import AppKit
import CryptoKit
import Darwin
import Foundation

@MainActor
enum ClipboardMCPHandler {
    static let protocolVersion = "2025-06-18"

    /// JSON-RPC 2.0 parse error; the id is null because none could be read.
    static let parseError: [String: Any] = ["jsonrpc": "2.0", "id": NSNull(),
                                            "error": ["code": -32700, "message": "Parse error: the request is not a JSON object."]]

    static func handle(_ message: [String: Any], store: ClipboardStore, automationAccess: Bool = false) -> [String: Any]? {
        let id = message["id"]
        guard let method = message["method"] as? String else {
            // Responses (result/error) and id-less notifications get no reply;
            // a request with an id but no method is an Invalid Request.
            guard let id, message["result"] == nil, message["error"] == nil else { return nil }
            return ["jsonrpc": "2.0", "id": id, "error": ["code": -32600, "message": "Invalid Request: method is missing."]]
        }
        func result(_ value: Any) -> [String: Any]? {
            guard let id else { return nil }
            return ["jsonrpc": "2.0", "id": id, "result": value]
        }
        switch method {
        case "initialize":
            let requested = (message["params"] as? [String: Any])?["protocolVersion"] as? String
            return result([
                "protocolVersion": requested ?? protocolVersion,
                "capabilities": ["tools": ["listChanged": false]],
                "serverInfo": ["name": "all-of-macos", "title": "All of MacOS Clipboard",
                               "version": Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1"],
                "instructions": "Search and manage the user's local All of MacOS clipboard history and pinboards. Items that look like secrets are never returned.",
            ])
        case "ping": return result([String: Any]())
        case "tools/list": return result(["tools": tools + (automationAccess ? AutomationMCP.tools : [])])
        case "tools/call":
            let params = message["params"] as? [String: Any] ?? [:]
            let name = params["name"] as? String ?? ""
            let arguments = params["arguments"] as? [String: Any] ?? [:]
            do {
                let value: [String: Any]
                if name.hasPrefix("automation_") {
                    guard automationAccess else { throw ToolError("Automation access is disabled for this client. Enable it in Clipboard > Intelligence > MCP & AI Tools.") }
                    value = try AutomationMCP.call(name, arguments)
                } else { value = try call(name, arguments, store: store) }
                let data = try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes])
                return result(["content": [["type": "text", "text": String(decoding: data, as: UTF8.self)]],
                               "structuredContent": value, "isError": false])
            } catch {
                return result(["content": [["type": "text", "text": error.localizedDescription]], "isError": true])
            }
        default:
            if method.hasPrefix("notifications/") { return nil }
            guard let id else { return nil }
            return ["jsonrpc": "2.0", "id": id, "error": ["code": -32601, "message": "Method not found: \(method)"]]
        }
    }

    struct ToolError: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }

    private static func schema(_ properties: [String: [String: Any]], required: [String] = []) -> [String: Any] {
        ["type": "object", "properties": properties, "required": required, "additionalProperties": false]
    }
    private static let idProp: [String: Any] = ["type": "string", "description": "Identifier of the clipboard item (from search results)."]
    private static let boardProp: [String: Any] = ["type": "string", "description": "A pinboard id from list_pinboards."]
    private static let confirmProp: [String: Any] = ["type": "boolean", "description": "Call without it to preview; true to really delete."]

    static let tools: [[String: Any]] = [
        ["name": "search", "description": "Search clipboard history and pinboards (newest first). Free text matches titles, text, image text, apps and file paths; supports quotes, -exclude, from:App, type:link|text|image|file|color, board:Name (or pinboard:Name), is:pinned|unpinned, before:/after:/on: with yyyy-MM-dd, today, yesterday or 7d/2w/3m/1y. Items that look like secrets never match free text. Returns summaries; call read_item for full content.",
         "inputSchema": schema(["query": ["type": "string"], "type": ["type": "string", "enum": ["text", "link", "image", "file", "color"]],
                                "app": ["type": "string", "description": "Source app name or bundle id."], "pinboard_id": boardProp,
                                "after": ["type": "string", "description": "ISO-8601 lower bound."], "before": ["type": "string", "description": "ISO-8601 upper bound."],
                                "limit": ["type": "integer", "minimum": 1, "maximum": 100]]),
         "annotations": ["readOnlyHint": true]],
        ["name": "read_item", "description": "Full content of one clipboard item: text, link, color, file paths, or image size and recognized text.",
         "inputSchema": schema(["id": idProp], required: ["id"]), "annotations": ["readOnlyHint": true]],
        ["name": "create_item", "description": "Create a text item in clipboard history (optionally pinned to a pinboard). Does not change the system clipboard.",
         "inputSchema": schema(["content": ["type": "string"], "pinboard_id": boardProp, "title": ["type": "string"]], required: ["content"])],
        ["name": "update_item", "description": "Change the text content and/or title of a text, link or color item.",
         "inputSchema": schema(["id": idProp, "content": ["type": "string"], "title": ["type": "string"]], required: ["id"])],
        ["name": "delete_item", "description": "Delete an item from history and every pinboard, for good. Two-step: call without confirm to preview, then with confirm: true.",
         "inputSchema": schema(["id": idProp, "confirm": confirmProp], required: ["id"]), "annotations": ["destructiveHint": true]],
        ["name": "copy_to_clipboard", "description": "Put an item on the system clipboard so the user can paste it.",
         "inputSchema": schema(["id": idProp, "plain_text": ["type": "boolean"]], required: ["id"])],
        ["name": "list_pinboards", "description": "List pinboards (id, name, color, itemCount).",
         "inputSchema": schema([:]), "annotations": ["readOnlyHint": true]],
        ["name": "create_pinboard", "description": "Create a pinboard.",
         "inputSchema": schema(["name": ["type": "string"], "color": ["type": "string", "enum": ClipboardStore.boardColors]], required: ["name"])],
        ["name": "rename_pinboard", "description": "Rename a pinboard.",
         "inputSchema": schema(["pinboard_id": boardProp, "name": ["type": "string"]], required: ["pinboard_id", "name"])],
        ["name": "delete_pinboard", "description": "Delete a pinboard. Its items stay in history unless delete_items is true, which also deletes the items that are on no other pinboard (as Paste does). Two-step with confirm; the user can undo it in AOM.",
         "inputSchema": schema(["pinboard_id": boardProp, "confirm": confirmProp,
                                "delete_items": ["type": "boolean", "description": "Also delete the items that are only on this pinboard."]],
                               required: ["pinboard_id"]), "annotations": ["destructiveHint": true]],
        ["name": "add_item_to_pinboard", "description": "Pin an item to a pinboard; pinning twice keeps it pinned once. When the user keeps each item on one pinboard, this moves the item from its current pinboard.",
         "inputSchema": schema(["id": idProp, "pinboard_id": boardProp], required: ["id", "pinboard_id"])],
        ["name": "remove_item_from_pinboard", "description": "Unpin an item from a pinboard, keeping it in history.",
         "inputSchema": schema(["id": idProp, "pinboard_id": boardProp], required: ["id", "pinboard_id"])],
        ["name": "get_suggestions", "description": "Intelligent Clipboard: the items the user most likely wants to paste into the frontmost app right now.",
         "inputSchema": schema([:]), "annotations": ["readOnlyHint": true]],
    ]

    private static let iso = ISO8601DateFormatter()

    /// Every representation, at any length, in every kind (audit PA-03):
    /// `itemClass` runs the outbound scanner, and its cache is keyed by the
    /// whole content (PA-04).
    static func isSecret(_ entry: ClipboardEntry) -> Bool {
        ClipboardIntelligence.shared.itemClass(entry) == .secret
    }

    static func summary(_ entry: ClipboardEntry, store: ClipboardStore) -> [String: Any] {
        let preview = String(entry.previewText.prefix(240))
        // The strings about to leave are checked once more, uncached.
        let secret = isSecret(entry) || ClipboardSecretScanner.containsSecret(inText: entry.title)
            || ClipboardSecretScanner.containsSecret(inText: preview)
        var item: [String: Any] = [
            "id": entry.id.uuidString, "type": entry.kind.rawValue,
            "title": secret ? "Hidden secret" : entry.title,
            "preview": secret ? ClipboardSecretScanner.placeholder : preview,
            "timestamp": iso.string(from: entry.lastCopiedAt),
            "pinboards": store.boards.filter { entry.pinboardIDs.contains($0.id) }.map(\.name),
        ]
        if let app = entry.sourceName ?? entry.sourceBundleID { item["app"] = app }
        return item
    }

    /// The final check of a `read_item` reply: every string in it, whole.
    static func replyContainsSecret(_ value: [String: Any]) -> Bool {
        for key in ["title", "preview", "content", "recognized_text"] {
            if let text = value[key] as? String, ClipboardSecretScanner.containsSecret(inText: text) { return true }
        }
        return (value["files"] as? [String])?.contains(where: ClipboardSecretScanner.containsSecret(inText:)) == true
    }

    private static func entry(_ arguments: [String: Any], store: ClipboardStore, key: String = "id") throws -> ClipboardEntry {
        guard let raw = arguments[key] as? String, let id = UUID(uuidString: raw),
              // 8.9 (R-242): an item in a locked pinboard is never given to MCP.
              let entry = store.visibleEntries().first(where: { $0.id == id }) else {
            throw ToolError("No clipboard item found with id \(arguments[key] as? String ?? "(missing)"). Use search to find ids.")
        }
        return entry
    }

    private static func board(_ arguments: [String: Any], store: ClipboardStore) throws -> ClipboardPinboard {
        guard let raw = arguments["pinboard_id"] as? String, let id = UUID(uuidString: raw),
              let board = store.boards.first(where: { $0.id == id && $0.isLocked != true }) else {
            throw ToolError("Unknown pinboard. Use list_pinboards to see valid ids.")
        }
        return board
    }

    static func call(_ name: String, _ arguments: [String: Any], store: ClipboardStore) throws -> [String: Any] {
        switch name {
        case "search":
            var query = (arguments["query"] as? String) ?? ""
            if let app = arguments["app"] as? String, !app.isEmpty { query += " from:\"\(app)\"" }
            let kind = (arguments["type"] as? String).flatMap(ClipboardEntry.Kind.init(rawValue:))
            let boardID = (arguments["pinboard_id"] as? String).flatMap(UUID.init(uuidString:))
            let after = (arguments["after"] as? String).flatMap(iso.date(from:))
            let before = (arguments["before"] as? String).flatMap(iso.date(from:))
            let limit = min(100, max(1, arguments["limit"] as? Int ?? 20))
            var matches = store.filtered(query: query, kind: kind, source: nil, board: boardID, since: after,
                                         revealOpenBoard: false)
                .filter { before == nil || $0.lastCopiedAt < before! }
            // A match on a hidden item's content would tell the client what it
            // holds, one guess at a time; such items answer metadata only.
            if ClipboardSearchQuery(query, boards: store.boards).hasContentTerms {
                matches.removeAll(where: isSecret)
            }
            return ["items": matches.prefix(limit).map { summary($0, store: store) }, "total": matches.count]
        case "read_item":
            let item = try entry(arguments, store: store)
            let refusal = "This item looks like a password, token or key and is not shared with AI tools."
            guard !isSecret(item) else { throw ToolError(refusal) }
            var value = summary(item, store: store)
            if let text = item.text { value["content"] = String(text.prefix(100_000)) }
            if !item.fileURLs.isEmpty { value["files"] = item.fileURLs.map(\.path) }
            if item.kind == .image {
                if let data = item.imageData, let rep = NSBitmapImageRep(data: data) {
                    value["image"] = ["width": rep.pixelsWide, "height": rep.pixelsHigh]
                }
                if let ocr = item.recognizedText { value["recognized_text"] = String(ocr.prefix(50_000)) }
            }
            guard !replyContainsSecret(value) else { throw ToolError(refusal) }
            return value
        case "create_item":
            guard let content = arguments["content"] as? String, !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw ToolError("content must be non-empty text.")
            }
            let target = arguments["pinboard_id"] == nil ? nil : try board(arguments, store: store)
            guard let created = store.createTextItem(content) else { throw ToolError(store.lastError ?? "Could not create the item.") }
            if let title = arguments["title"] as? String, !title.isEmpty { store.rename(entryID: created.id, title: title) }
            if let target { store.pin(entryID: created.id, boardID: target.id) }
            return summary(store.entries.first { $0.id == created.id } ?? created, store: store)
        case "update_item":
            let item = try entry(arguments, store: store)
            if let content = arguments["content"] as? String {
                guard [.text, .link, .color].contains(item.kind) else { throw ToolError("Only text, link and color items can be edited.") }
                store.editText(entryID: item.id, text: content)
            }
            if let title = arguments["title"] as? String { store.rename(entryID: item.id, title: title) }
            return summary(store.entries.first { $0.id == item.id } ?? item, store: store)
        case "delete_item":
            let item = try entry(arguments, store: store)
            guard arguments["confirm"] as? Bool == true else {
                return ["preview": summary(item, store: store),
                        "message": "This would delete this item from history and its pinboards, for good. Call again with confirm: true to delete."]
            }
            store.delete(entryIDs: [item.id])
            return ["deleted": item.id.uuidString]
        case "copy_to_clipboard":
            let item = try entry(arguments, store: store)
            guard !isSecret(item) else { throw ToolError("Secrets are not copied on behalf of AI tools. Paste it yourself from the clipboard panel.") }
            guard try store.write(entryIDs: [item.id], plainText: arguments["plain_text"] as? Bool ?? false) else {
                throw ToolError("Could not write to the clipboard.")
            }
            return ["copied": item.id.uuidString]
        case "list_pinboards":
            return ["pinboards": store.boards.filter { $0.isLocked != true }.map { board in
                ["id": board.id.uuidString, "name": board.name, "color": board.color,
                 "itemCount": store.entries.filter { $0.pinboardIDs.contains(board.id) }.count] as [String: Any]
            }]
        case "create_pinboard":
            guard let name = arguments["name"] as? String, !name.trimmingCharacters(in: .whitespaces).isEmpty else { throw ToolError("name is required.") }
            let color = (arguments["color"] as? String).flatMap { ClipboardStore.boardColors.contains($0) ? $0 : nil } ?? "blue"
            let board = store.createBoard(name: name, color: color)
            guard store.boards.contains(where: { $0.id == board.id }) else { throw ToolError("Could not create the pinboard.") }
            return ["id": board.id.uuidString, "name": board.name, "color": board.color, "itemCount": 0]
        case "rename_pinboard":
            let target = try board(arguments, store: store)
            store.renameBoard(id: target.id, name: arguments["name"] as? String ?? "")
            return ["id": target.id.uuidString, "name": store.boards.first { $0.id == target.id }?.name ?? target.name]
        case "delete_pinboard":
            let target = try board(arguments, store: store)
            let deletingItems = arguments["delete_items"] as? Bool == true
            guard arguments["confirm"] as? Bool == true else {
                let items = store.itemsOnlyOnBoard(target.id)
                return ["message": deletingItems
                    ? "This would delete pinboard \"\(target.name)\" and the \(items) item(s) that are on no other pinboard. Call again with confirm: true."
                    : "This would delete pinboard \"\(target.name)\". Its items stay in history. Call again with confirm: true."]
            }
            let deleted = store.deleteBoard(id: target.id, deletingItems: deletingItems)
            return ["deleted": target.id.uuidString, "deletedItems": deleted]
        case "add_item_to_pinboard", "remove_item_from_pinboard":
            let item = try entry(arguments, store: store)
            let target = try board(arguments, store: store)
            if name == "add_item_to_pinboard" { store.pin(entryID: item.id, boardID: target.id) }
            else { store.unpin(entryID: item.id, boardID: target.id) }
            return ["id": target.id.uuidString, "name": target.name,
                    "itemCount": store.entries.filter { $0.pinboardIDs.contains(target.id) }.count]
        case "get_suggestions":
            let front = NSWorkspace.shared.frontmostApplication
            let ids = ClipboardIntelligence.shared.suggestions(for: front, store: store) { _ in }
            // An excluded app or a password field is not named to the client.
            let context = ClipboardIntelligence.shared.lastContext
            guard !context.blocksSuggestions else { return ["app": "", "kind": ClipboardDestinationKind.unknown.rawValue, "items": [Any]()] }
            return ["app": front?.localizedName ?? "", "kind": context.kind.rawValue,
                    "items": ids.compactMap { id in store.visibleEntries().first { $0.id == id } }.map { summary($0, store: store) }]
        default:
            throw ToolError("Unknown tool \(name).")
        }
    }
}
