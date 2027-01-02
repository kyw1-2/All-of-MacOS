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

    func testIdlessOrMalformedCallNeverChangesTheFixtureStore() async {
        let store = ClipboardStore()
        await store.ready()
        let count = store.entries.count
        let initialized = ClipboardMCPHandler.handle(["jsonrpc": "2.0", "id": 1, "method": "initialize",
            "params": ["protocolVersion": "2099-01-01"]], store: store)
        XCTAssertEqual((initialized?["result"] as? [String: Any])?["protocolVersion"] as? String, ClipboardMCPHandler.protocolVersion)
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
