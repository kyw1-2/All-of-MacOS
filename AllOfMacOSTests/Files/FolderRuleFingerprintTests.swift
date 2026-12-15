import Foundation
import XCTest
@testable import AOMCore

final class FolderRuleFingerprintTests: XCTestCase {
    private func fixture(_ body: (FolderRuleFolder, FolderRule, [FolderRuleFileInfo]) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = FolderRuleFolder(path: root.path)
        let rule = FolderRule(folderID: folder.id, name: "Probe", isEnabled: true,
                              conditions: [.name(.contains, ["probe"])], actions: [.init(kind: .notify)])
        let files = try (0..<4).map { index -> FolderRuleFileInfo in
            let url = root.appendingPathComponent("probe-\(index).txt")
            try Data([UInt8(index)]).write(to: url)
            return try XCTUnwrap(FolderRuleFileReader.read(url))
        }
        try body(folder, rule, files)
    }

    private func environment(at now: Date) -> FolderRulesEnvironment {
        var environment = FolderRulesEnvironment.live
        environment.now = { now }
        environment.open = { _, _ in false }
        environment.download = { _ in XCTFail("No cloud access") }
        return environment
    }

    private func request(_ rule: FolderRule, _ info: FolderRuleFileInfo) -> FolderRuleApprovalRequest {
        FolderRuleApprovalRequest(key: FolderRuleMemory.key(rule: rule.id, info), ruleID: rule.id,
                                  folderID: rule.folderID, info: info, rule: rule)
    }

    func testSkipUsesFirstRuleAndReencodesEditedConditionsNextBatch() throws {
        try fixture { folder, rule, files in
            var edited = rule
            edited.recognizesScans = true
            var calls = 0
            let runner = FolderRulesRunner(environment: environment(at: Date())) {
                calls += 1
                return $0.conditionSignature
            }
            let requests = files.map { request(rule, $0) }
            runner.markSkipped(requests, config: .init(folders: [folder], rules: [rule, edited]))
            XCTAssertEqual(calls, 1)
            XCTAssertEqual(runner.memory.entries.count, files.count)
            XCTAssertTrue(runner.memory.entries.values.allSatisfy { $0.signature == rule.conditionSignature })
            runner.markSkipped(requests, config: .init(folders: [folder], rules: [edited]))
            XCTAssertEqual(calls, 2)
            XCTAssertTrue(runner.memory.entries.values.allSatisfy { $0.signature == edited.conditionSignature })
        }
    }

    func testApprovalHitStillRechecksActionsAndFileIdentityForEveryRequest() throws {
        try fixture { folder, rule, files in
            var changed = rule
            changed.actions = [.init(kind: .notify, message: "different step")]
            XCTAssertEqual(changed.conditionSignature, rule.conditionSignature)
            var different = files[2]
            different.inode &+= 1
            let requests = [request(rule, files[0]), request(changed, files[1]), request(rule, different),
                            request(rule, files[3]), request(rule, files[0])]
            var calls = 0
            let runner = FolderRulesRunner(environment: environment(at: Date())) {
                calls += 1
                return $0.conditionSignature
            }
            let result = runner.runApproved(requests, config: .init(isEnabled: true, folders: [folder], rules: [rule]))
            XCTAssertEqual(result.skippedApproved, 2)
            XCTAssertEqual(result.runs.map(\.fileName), [files[0].name, files[3].name])
            XCTAssertEqual(result.notifications[rule.id], [files[0].name, files[3].name])
            XCTAssertEqual(Set(runner.memory.entries.keys), Set([requests[0].key, requests[3].key]))
            XCTAssertEqual(calls, 1)
        }
    }

    func testPreviewSeparatesDuplicatePredecessorsAndUnsavedDraft() throws {
        try fixture { folder, rule, files in
            var other = rule
            other.name = "Second"
            other.conditions = [.fileExtension(.is, ["txt"])]
            var draft = rule
            draft.id = UUID()
            let now = Date().addingTimeInterval(300)
            var memory = FolderRuleMemory()
            for file in files {
                memory.markHandled(request(rule, file).key, signature: rule.conditionSignature, now: now)
                memory.markHandled(request(draft, file).key, signature: draft.conditionSignature, now: now)
            }
            var calls = 0
            let runner = FolderRulesRunner(environment: environment(at: now), memory: memory) {
                calls += 1
                return $0.conditionSignature
            }
            var config = FolderRulesConfig(folders: [folder], rules: [rule, other, draft])
            let preview = runner.preview(draft, config: config)
            XCTAssertEqual(preview.items.map(\.state), Array(repeating: .earlierRule(other.name), count: files.count))
            XCTAssertEqual(calls, 2, "Both predecessors matter; the shadowed draft needs no signature")
            config.rules = [rule, draft]
            draft.match = .any
            let updated = runner.preview(draft, config: config)
            XCTAssertEqual(updated.willRun.count, files.count)
            XCTAssertEqual(calls, 4)
            XCTAssertEqual(runner.memory, memory)
        }
    }

