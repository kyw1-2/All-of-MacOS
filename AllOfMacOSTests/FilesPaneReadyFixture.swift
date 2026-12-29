import Combine
import XCTest
@testable import AllOfMacOS

extension XCTestCase {
    /// Subscribe to the current published value as well as future changes;
    /// a pane that already finished must satisfy the expectation immediately.
    @MainActor
    func waitForPaneRead(_ panes: [FilesPaneModel], timeout: TimeInterval = 5) async {
        guard !panes.isEmpty else { return }
        let ready = expectation(description: "Every pane publishes its completed listing")
        ready.expectedFulfillmentCount = panes.count
        let tokens = panes.map { pane in
            pane.$loading.filter { !$0 }.prefix(1).sink { _ in ready.fulfill() }
        }
        defer { tokens.forEach { $0.cancel() } }
        await fulfillment(of: [ready], timeout: timeout)
    }
}
