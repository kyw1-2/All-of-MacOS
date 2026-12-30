import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.10: Codex quota for the account connected to DeepSeek Harness.
final class AOM910DSHCodexTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_798_464_608)

    private let store = """
    version: 1
    refs:
      DEEPSEEK_API_KEY: env:DEEPSEEK_API_KEY
    records:
      client-connection/browser-session:
        kind: grant
        payload:
          version: 1
          secret: unrelated-secret
      llm-pi-ai/openai-codex:
        kind: grant
        payload:
          type: oauth
          access: test-access-token
          refresh: test-refresh-token
          expires: '1800000000000'
          accountId: 00000000-0000-0000-0000-000000000000
      llm-pi-ai/another-provider:
        kind: grant
        payload:
          type: oauth
          access: another-token
    """

    func testTheCodexGrantIsReadFromHarnessCredentials() {
        let credential = DSHCodexUsage.credential(in: store)
        XCTAssertEqual(credential?.access, "test-access-token")
        XCTAssertEqual(credential?.accountId, "00000000-0000-0000-0000-000000000000")
        XCTAssertEqual(credential?.expires, Date(timeIntervalSince1970: 1_800_000_000))
    }

    func testAnotherProviderIsNotTheCodexGrant() {
        let other = """
        records:
          llm-pi-ai/openai-codex:
            kind: grant
            payload:
              type: oauth
              access: wanted
          llm-pi-ai/another-provider:
            kind: grant
            payload:
              type: oauth
              access: not-wanted
        """
        XCTAssertEqual(DSHCodexUsage.credential(in: other)?.access, "wanted")
        XCTAssertNil(DSHCodexUsage.credential(in: "records:\n  llm-pi-ai/openai-codex:\n    kind: api-key\n"))
    }

    func testHarnessHasACodexGrantInItsOwnHome() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("aom-dsh-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: home) }
        XCTAssertFalse(DSHCodexUsage.hasCredential(home: home))
        let file = home.appendingPathComponent(DSHCodexUsage.credentialPath)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(store.utf8).write(to: file)
        XCTAssertTrue(DSHCodexUsage.hasCredential(home: home))
    }

    func testDshHomeOverrideIsUsedBeforeTheDefaultHome() {
        let custom = DSHCodexUsage.defaultHome(environment: ["DSH_HOME": "/tmp/aom-custom-dsh-home"])
        XCTAssertEqual(custom.path, "/tmp/aom-custom-dsh-home")
        let blank = DSHCodexUsage.defaultHome(environment: ["DSH_HOME": "   "])
        XCTAssertEqual(blank.lastPathComponent, ".dsh")
    }

    func testTheReadOnlyUsageAnswerBecomesCodexLimits() {
        let data = Data(#"""
        {"plan_type":"team","rate_limit":{"allowed":true,"limit_reached":false,
          "primary_window":{"used_percent":9,"limit_window_seconds":18000,"reset_at":1798480362,"reset_after_seconds":15688},
          "secondary_window":{"used_percent":1,"limit_window_seconds":604800,"reset_at":1799067162,"reset_after_seconds":602488}}}
        """#.utf8)
        let limits = DSHCodexUsage.limits(from: data, at: now)
        XCTAssertEqual(limits.map(\.id), ["codex.300", "codex.10080"])
        XCTAssertEqual(limits.map(\.used), [9, 1])
        XCTAssertEqual(limits.map(\.short), ["5h", "7d"])
        XCTAssertEqual(limits.map(\.percent), [9, 1])
        XCTAssertEqual(limits[0].resets, Date(timeIntervalSince1970: 1_798_480_362))
        XCTAssertEqual(limits[1].resets, Date(timeIntervalSince1970: 1_799_067_162))
        XCTAssertTrue(limits.allSatisfy { $0.agent == .codex && $0.seen == now && $0.group == nil })
    }

    func testAnAbsentWindowIsUnknownNotZero() {
        let one = Data(#"{"rate_limit":{"primary_window":{"used_percent":0,"limit_window_seconds":18000,"reset_after_seconds":100},"secondary_window":null}}"#.utf8)
        XCTAssertEqual(DSHCodexUsage.limits(from: one, at: now).map(\.id), ["codex.300"])
        XCTAssertEqual(DSHCodexUsage.limits(from: one, at: now).first?.resets, now.addingTimeInterval(100))
        XCTAssertTrue(DSHCodexUsage.limits(from: Data(#"{"rate_limit":null}"#.utf8), at: now).isEmpty)
        XCTAssertTrue(DSHCodexUsage.limits(from: Data("not json".utf8), at: now).isEmpty)
    }
}
