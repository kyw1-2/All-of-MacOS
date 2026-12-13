import AppKit
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 7.0 "Craft & Fluidity": native AI beside the CLI agents, the launcher's
/// pieces and the recipe view.
final class AOM70AITests: XCTestCase {
    func testStreamPayloadLinesAndStopNotices() {
        // Shapes from the Messages API stream (event: … / data: …).
        XCTAssertEqual(AOMAISSE.payload("data: {\"type\":\"ping\"}"), "{\"type\":\"ping\"}")
        XCTAssertNil(AOMAISSE.payload("event: content_block_delta"))
        XCTAssertNil(AOMAISSE.payload(""))
        XCTAssertEqual(AOMAISSE.stopNotice("refusal"), "The model declined to answer this.")
        XCTAssertNil(AOMAISSE.stopNotice("end_turn"))
    }

    func testErrorMessagesFromErrorBodies() {
        XCTAssertEqual(AOMAISSE.errorMessage(#"{"error":{"type":"x","message":"model not found"}}"#, status: 404), "model not found")
        XCTAssertTrue(AOMAISSE.errorMessage("", status: 401).contains("401"))
    }

    // 7.38 (review): recorded streams go through the readers the app streams
    // with. The test-only decoder these lines were checked against is gone,
    // and with it the check that the app's own code reads them.
    func testAnthropicStreamThroughTheAppsReader() throws {
        var reader = AOMAIClient.AnthropicStreamReader()
        var pieces: [AOMAIPiece] = []
        let lines = [
            "event: message_start",
            #"data: {"type":"message_start","message":{"id":"msg_1","role":"assistant"}}"#,
            #"data: {"type":"content_block_start","index":0,"content_block":{"type":"thinking","thinking":""}}"#,
            #"data: {"type":"content_block_delta","index":0,"delta":{"type":"thinking_delta","thinking":"Let me "}}"#,
            #"data: {"type":"content_block_delta","index":0,"delta":{"type":"thinking_delta","thinking":"check."}}"#,
            #"data: {"type":"content_block_delta","index":0,"delta":{"type":"signature_delta","signature":"sig"}}"#,
            #"data: {"type":"content_block_start","index":1,"content_block":{"type":"text","text":""}}"#,
            #"data: {"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"Hi"}}"#,
            #"data: {"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":" there"}}"#,
            #"data: {"type":"content_block_start","index":2,"content_block":{"type":"tool_use","id":"toolu_1","name":"search","input":{}}}"#,
            #"data: {"type":"content_block_delta","index":2,"delta":{"type":"input_json_delta","partial_json":"{\"q\":"}}"#,
            #"data: {"type":"content_block_delta","index":2,"delta":{"type":"input_json_delta","partial_json":"\"aom\"}"}}"#,
            #"data: {"type":"message_delta","delta":{"stop_reason":"tool_use"},"usage":{}}"#,
            "data: not json",
            #"data: {"type":"message_stop"}"#,
            #"data: {"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"after the stop"}}"#,
        ]
        var stoppedAt: Int?
        for (number, line) in lines.enumerated() where stoppedAt == nil {
            if try !reader.read(line, yield: { pieces.append($0) }) { stoppedAt = number }
        }
        XCTAssertEqual(stoppedAt, lines.count - 2, "message_stop ends the turn")
        XCTAssertEqual(pieces, [.thinking, .text("Hi"), .text(" there")], "one “thinking” per stretch of reasoning")
        let turn = reader.finished()
        XCTAssertEqual(turn.text, "Hi there")
        XCTAssertEqual(turn.stopReason, "tool_use")
        XCTAssertEqual(turn.thinking.map { $0.text }, ["Let me check."])
        XCTAssertEqual(turn.thinking.map { $0.signature }, ["sig"])
        XCTAssertEqual(turn.calls.map(\.id), ["toolu_1"])
        XCTAssertEqual(turn.calls.first?.name, "search")
        XCTAssertEqual(turn.calls.first?.rawArguments, #"{"q":"aom"}"#)
        XCTAssertEqual(turn.calls.first?.arguments["q"] as? String, "aom")

        var refused = AOMAIClient.AnthropicStreamReader()
        let goesOn = try refused.read(#"data: {"type":"message_delta","delta":{"stop_reason":"refusal"},"usage":{}}"#, yield: { _ in })
        XCTAssertTrue(goesOn, "a stop reason is not yet the end")
        XCTAssertEqual(AOMAISSE.stopNotice(refused.finished().stopReason), "The model declined to answer this.")
        var failing = AOMAIClient.AnthropicStreamReader()
        do {
            _ = try failing.read(#"data: {"type":"error","error":{"type":"overloaded_error","message":"Overloaded"}}"#, yield: { _ in })
            XCTFail("an error event ends the turn with its message")
        } catch {
            XCTAssertEqual((error as? AOMAIError)?.message, "Overloaded")
        }
    }

    func testChatCompletionsStreamThroughTheAppsReader() throws {
        var reader = AOMAIClient.OpenAIStreamReader()
        var pieces: [AOMAIPiece] = []
        let lines = [
            #"data: {"choices":[{"index":0,"delta":{"reasoning_content":"hm"}}]}"#,
            #"data: {"choices":[{"index":0,"delta":{"reasoning_content":"m"}}]}"#,
            #"data: {"choices":[{"index":0,"delta":{"content":"Hel"}}]}"#,
            #"data: {"choices":[{"index":0,"delta":{"content":"lo"}}]}"#,
            #"data: {"choices":[{"index":0,"delta":{"tool_calls":[{"index":0,"id":"call_1","function":{"name":"read_","arguments":"{\"pa"}}]}}]}"#,
            #"data: {"choices":[{"index":0,"delta":{"tool_calls":[{"index":0,"function":{"name":"file","arguments":"th\":\"/a\"}"}}]}}]}"#,
            #"data: {"choices":[{"index":0,"delta":{},"finish_reason":"length"}]}"#,
            ": keep-alive",
            "data: [DONE]",
            #"data: {"choices":[{"index":0,"delta":{"content":" after done"}}]}"#,
        ]
        var stopped = false
        for line in lines where !stopped {
            stopped = try !reader.read(line, yield: { pieces.append($0) })
        }
        XCTAssertTrue(stopped, "[DONE] ends the turn")
        XCTAssertEqual(pieces, [.thinking, .text("Hel"), .text("lo")])
        let turn = reader.finished()
        XCTAssertEqual(turn.text, "Hello", "nothing after [DONE]")
        XCTAssertEqual(turn.stopReason, "length")
        XCTAssertEqual(AOMAISSE.stopNotice(turn.stopReason), "The answer reached its length limit.")
        XCTAssertEqual(turn.calls.map(\.name), ["read_file"])
        XCTAssertEqual(turn.calls.first?.id, "call_1")
        XCTAssertEqual(turn.calls.first?.rawArguments, #"{"path":"/a"}"#)
        XCTAssertEqual(turn.calls.first?.arguments["path"] as? String, "/a")

        var failing = AOMAIClient.OpenAIStreamReader()
        do {
            _ = try failing.read(#"data: {"error":{"message":"Invalid key"}}"#, yield: { _ in })
            XCTFail("an error body ends the turn with its message")
        } catch {
            XCTAssertEqual((error as? AOMAIError)?.message, "Invalid key")
        }
    }

    func testAnthropicBodyUsesEffortAndFallbacksOnlyWhereSupported() {
        let turns = [AOMAITurn(role: .user, text: "Hi")]
        let opus = AOMAIClient.anthropicBody(model: "claude-opus-5-5", system: "S", turns: turns, effort: .low, firstParty: true)
        XCTAssertEqual((opus.body["output_config"] as? [String: String])?["effort"], "low")
        XCTAssertEqual(opus.body["fallbacks"] as? String, "default")
        XCTAssertEqual(opus.betas, ["server-side-fallback-2026-07-01"])
        XCTAssertEqual(opus.body["stream"] as? Bool, true)
        XCTAssertNil(opus.body["temperature"], "sampling parameters are rejected on the 2026-10-21 API")
        let haiku = AOMAIClient.anthropicBody(model: "claude-haiku-5-5", system: "S", turns: turns, effort: .medium, firstParty: true)
        XCTAssertNotNil(haiku.body["output_config"])
        XCTAssertNil(haiku.body["fallbacks"], "Haiku has no server-side fallback")
        let proxy = AOMAIClient.anthropicBody(model: "claude-haiku-5-5", system: "S", turns: turns, effort: .low, firstParty: false)
        XCTAssertNil(proxy.body["output_config"], "a local router gets the plain request")
        XCTAssertTrue(proxy.betas.isEmpty)
        let old = AOMAIClient.anthropicBody(model: "claude-sonnet-4-5", system: "S", turns: turns, effort: .low, firstParty: true)
        XCTAssertNil(old.body["output_config"])
        let messages = opus.body["messages"] as? [[String: String]]
        XCTAssertEqual(messages?.first?["role"], "user")
        XCTAssertEqual(AOMAIClient.endpoint("http://127.0.0.1:8082/", "/v1/messages")?.absoluteString, "http://127.0.0.1:8082/v1/messages")
    }

    func testOpenAIBodyLeadsWithTheSystemMessage() {
        let body = AOMAIClient.openAIBody(model: "deepseek-chat", system: "S", turns: [AOMAITurn(role: .user, text: "Q")])
        let messages = body["messages"] as? [[String: String]]
        XCTAssertEqual(messages?.map { $0["role"] ?? "" }, ["system", "user"])
    }

    func testModelRefsAndListedModels() {
        XCTAssertEqual(AOMAIModelRef(key: "anthropic:claude-opus-5-5"), AOMAIModelRef(provider: .anthropic, model: "claude-opus-5-5"))
        XCTAssertEqual(AOMAIModelRef(key: "ollama:llama3.2:3b")?.model, "llama3.2:3b", "model names may contain colons")
        XCTAssertNil(AOMAIModelRef(key: "nope:x"))
        XCTAssertNil(AOMAIModelRef(key: "apple:"))
        let data = Data(#"{"data":[{"id":"gpt-5","object":"model"},{"id":"text-embedding-3-small"},{"id":"claude-opus-5-5","display_name":"Claude Opus 5.5"}]}"#.utf8)
        let models = AOMAIClient.parseModels(data, provider: .openAI)
        XCTAssertEqual(models.map(\.id), ["gpt-5", "claude-opus-5-5"])
        XCTAssertEqual(models.last?.title, "Claude Opus 5.5")
    }

    func testCLIAgentsStayBesideTheModels() {
        XCTAssertTrue(AOMAIProvider.claudeCode.isAgent)
        XCTAssertTrue(AOMAIProvider.codex.isAgent)
        XCTAssertFalse(AOMAIProvider.claudeCode.suggestedModels.isEmpty)
        XCTAssertTrue(AOMAIProvider.localProxy.isAnthropicCompatible)
        XCTAssertFalse(AOMAIProvider.localProxy.needsKey, "the :8082 router needs no key")
        XCTAssertEqual(AOMAIProvider.localProxy.defaultBaseURL, "http://127.0.0.1:8082")
    }

    func testShellEnvironmentParsing() {
        let parsed = AOMAIConfig.parseEnvironment("OPENAI_API_KEY=sk-1\0ANTHROPIC_API_KEY=\0OPENAI_BASE_URL=https://x/v1\0junk\0")
        XCTAssertEqual(parsed, ["OPENAI_API_KEY": "sk-1", "OPENAI_BASE_URL": "https://x/v1"])
        XCTAssertEqual(AOMAIKeychain.masked("sk-abcdefgh1234"), "sk-…1234")
        XCTAssertEqual(AOMAIKeychain.masked("short"), "•••••")
    }

    func testTurnsAlternateAndStartWithTheUser() {
        let turns = PaletteAIChat.alternating([
            AOMAITurn(role: .assistant, text: "stray"), AOMAITurn(role: .user, text: "a"),
            AOMAITurn(role: .user, text: "b"), AOMAITurn(role: .assistant, text: "c"),
        ])
        XCTAssertEqual(turns, [AOMAITurn(role: .user, text: "a\n\nb"), AOMAITurn(role: .assistant, text: "c")])
    }

    func testOnDevicePromptFoldsRecentTurns() {
        XCTAssertEqual(AOMAppleIntelligence.prompt([AOMAITurn(role: .user, text: "Hi")]), "Hi")
        let prompt = AOMAppleIntelligence.prompt([AOMAITurn(role: .user, text: "Q1"), AOMAITurn(role: .assistant, text: "A1"),
                                                  AOMAITurn(role: .user, text: "Q2")])
        XCTAssertTrue(prompt.contains("User: Q1"))
        XCTAssertTrue(prompt.hasSuffix("User: Q2"))
    }

    func testWarmClaudeCodeSessionArguments() {
        let args = PaletteAgentSession.arguments(model: "sonnet", system: "Be brief.", resume: "abc")
        XCTAssertTrue(zip(args, args.dropFirst()).contains { $0 == ("--input-format", "stream-json") }, "questions arrive on stdin")
        XCTAssertTrue(zip(args, args.dropFirst()).contains { $0 == ("--permission-mode", "plan") }, "read-only in the launcher")
        XCTAssertTrue(args.contains("--strict-mcp-config"))
        XCTAssertTrue(zip(args, args.dropFirst()).contains { $0 == ("--model", "sonnet") })
        XCTAssertEqual(args.suffix(2), ["--resume", "abc"])
        XCTAssertFalse(PaletteAgentSession.arguments(model: "default", system: "", resume: nil).contains("--model"))
        XCTAssertFalse(args.contains { $0.contains("dangerously") })
        let line = PaletteAgentSession.inputLine("안녕")
        XCTAssertEqual(line.last, 0x0A)
        let object = try? JSONSerialization.jsonObject(with: line.dropLast()) as? [String: Any]
        XCTAssertEqual(object?["type"] as? String, "user")
    }
}

final class AOM70LauncherTests: XCTestCase {
    func testMarkdownBlocks() {
        let text = """
        # Title
        Some **bold** text
        continues here.

        - one
        - two
        1. first
        2. second
        > quoted

        | A | B |
        |---|:-:|
        | 1 | 2 |
        ```swift
        let x = 1
        ```
        ---
        ```bash
        echo streaming
        """
        let blocks = AOMMarkdown.parse(text)
        XCTAssertEqual(blocks[0], .heading(level: 1, text: "Title"))
        XCTAssertEqual(blocks[1], .paragraph("Some **bold** text\ncontinues here."))
        XCTAssertEqual(blocks[2], .list(ordered: false, items: ["one", "two"]))
        XCTAssertEqual(blocks[3], .list(ordered: true, items: ["first", "second"]))
        XCTAssertEqual(blocks[4], .quote("quoted"))
        XCTAssertEqual(blocks[5], .table(rows: [["A", "B"], ["1", "2"]]), "the separator row is dropped")
        XCTAssertEqual(blocks[6], .code(language: "swift", text: "let x = 1"))
        XCTAssertEqual(blocks[7], .rule)
        XCTAssertEqual(blocks[8], .code(language: "bash", text: "echo streaming"), "an open fence runs to the end while streaming")
        XCTAssertEqual(AOMMarkdown.parse("#hashtag"), [.paragraph("#hashtag")])
    }

    func testWindowLayoutPreviewTargets() {
        XCTAssertEqual(AOMLauncherWindowDetail.target(for: "window.left"), CGRect(x: 0, y: 0, width: 0.5, height: 1))
        XCTAssertEqual(AOMLauncherWindowDetail.target(for: "window.bottomRight"), CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5))
        XCTAssertEqual(AOMLauncherWindowDetail.target(for: "window.rightTwoThirds")?.width ?? 0, 2.0 / 3.0, accuracy: 0.0001)
        XCTAssertNil(AOMLauncherWindowDetail.target(for: "window.pinFront"))
    }

    func testClipDetailSpotsCode() {
        XCTAssertTrue(AOMLauncherClipDetail.looksLikeCode("func a() {\n    return 1\n}"))
        XCTAssertFalse(AOMLauncherClipDetail.looksLikeCode("Dear team,\nThanks for the notes."))
        XCTAssertFalse(AOMLauncherClipDetail.looksLikeCode("one line"))
    }

    func testModelPickerRouteIsSearchable() {
        XCTAssertEqual(PaletteRoute.aiModels.title, "Choose Model")
        XCTAssertTrue(PaletteRoute.aiModels.isSearchable)
        XCTAssertEqual(PaletteRoute.ai.placeholder, "Ask anything…")
    }

    func testLauncherInkIsDarkerThanTheSystemTertiaryLabel() {
        // Launcher text over glass (7.0): the tertiary ink stays readable.
        let ink = NSColor(AOMCraftColor.inkTertiary)
        let resolved = NSAppearance(named: .aqua).map { appearance -> NSColor in
            var color = ink
            appearance.performAsCurrentDrawingAppearance { color = ink.usingColorSpace(.sRGB) ?? ink }
            return color
        }
        XCTAssertGreaterThanOrEqual(resolved?.alphaComponent ?? 0, 0.45)
    }
}

final class AOM70AutomationTests: XCTestCase {
    func testRecipeStepsNestBranchesAndCarryTheLastRun() {
        var branch = TriggerAction(actionType: .ifElse)
        branch.parameters.children = [TriggerAction(actionType: .maximizeWindow)]
        branch.parameters.elseChildren = [TriggerAction(actionType: .snapWindowLeft)]
        var off = TriggerAction(actionType: .snapWindowRight)
        off.isEnabled = false
        let steps = ModernGesturesWorkspace.recipeSteps([TriggerAction(actionType: .maximizeWindow), branch, off],
                                                        runState: .succeeded(Date()))
        XCTAssertEqual(steps.map(\.index), [1, 2, 5])
        XCTAssertTrue(steps[1].isBranchContainer)
        XCTAssertEqual(steps[1].thenChildren.map(\.index), [3])
        XCTAssertEqual(steps[1].elseChildren.map(\.index), [4])
        // 7.53.7 (A25): the run proves only the whole run's result; no step
        // (and neither branch of the If) is marked as having succeeded.
        XCTAssertEqual(steps[0].runStatus, .idle)
        XCTAssertEqual(steps[1].thenChildren[0].runStatus, .idle)
        XCTAssertEqual(steps[1].elseChildren[0].runStatus, .idle)
        XCTAssertEqual(ModernGesturesWorkspace.recipeRunSummary(.succeeded(Date())), "Last run finished")
        XCTAssertEqual(steps[2].runStatus, .idle, "a step that is off didn't run")
        XCTAssertEqual(steps[2].subtitle, "Off")
    }
}
