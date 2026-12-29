import XCTest
@testable import AOMCore
@testable import AllOfMacOS

final class AgentAlertTimer913Tests: XCTestCase {
    func testAProcesslessAlertWaitsForExpiryAndTheLastDismissalNeedsNoTimer() throws {
        let start = Date(timeIntervalSince1970: 1800000000)
        var board = AgentBoard()
        XCTAssertNil(AgentAlerts.nextCheck(board, now: start))
        let signal = AgentSignal(state: .done, agent: "fixture", pid: nil)
        board.apply(signal, host: nil, tty: nil, folder: nil, now: start)
        var old = board, previous = 0, current = 0, time = start
        while !old.lines.isEmpty {
            previous += 1
            time.addTimeInterval(10)
            old.prune(now: time, isAlive: { _ in true })
        }
        var scheduled = board
        time = start
        while let next = AgentAlerts.nextCheck(scheduled, now: time) {
            guard current < 100 else { return XCTFail("Timer never stops") }
            current += 1
            time = next
            scheduled.prune(now: time, isAlive: { _ in true })
        }
        XCTAssertTrue(scheduled.lines.isEmpty)
        XCTAssertEqual(current, 1)
        XCTAssertEqual(time.timeIntervalSince(start), AgentBoard.doneLifetime + 1)
        print("PROBE simulated 15-minute done alert checks \(previous) -> \(current)")
        let live = AgentSignal(state: .working, agent: "fixture", pid: 42)
        board.apply(live, host: nil, tty: nil, folder: nil, now: start)
        XCTAssertEqual(AgentAlerts.nextCheck(board, now: start), start.addingTimeInterval(10))
        board.remove(AgentBoard.key(for: live))
        board.remove(AgentBoard.key(for: signal))
        XCTAssertNil(AgentAlerts.nextCheck(board, now: start))
    }
}
