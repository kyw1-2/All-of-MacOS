import Foundation
import XCTest
@testable import AllOfMacOS

@MainActor
final class MCPEnvelopeTests: XCTestCase {
    func testOnlyWellFormedJSONRPCRequestsAreDispatchable() {
        let valid: [Any] = ["a", 0, -1, 1.0]
        for id in valid {
            if case .request = ClipboardMCPHandler.envelope(["jsonrpc": "2.0", "id": id, "method": "tools/call"]) {} else { XCTFail("valid request refused") }
        }
        let invalid: [Any] = [NSNull(), true, 1.5, ["id"], 9_007_199_254_740_992.0]
        for id in invalid {
            if case .invalid = ClipboardMCPHandler.envelope(["jsonrpc": "2.0", "id": id, "method": "tools/call"]) {} else { XCTFail("invalid request admitted") }
        }
        if case .invalid = ClipboardMCPHandler.envelope(["jsonrpc": "1.0", "id": 1, "method": "tools/call"]) {} else { XCTFail("wrong protocol version admitted") }
        if case .ignore = ClipboardMCPHandler.envelope(["jsonrpc": "2.0", "method": "tools/call"]) {} else { XCTFail("id-less mutation admitted") }
        if case .ignore = ClipboardMCPHandler.envelope(["jsonrpc": "2.0", "id": 1, "result": [:]]) {} else { XCTFail("response should not invoke a tool") }
    }

    func testBridgeTracksOnlyRequestsThatCanBeAnsweredByID() {
        let unanswered = ClipboardMCPBridge.Unanswered()
        for id in 0..<128 { unanswered.add("{\"jsonrpc\":\"1.0\",\"id\":\(id),\"method\":\"tools/call\"}") }
        unanswered.add(#"{"jsonrpc":"2.0","id":null,"method":"ping"}"#)
        unanswered.add(#"{"jsonrpc":"2.0","id":7,"method":"ping","params":[]}"#)
        unanswered.add(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#)
        unanswered.resolve(reply: #"{"jsonrpc":"2.0","id":null,"error":{"code":-32600}}"#)
        XCTAssertTrue(unanswered.drain().isEmpty)
        let one = #"{"jsonrpc":"2.0","id":1,"method":"ping"}"#
        let string = #"{"jsonrpc":"2.0","id":"1","method":"ping"}"#
        unanswered.add(one); unanswered.add(string)
        unanswered.resolve(reply: #"{"jsonrpc":"2.0","id":1,"result":{}}"#)
        XCTAssertEqual(unanswered.drain(), [string])
    }

    func testIdlessOrMalformedCallNeverChangesTheFixtureStore() async {
        let store = ClipboardStore()
        await store.ready()
        let count = store.entries.count
        let initialized = ClipboardMCPHandler.handle(["jsonrpc": "2.0", "id": 1, "method": "initialize",
            "params": ["protocolVersion": "2099-01-01"]], store: store)
        XCTAssertEqual((initialized?["result"] as? [String: Any])?["protocolVersion"] as? String, ClipboardMCPHandler.protocolVersion)
        let older = ClipboardMCPHandler.handle(["jsonrpc": "2.0", "id": 2, "method": "initialize",
            "params": ["protocolVersion": "2024-11-05"]], store: store)
        XCTAssertEqual((older?["result"] as? [String: Any])?["protocolVersion"] as? String, "2024-11-05")
        XCTAssertNotNil(ClipboardMCPHandler.handle(["jsonrpc": "2.0", "id": 3, "method": "ping", "params": NSNull()], store: store)?["result"])
        let call: [String: Any] = ["jsonrpc": "2.0", "method": "tools/call",
            "params": ["name": "create_item", "arguments": ["content": "synthetic MCP envelope test"]] as [String: Any]]
        XCTAssertNil(ClipboardMCPHandler.handle(call, store: store))
        let ignored = await ClipboardMCPHandler.respond(to: call, store: store)
        XCTAssertNil(ignored)
        var malformed = call; malformed["id"] = true
        let refused = await ClipboardMCPHandler.respond(to: malformed, store: store)
        XCTAssertEqual((refused?["error"] as? [String: Any])?["code"] as? Int, -32600)
        XCTAssertEqual(store.entries.count, count)
    }
}
