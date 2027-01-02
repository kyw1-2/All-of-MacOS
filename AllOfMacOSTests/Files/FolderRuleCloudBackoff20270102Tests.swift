import XCTest
@testable import AOMCore

final class FolderRuleCloudBackoff20270102Tests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_700_000_000)

    private func placeholder() -> FolderRuleFileInfo {
        var item = FolderRuleFileInfo(url: URL(fileURLWithPath: "/fixture/remote-only.pdf"), device: 1, inode: 42)
        item.isCloudOnly = true
        return item
    }

    func testRepeatedFolderEventsDoNotResendFailedOrAcceptedRequestUntilDue() {
        var requests = FolderRuleCloudRequests()
        var config = FolderRulesConfig(isEnabled: true)
        config.cloudFiles = .download
        let item = placeholder()
        var calls = 0
        var providerFails = true
        func download(_ url: URL) throws {
            XCTAssertEqual(url, item.url)
            calls += 1
            if providerFails { throw FolderRuleFailure("Provider unavailable") }
        }

        XCTAssertEqual(requests.observe(item, policy: config.cloudFiles, now: start, download: download),
                       .failed("Provider unavailable", after: 5))
        for _ in 0..<100 {
            XCTAssertEqual(requests.observe(item, policy: config.cloudFiles, now: start.addingTimeInterval(1), download: download),
                           .failed("Provider unavailable", after: 4))
        }
        XCTAssertEqual(calls, 1)
        providerFails = false
        XCTAssertEqual(requests.observe(item, policy: config.cloudFiles, now: start.addingTimeInterval(5), download: download),
                       .requested(after: 5))
        for _ in 0..<100 {
            XCTAssertEqual(requests.observe(item, policy: config.cloudFiles, now: start.addingTimeInterval(6), download: download),
                           .requested(after: 4))
        }
        XCTAssertEqual(calls, 2)
        XCTAssertTrue(FolderRulesRunner.cloudSummary(skipped: 0, downloading: 0, failed: 1).contains("will retry"))
    }

    func testCloudPolicyToggleArrivalReplacementAndFreshRunnerDoNotKeepOldBackoff() {
        var requests = FolderRuleCloudRequests()
        var config = FolderRulesConfig(isEnabled: true)
        config.cloudFiles = .download
        var item = placeholder()
        var calls = 0
        let download: (URL) throws -> Void = { _ in calls += 1 }
        XCTAssertEqual(requests.observe(item, policy: config.cloudFiles, now: start, download: download), .requested(after: 5))
        config.cloudFiles = .skip
        XCTAssertEqual(requests.observe(item, policy: config.cloudFiles, now: start.addingTimeInterval(1), download: download), .skipped)
        XCTAssertEqual(calls, 1)
        config.cloudFiles = .download
        XCTAssertEqual(requests.observe(item, policy: config.cloudFiles, now: start.addingTimeInterval(2), download: download), .requested(after: 5))
        XCTAssertEqual(calls, 2)

        item.isCloudOnly = false
        XCTAssertEqual(requests.observe(item, policy: config.cloudFiles, now: start.addingTimeInterval(3), download: download), .local)
        item.isCloudOnly = true
        XCTAssertEqual(requests.observe(item, policy: config.cloudFiles, now: start.addingTimeInterval(4), download: download), .requested(after: 5))
        item.inode += 1
        XCTAssertEqual(requests.observe(item, policy: config.cloudFiles, now: start.addingTimeInterval(5), download: download), .requested(after: 5))
        XCTAssertEqual(calls, 4)

        // Request state is deliberately session-only, not a permanent answer.
        var newRunnerState = FolderRuleCloudRequests()
        XCTAssertEqual(newRunnerState.observe(item, policy: config.cloudFiles, now: start.addingTimeInterval(6), download: download), .requested(after: 5))
        XCTAssertEqual(calls, 5)
    }

    func testPartialPassDoesNotForgetAnUnlistedCloudRequest() {
        var requests = FolderRuleCloudRequests()
        let item = placeholder()
        var calls = 0
        let download: (URL) throws -> Void = { _ in calls += 1 }
        _ = requests.observe(item, policy: .download, now: start, download: download)
        requests.prune(keeping: [], coveredBy: [(URL(fileURLWithPath: "/fixture/other"), true)],
                       now: start.addingTimeInterval(1))
        XCTAssertEqual(requests.observe(item, policy: .download, now: start.addingTimeInterval(2), download: download),
                       .requested(after: 3))
        XCTAssertEqual(calls, 1)
        requests.prune(keeping: [], coveredBy: [(item.url.deletingLastPathComponent(), true)], now: start.addingTimeInterval(3))
        XCTAssertEqual(requests.observe(item, policy: .download, now: start.addingTimeInterval(4), download: download),
                       .requested(after: 5))
        XCTAssertEqual(calls, 2)
    }
}
