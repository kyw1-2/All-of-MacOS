import AOMCore
import AppKit
import CryptoKit
import CoreFoundation
import Darwin
import Foundation
import ImageIO

@MainActor
enum ClipboardMCPHandler {
    static let protocolVersion = "2025-06-18"
    /// What is used of the protocol here is the same in each of these.
    static let supportedVersions = ["2024-11-05", "2025-03-26", protocolVersion, "2025-11-25"]

    /// JSON-RPC 2.0 parse error; the id is null because none could be read.
    static let parseError: [String: Any] = ["jsonrpc": "2.0", "id": NSNull(),
                                            "error": ["code": -32700, "message": "Parse error: the request is not a JSON object."]]

    static let invalidRequest: [String: Any] = ["jsonrpc": "2.0", "id": NSNull(),
        "error": ["code": -32600, "message": "Invalid JSON-RPC request envelope."]]

    enum Envelope {
        case request(id: Any, method: String)
        case ignore
        case invalid
    }

    /// MCP requests have a non-null string or integer ID. Notifications and
    /// responses cannot execute a request, and malformed JSON is never sent to
    /// a tool. JSON numbers outside the exactly representable range should use
    /// string IDs, so the reply cannot accidentally identify another request.
    nonisolated static func envelope(_ message: [String: Any]) -> Envelope {
        guard message["jsonrpc"] as? String == "2.0" else { return .invalid }
        let id = message["id"]
        let validID: Bool = {
            if id is String { return true }
            guard let number = id as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return false }
            let value = number.doubleValue
            return value.isFinite && value.rounded(.towardZero) == value && abs(value) <= 9_007_199_254_740_991
        }()
        let hasResult = message["result"] != nil, hasError = message["error"] != nil
        if message["method"] == nil, hasResult != hasError { return .ignore }
        guard let method = message["method"] as? String, !method.isEmpty, !hasResult, !hasError else { return .invalid }
        if let params = message["params"], !(params is [String: Any]), !(params is NSNull) { return .invalid }
        guard let id else { return .ignore }
        guard validID else { return .invalid }
        return .request(id: id, method: method)
    }

    static func handle(_ message: [String: Any], store: ClipboardStore, automationAccess: Bool = false) -> [String: Any]? {
        switch envelope(message) {
        case .ignore: return nil
        case .invalid: return invalidRequest
        case .request(let id, let method): return dispatch(message, id: id, method: method, store: store, automationAccess: automationAccess)
        }
    }

    private static func dispatch(_ message: [String: Any], id: Any, method: String,
                                 store: ClipboardStore, automationAccess: Bool) -> [String: Any] {
        func result(_ value: Any) -> [String: Any] {
            ["jsonrpc": "2.0", "id": id, "result": value]
        }
        switch method {
        case "initialize":
            // A version AOM doesn't know is answered with its own, not echoed.
            let requested = (message["params"] as? [String: Any])?["protocolVersion"] as? String
            return result([
                "protocolVersion": requested.flatMap { supportedVersions.contains($0) ? $0 : nil } ?? protocolVersion,
                "capabilities": ["tools": ["listChanged": false]],
                "serverInfo": ["name": "all-of-macos", "title": "All of MacOS Clipboard",
                               "version": Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1"],
                "instructions": "Search and manage the user's local All of MacOS clipboard history and pinboards. Items that look like secrets are never returned.",
            ])
        case "ping": return result([String: Any]())
        case "tools/list": return result(["tools": tools + (automationAccess ? AutomationMCP.tools : [])])
        case "tools/call":
            let (name, arguments) = tool(in: message)
            return result(reply {
                if name.hasPrefix("automation_") {
                    guard automationAccess else { throw ToolError("Automation access is disabled for this client. Enable it in Clipboard > Intelligence > MCP & AI Tools.") }
                    return try AutomationMCP.call(name, arguments)
                }
                return try call(name, arguments, store: store)
            })
        default:
            return ["jsonrpc": "2.0", "id": id, "error": ["code": -32601, "message": "Method not found: \(method)"]]
        }
    }

    /// 9.3.1: the tools that go through the whole history, open an item's file
    /// or ask another app what has the keyboard. They ran on the main thread,
    /// where a first search read and scanned every item without a verdict.
    static let backgroundTools: Set<String> = ["search", "read_item", "get_suggestions", "copy_to_clipboard"]

    /// `handle`, with those tools' work done away from the main thread.
    static func respond(to message: [String: Any], store: ClipboardStore, automationAccess: Bool = false,
                        shouldCommit: @MainActor () -> Bool = { true }) async -> [String: Any]? {
        switch envelope(message) {
        case .ignore: return nil
        case .invalid: return invalidRequest
        case .request(let id, let method):
            let (name, arguments) = tool(in: message)
            guard method == "tools/call", backgroundTools.contains(name) else {
                return dispatch(message, id: id, method: method, store: store, automationAccess: automationAccess)
            }
            let answer: Result<[String: Any], Error>
            do { answer = .success(try await callInBackground(name, arguments, store: store, shouldCommit: shouldCommit)) } catch { answer = .failure(error) }
            return ["jsonrpc": "2.0", "id": id, "result": reply { try answer.get() }]
        }
    }

    private static func tool(in message: [String: Any]) -> (name: String, arguments: [String: Any]) {
        let params = message["params"] as? [String: Any] ?? [:]
        let name = params["name"] as? String ?? ""
        if name == "search", let raw = params["arguments"], !(raw is NSNull), !(raw is [String: Any]) {
            // Don't turn a malformed filter into an unrestricted search.
            return ("", [:])
        }
        return (name, params["arguments"] as? [String: Any] ?? [:])
    }

    /// A tool's answer, or why there is none, as MCP wants it.
    private static func reply(_ work: () throws -> [String: Any]) -> [String: Any] {
        do {
            let value = try work()
            let data = try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes])
            return ["content": [["type": "text", "text": String(decoding: data, as: UTF8.self)]], "structuredContent": value, "isError": false]
        } catch {
            return ["content": [["type": "text", "text": error.localizedDescription]], "isError": true]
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
                                "after": ["type": "string", "description": "From this day (2026-12-24) or time (ISO-8601) on."], "before": ["type": "string", "description": "Earlier than this day or time."],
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

    /// A date a tool was given: a whole one, with or without fractions of a
    /// second and a time zone, or a day alone ("2026-12-24"), its start here. 9.3.1: only the
    /// first form was read, and any other was as if no date had been given.
    static func date(_ raw: String, calendar: Calendar = .current) -> Date? {
        let raw = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let date = iso.date(from: raw) { return date }
        let other = ISO8601DateFormatter()
        other.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = other.date(from: raw) { return date }
        // Without a time zone it is the time here.
        other.timeZone = calendar.timeZone
        other.formatOptions = [.withFullDate, .withTime, .withDashSeparatorInDate, .withColonSeparatorInTime]
        return other.date(from: raw) ?? ClipboardSearchQuery.date(from: raw, calendar: calendar)
    }

    /// What `search` was asked for. 9.3.1: an unknown type, date or pinboard
    /// is an error; each was left out without a word, and what came back was
    /// the whole history as if it all matched.
    struct Search: Sendable {
        var query = ""
        var kind: ClipboardEntry.Kind?
        var board: UUID?
        var after: Date?
        var before: Date?
        var limit = 20

        @MainActor
        init(_ arguments: [String: Any], store: ClipboardStore) throws {
            for key in ["query", "type", "app", "pinboard_id", "after", "before"] {
                // Some clients send null for a filter they leave out.
                if let value = arguments[key], !(value is NSNull), !(value is String) { throw ToolError("\(key) must be text.") }
            }
            if let limit = arguments["limit"], !(limit is NSNull), !(limit is Int) { throw ToolError("limit must be an integer.") }
            query = arguments["query"] as? String ?? ""
            if let app = arguments["app"] as? String, !app.isEmpty {
                // First, so that a quotation mark left open in the query can't take it in.
                query = "from:\"\(app.replacingOccurrences(of: "\"", with: ""))\" " + query
            }
            if let raw = arguments["type"] as? String, !raw.isEmpty {
                guard let kind = ClipboardSearchQuery.kind(named: raw) else {
                    throw ToolError("Unknown type \(ClipboardMCPHandler.safeLabel(raw)). Use text, link, image, file or color.")
                }
                self.kind = kind
            }
            if let raw = arguments["pinboard_id"] as? String, !raw.isEmpty { board = try ClipboardMCPHandler.board(arguments, store: store).id }
            after = try Self.bound("after", arguments)
            before = try Self.bound("before", arguments)
            limit = min(100, max(1, arguments["limit"] as? Int ?? 20))
        }

        @MainActor
        private static func bound(_ key: String, _ arguments: [String: Any]) throws -> Date? {
            guard let raw = arguments[key] as? String, !raw.isEmpty else { return nil }
            guard let date = ClipboardMCPHandler.date(raw) else {
                throw ToolError("\(key) isn't a date. Use 2026-12-24 or 2026-12-24T09:00:00Z.")
            }
            return date
        }

        func asksForContent(boards: [ClipboardPinboard]) -> Bool { ClipboardSearchQuery(query, boards: boards).hasContentTerms }

        /// Pure: what is found, newest first. A match on a hidden item's content
        /// would tell the client what it holds, one guess at a time; such items
        /// answer to metadata only.
        func matches(in entries: [ClipboardEntry], boards: [ClipboardPinboard],
                     isSecret: @escaping (ClipboardEntry) -> Bool) -> [ClipboardEntry] {
            let search = ClipboardSearchQuery(query, boards: boards), asksForContent = search.hasContentTerms
            let found = entries.filter { entry in
                if let kind, entry.kind != kind { return false }
                if let board, !entry.pinboardIDs.contains(board) { return false }
                if let after, entry.lastCopiedAt < after { return false }
                if let before, entry.lastCopiedAt >= before { return false }
                guard search.matches(entry, boards: boards, contentHidden: isSecret) else { return false }
                return !(asksForContent && isSecret(entry))
            }
            return ClipboardStore.ordered(found, board: board, boards: boards)
        }
    }

    /// Every representation, at any length, in every kind (audit PA-03):
    /// `itemClass` runs the outbound scanner, and its cache is keyed by the
    /// whole content (PA-04).
    static func isSecret(_ entry: ClipboardEntry) -> Bool {
        ClipboardIntelligence.shared.itemClass(entry) == .secret || containsToken(entry)
    }

    nonisolated private static func containsToken(_ entry: ClipboardEntry) -> Bool {
        ClipboardMCPTool.containsToken(entry.title) || ClipboardMCPTool.containsToken(entry.text ?? "")
            || ClipboardMCPTool.containsToken(entry.recognizedText ?? "")
    }

    private static func safeLabel(_ text: String) -> String {
        ClipboardSecretScanner.containsAISecret(inText: text) ? ClipboardSecretScanner.placeholder : text
    }

    static func summary(_ entry: ClipboardEntry, store: ClipboardStore) -> [String: Any] {
        let preview = String(entry.previewText.prefix(240))
        // The strings about to leave are checked once more, uncached.
        let secret = isSecret(entry) || ClipboardSecretScanner.containsAISecret(inText: entry.title)
            || ClipboardSecretScanner.containsAISecret(inText: preview)
        var item: [String: Any] = [
            "id": entry.id.uuidString, "type": entry.kind.rawValue,
            "title": secret ? "Hidden secret" : entry.title,
            "preview": secret ? ClipboardSecretScanner.placeholder : preview,
            "timestamp": iso.string(from: entry.lastCopiedAt),
            "pinboards": store.boards.filter { entry.pinboardIDs.contains($0.id) }.map { safeLabel($0.name) },
        ]
        if let app = entry.sourceName ?? entry.sourceBundleID { item["app"] = safeLabel(app) }
        return item
    }

    /// The final check of a `read_item` reply: every string in it, whole.
    static func replyContainsSecret(_ value: [String: Any]) -> Bool {
        for key in ["title", "preview", "content", "recognized_text"] {
            if let text = value[key] as? String, ClipboardSecretScanner.containsAISecret(inText: text) { return true }
        }
        return (value["files"] as? [String])?.contains(where: ClipboardSecretScanner.containsAISecret(inText:)) == true
    }

    // Expiry and the store's periodic trim need not happen at the same time.
    private static func visible(in store: ClipboardStore) -> [ClipboardEntry] {
        let now = Date()
        return store.visibleEntries().filter { !$0.hasExpired(at: now) }
    }

    private static func entry(_ arguments: [String: Any], store: ClipboardStore, key: String = "id") throws -> ClipboardEntry {
        guard let raw = arguments[key] as? String, let id = UUID(uuidString: raw),
              // 8.9 (R-242): an item in a locked pinboard is never given to MCP.
              let entry = visible(in: store).first(where: { $0.id == id }) else {
            throw ToolError("No clipboard item found with id \(safeLabel(arguments[key] as? String ?? "(missing)")). Use search to find ids.")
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

    // NSNumber also bridges JSON 1 to true. Only a JSON boolean grants deletion.
    private static func confirmed(_ value: Any?) -> Bool {
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return false }
        return number.boolValue
    }

    static func call(_ name: String, _ arguments: [String: Any], store: ClipboardStore) throws -> [String: Any] {
        switch name {
        case "search":
            let search = try Search(arguments, store: store)
            // 8.9 (R-242): never what is in a locked pinboard.
            return found(search.matches(in: visible(in: store), boards: store.boards, isSecret: { isSecret($0) }), search, store: store)
        case "read_item":
            let item = try entry(arguments, store: store)
            return try read(item, size: item.kind == .image ? imageSize(item) : nil, store: store)
        case "create_item":
            guard let content = arguments["content"] as? String, !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw ToolError("content must be non-empty text.")
            }
            let target: ClipboardPinboard?
            if let raw = arguments["pinboard_id"], !(raw is NSNull) {
                target = try board(arguments, store: store)
            } else { target = nil }
            guard let created = store.createTextItem(content) else { throw ToolError(store.lastError ?? "Couldn't create the item.") }
            if let title = arguments["title"] as? String, !title.isEmpty { store.rename(entryID: created.id, title: title) }
            if let target { store.pin(entryID: created.id, boardID: target.id) }
            return summary(store.entries.first { $0.id == created.id } ?? created, store: store)
        case "update_item":
            let item = try entry(arguments, store: store)
            if let content = arguments["content"] as? String {
                guard [.text, .link, .color].contains(item.kind) else { throw ToolError("Only text, link and color items can be edited.") }
                // 9.3.1: nothing in it emptied the item, and more than fits was dropped without a word.
                guard !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      content.utf8.count <= ClipboardStore.maximumEntryBytes else {
                    throw ToolError("content must be non-empty text of 20 MB at most. To remove an item, use delete_item.")
                }
                store.editText(entryID: item.id, text: content)
            }
            if let title = arguments["title"] as? String { store.rename(entryID: item.id, title: title) }
            return summary(store.entries.first { $0.id == item.id } ?? item, store: store)
        case "delete_item":
            let item = try entry(arguments, store: store)
            guard confirmed(arguments["confirm"]) else {
                return ["preview": summary(item, store: store),
                        "message": "This would delete this item from history and its pinboards, for good. Call again with confirm: true to delete."]
            }
            store.delete(entryIDs: [item.id])
            return ["deleted": item.id.uuidString]
        case "copy_to_clipboard":
            let item = try entry(arguments, store: store)
            guard !isSecret(item) else { throw ToolError("Secrets are not copied on behalf of AI tools. Paste it yourself from the clipboard panel.") }
            guard try store.write(entryIDs: [item.id], plainText: arguments["plain_text"] as? Bool ?? false) else {
                throw ToolError("Couldn't write to the clipboard.")
            }
            return ["copied": item.id.uuidString]
        case "list_pinboards":
            let entries = visible(in: store)
            return ["pinboards": store.boards.filter { $0.isLocked != true }.map { board in
                ["id": board.id.uuidString, "name": safeLabel(board.name), "color": board.color,
                 "itemCount": entries.filter { $0.pinboardIDs.contains(board.id) }.count] as [String: Any]
            }]
        case "create_pinboard":
            guard let name = arguments["name"] as? String, !name.trimmingCharacters(in: .whitespaces).isEmpty else { throw ToolError("name is required.") }
            let color = (arguments["color"] as? String).flatMap { ClipboardStore.boardColors.contains($0) ? $0 : nil } ?? "blue"
            let board = store.createBoard(name: name, color: color)
            guard store.boards.contains(where: { $0.id == board.id }) else { throw ToolError("Couldn't create the pinboard.") }
            return ["id": board.id.uuidString, "name": safeLabel(board.name), "color": board.color, "itemCount": 0]
        case "rename_pinboard":
            let target = try board(arguments, store: store)
            store.renameBoard(id: target.id, name: arguments["name"] as? String ?? "")
            return ["id": target.id.uuidString, "name": safeLabel(store.boards.first { $0.id == target.id }?.name ?? target.name)]
        case "delete_pinboard":
            let target = try board(arguments, store: store)
            let deletingItems = confirmed(arguments["delete_items"])
            guard confirmed(arguments["confirm"]) else {
                let items = store.itemsOnlyOnBoard(target.id)
                return ["message": deletingItems
                    ? "This would delete pinboard \"\(safeLabel(target.name))\" and the \(items) item(s) that are on no other pinboard. Call again with confirm: true."
                    : "This would delete pinboard \"\(safeLabel(target.name))\". Its items stay in history. Call again with confirm: true."]
            }
            let deleted = store.deleteBoard(id: target.id, deletingItems: deletingItems)
            return ["deleted": target.id.uuidString, "deletedItems": deleted]
        case "add_item_to_pinboard", "remove_item_from_pinboard":
            let item = try entry(arguments, store: store)
            let target = try board(arguments, store: store)
            if name == "add_item_to_pinboard" { store.pin(entryID: item.id, boardID: target.id) }
            else { store.unpin(entryID: item.id, boardID: target.id) }
            return ["id": target.id.uuidString, "name": safeLabel(target.name),
                    "itemCount": visible(in: store).filter { $0.pinboardIDs.contains(target.id) }.count]
        default:
            throw ToolError("Unknown tool \(safeLabel(name)).")
        }
    }

    private static func callInBackground(_ name: String, _ arguments: [String: Any], store: ClipboardStore,
                                         shouldCommit: @MainActor () -> Bool) async throws -> [String: Any] {
        switch name {
        case "copy_to_clipboard":
            let item = try entry(arguments, store: store)
            let version = store.clipboardVersion
            await ClipboardIntelligence.shared.classifyInBackground([item])
            try Task.checkCancellation()
            let current = try entry(arguments, store: store)
            guard current.contentVersion == item.contentVersion else { throw ToolError("The item changed. Read it again.") }
            guard !isSecret(current) else { throw ToolError("Secrets are not copied on behalf of AI tools. Paste it yourself from the clipboard panel.") }
            guard shouldCommit(), version == store.clipboardVersion else { throw ClipboardStore.StoreError.cannotWrite }
            _ = try await store.writeAsync(entryIDs: [item.id], plainText: arguments["plain_text"] as? Bool ?? false) {
                guard let live = try? entry(arguments, store: store), live.contentVersion == item.contentVersion,
                      !isSecret(live) else { return false }
                return shouldCommit()
            }
            return ["copied": item.id.uuidString]
        case "search":
            let search = try Search(arguments, store: store)
            let entries = visible(in: store), boards = store.boards, classOf = ClipboardIntelligence.shared.verdictLookup()
            let matches = await Task.detached(priority: .userInitiated) {
                search.matches(in: entries, boards: boards) { classOf($0) == .secret || containsToken($0) }
            }.value
            await ClipboardIntelligence.shared.classifyInBackground(Array(matches.prefix(search.limit)))
            // 9.6.2: as it is now. What was deleted, edited or locked away while
            // it was looked for is neither told nor counted.
            let current = stillShown(matches, asksForContent: search.asksForContent(boards: store.boards),
                                     store: store, searchedBoards: boards)
            return found(current, search, store: store)
        case "read_item":
            let item = try entry(arguments, store: store)
            await ClipboardIntelligence.shared.classifyInBackground([item])
            var size: CGSize?
            if item.kind == .image { size = await Task.detached(priority: .userInitiated) { imageSize(item) }.value }
            // Deleted, edited or locked away while it was read.
            let current = try entry(arguments, store: store)
            guard current.contentVersion == item.contentVersion else {
                throw ToolError("The item changed. Read it again.")
            }
            return try read(current, size: size, store: store)
        case "get_suggestions":
            let front = NSWorkspace.shared.frontmostApplication
            let (ids, context) = await ClipboardIntelligence.shared.suggestions(for: ClipboardSuggestionTarget(front), store: store)
            // An excluded app or a password field is not named to the client.
            guard !context.blocksSuggestions else { return ["app": "", "kind": ClipboardDestinationKind.unknown.rawValue, "items": [Any]()] }
            let available = visible(in: store)
            return ["app": front?.localizedName ?? "", "kind": context.kind.rawValue,
                    "items": ids.compactMap { id in available.first { $0.id == id } }.map { summary($0, store: store) }]
        default:
            return try call(name, arguments, store: store)
        }
    }

    /// The matches that are still to be seen, unchanged, in the order they were
    /// found. One that turned out to be a secret answers to metadata only.
    static func stillShown(_ matches: [ClipboardEntry], asksForContent: Bool, store: ClipboardStore,
                           searchedBoards: [ClipboardPinboard]? = nil) -> [ClipboardEntry] {
        // Pinning, renaming, editing a note and copying again do not change
        // contentVersion. All of them can invalidate a search predicate.
        var changedBoards = Set<UUID>()
        if let searchedBoards, searchedBoards != store.boards {
            let names = Dictionary(store.boards.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
            for board in searchedBoards where names[board.id] != board.name { changedBoards.insert(board.id) }
        }
        let now = Dictionary(visible(in: store).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return matches.compactMap { match in
            guard let item = now[match.id], item.looksLike(match),
                  item.pinboardIDs.isDisjoint(with: changedBoards),
                  !(asksForContent && isSecret(item)) else { return nil }
            return item
        }
    }

    private static func found(_ matches: [ClipboardEntry], _ search: Search, store: ClipboardStore) -> [String: Any] {
        ["items": matches.prefix(search.limit).map { summary($0, store: store) }, "total": matches.count]
    }

    private static func read(_ item: ClipboardEntry, size: CGSize?, store: ClipboardStore) throws -> [String: Any] {
        let refusal = "This item looks like a password, token or key and is not shared with AI tools."
        guard !isSecret(item) else { throw ToolError(refusal) }
        var value = summary(item, store: store)
        if let text = item.text { value["content"] = String(text.prefix(100_000)) }
        if !item.fileURLs.isEmpty { value["files"] = item.fileURLs.map(\.path) }
        if item.kind == .image {
            if let size { value["image"] = ["width": Int(size.width), "height": Int(size.height)] }
            if let ocr = item.recognizedText { value["recognized_text"] = String(ocr.prefix(50_000)) }
        }
        guard !replyContainsSecret(value) else { throw ToolError(refusal) }
        return value
    }

    /// Of an item's picture in pixels, from its header.
    nonisolated static func imageSize(_ item: ClipboardEntry) -> CGSize? {
        guard let data = item.imageData(caching: false), !data.isEmpty, let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return CGSize(width: width, height: height)
    }
}
