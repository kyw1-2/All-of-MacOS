import AppKit
import Combine

// 7.27: split out of PaletteAI.swift (one type per file).

/// One line of the CLI's JSON stream, reduced to what the panel shows. Pure.
enum PaletteAIEvent: Equatable {
    case session(String)
    case delta(String)
    case message(String)
    case done(String?)
    case failure(String)
    /// 7.2.2: what the agent is doing now (a command, a file), shown under the answer.
    case activity(String)

    static func parse(_ line: String, provider: PaletteAIProvider) -> [PaletteAIEvent] {
        guard let data = line.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = object["type"] as? String else { return [] }
        switch provider {
        case .claude:
            switch type {
            case "system":
                return (object["subtype"] as? String) == "init" ? (object["session_id"] as? String).map { [.session($0)] } ?? [] : []
            case "stream_event":
                guard let event = object["event"] as? [String: Any], event["type"] as? String == "content_block_delta",
                      let delta = event["delta"] as? [String: Any], delta["type"] as? String == "text_delta",
                      let text = delta["text"] as? String else { return [] }
                return [.delta(text)]
            case "result":
                var events: [PaletteAIEvent] = []
                if let session = object["session_id"] as? String { events.append(.session(session)) }
                if (object["is_error"] as? Bool) == true {
                    events.append(.failure((object["result"] as? String) ?? "Claude Code reported an error."))
                } else {
                    events.append(.done(object["result"] as? String))
                }
                return events
            default:
                return []
            }
        case .dsh:
            switch type {
            case "session":
                return (object["sessionId"] as? String).map { [.session($0)] } ?? []
            case "text":
                // One whole step's text at a time; steps are joined by a blank line.
                return (object["text"] as? String).map { $0.isEmpty ? [] : [.message($0)] } ?? []
            case "tool_call":
                let tool = object["tool"] as? String ?? "tool"
                let input = object["input"] as? [String: Any] ?? [:]
                let detail = (input["command"] ?? input["file_path"] ?? input["path"] ?? input["pattern"] ?? input["query"]) as? String
                return [.activity(detail.map { "\(tool): \(String($0.prefix(80)))" } ?? tool)]
            case "final":
                return [.done(object["text"] as? String)]
            case "error":
                return [.failure((object["message"] as? String) ?? "DeepSeek Harness reported an error.")]
            default:
                return []
            }
        case .codex:
            switch type {
            case "thread.started":
                return (object["thread_id"] as? String).map { [.session($0)] } ?? []
            case "item.completed":
                guard let item = object["item"] as? [String: Any], item["type"] as? String == "agent_message",
                      let text = item["text"] as? String else { return [] }
                return [.message(text)]
            case "turn.completed":
                return [.done(nil)]
            case "error":
                return [.failure((object["message"] as? String) ?? "Codex reported an error.")]
            case "turn.failed":
                let error = object["error"] as? [String: Any]
                return [.failure((error?["message"] as? String) ?? "Codex couldn't finish the turn.")]
            default:
                return []
            }
        }
    }
}