    func testPassRecordsTheExecutingRuleEvenOnFailureAndDuplicateID() throws {
        try fixture { folder, rule, files in
            var nonmatch = rule
            nonmatch.conditions = [.name(.contains, ["not-present"])]
            var failure = rule
            failure.actions = [.init(kind: .openWith)]
            var calls = 0
            let runner = FolderRulesRunner(environment: environment(at: Date().addingTimeInterval(300))) {
                calls += 1
                return $0.conditionSignature
            }
            let config = FolderRulesConfig(isEnabled: true, folders: [folder], rules: [nonmatch, failure])
            let output = runner.pass(.init(config: config, folderIDs: nil))
            XCTAssertEqual(output.runs.count, files.count)
            XCTAssertTrue(output.runs.allSatisfy { $0.outcome.failed })
            XCTAssertEqual(calls, 2)
            XCTAssertEqual(runner.memory.entries.count, files.count)
            XCTAssertTrue(runner.memory.entries.values.allSatisfy { $0.failures == 1 && $0.signature == failure.conditionSignature })
        }
    }

    // Same build and inputs, original markSkipped loop vs. the production method.
    // Only the dedicated hosted run gets the larger samples, not every release.
    func testSkipBatchMatchesUncachedLedgerAndCountsSignatureEncodings() {
        let env = ProcessInfo.processInfo.environment
        let bench = env["GITHUB_ACTIONS"] == "true" && (env["GITHUB_REF"] == "refs/heads/dot/audit-rule-fingerprint"
            || env["AOM_RULE_BENCH"] == "1")
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let all: [FolderRuleCondition] = [
            .fileExtension(.is, ["txt", "pdf"]), .name(.doesNotContain, ["Draft"]),
            .name(.startsWith, ["Report", "Proposal"]), .date(.dateAdded, .newerThan, 7, .days),
            .init(attribute: .size, comparison: .lessThan, amount: 20),
            .init(attribute: .tags, comparison: .hasNot, values: ["Private"]),
            .kind(.folder, is: false), .date(.dateModified, .olderThan, 5, .minutes)
        ]
        let samples = bench ? [(32, 8), (5_000, 1), (10_000, 1), (5_000, 8), (10_000, 8)] : [(32, 8)]
        for (count, width) in samples {
            let rule = FolderRule(folderID: UUID(), name: "Fixture", isEnabled: true, conditions: Array(all.prefix(width)),
                                  actions: [.init(kind: .notify)])
            let config = FolderRulesConfig(isEnabled: true, rules: [rule])
            let requests = (1...count).map { index in
                request(rule, FolderRuleFileInfo(url: URL(fileURLWithPath: "/fixture/Report-\(index).txt", isDirectory: false),
                                                 contentType: "public.plain-text", dateAdded: now, dateCreated: now,
                                                 dateModified: now.addingTimeInterval(-600), device: 1, inode: UInt64(index)))
            }
            for trial in 0..<(count > 32 ? 3 : 1) {
                var oldCalls = 0, newCalls = 0
                let runner = FolderRulesRunner(environment: environment(at: now)) { item in
                    newCalls += 1
                    return item.conditionSignature
                }
                var expected = FolderRuleMemory()
                var oldNS: UInt64 = 0, newNS: UInt64 = 0
                for cached in (trial.isMultiple(of: 2) ? [false, true] : [true, false]) {
                    let start = DispatchTime.now().uptimeNanoseconds
                    if cached {
                        runner.markSkipped(requests, config: config)
                        newNS = DispatchTime.now().uptimeNanoseconds - start
                    } else {
                        for item in requests {
                            guard let current = config.rules.first(where: { $0.id == item.ruleID }) else { continue }
                            oldCalls += 1
                            expected.markHandled(item.key, signature: current.conditionSignature, now: now)
                        }
                        oldNS = DispatchTime.now().uptimeNanoseconds - start
                    }
                }
                XCTAssertEqual(expected.entries.count, count)
                XCTAssertTrue(runner.memory == expected, "All keys, signatures, flags, dates, failures and counters must match")
                XCTAssertEqual(oldCalls, count)
                XCTAssertEqual(newCalls, 1)
                if bench {
                    print("AOM_RULE_BATCH n=\(count) trial=\(trial) conditions=\(width) oldNS=\(oldNS) newNS=\(newNS) oldSignatures=\(oldCalls) newSignatures=\(newCalls)")
                }
            }
        }
    }
}
