import XCTest
@testable import AOMCore

final class FolderRuleReviewedVersion20270102Tests: XCTestCase {
    private func folder() throws -> URL {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }

    func testAnEditAfterApprovalInvalidatesItAndThePDFVerdict() throws {
        let root = try folder(), file = root.appendingPathComponent("probe.pdf")
        let oldTime = Date(timeIntervalSince1970: 1_000_000_000)
        try Data("one".utf8).write(to: file)
        try FileManager.default.setAttributes([.modificationDate: oldTime], ofItemAtPath: file.path)
        let shown = try XCTUnwrap(FolderRuleFileReader.read(file))
        XCTAssertNotNil(shown.reviewedVersion)
        let answer = FolderRuleMemory.PDFAnswer(.yes, shown)
        let write = try FileHandle(forWritingTo: file)
        try write.write(contentsOf: Data("two".utf8))
        try write.close()
        let now = try XCTUnwrap(FolderRuleFileReader.read(file))
        XCTAssertFalse(answer.isFor(now))
        XCTAssertFalse(FolderRulesRunner.isSameReviewedVersion(shown, now))
        XCTAssertTrue(FolderRulesRunner.isSameReviewedVersion(now, now))

        let watched = FolderRuleFolder(path: root.path)
        let rule = FolderRule(folderID: watched.id, name: "Trash probe", isEnabled: true,
                              conditions: [.name(.contains, ["probe"])], actions: [.init(kind: .moveToTrash)])
        let request = FolderRuleApprovalRequest(key: FolderRuleMemory.key(rule: rule.id, shown),
                                                ruleID: rule.id, folderID: watched.id, info: shown, rule: rule)
        var env = FolderRulesEnvironment.live
        env.trash = { _ in XCTFail("A changed file must not be trashed"); throw FolderRuleFailure("Unexpected") }
        let runner = FolderRulesRunner(environment: env)
        let config = FolderRulesConfig(isEnabled: true, folders: [watched], rules: [rule])
        let result = runner.runApproved([request], config: config)
        XCTAssertEqual(result.skippedApproved, 1)
        XCTAssertTrue(result.runs.isEmpty)
        XCTAssertEqual(try Data(contentsOf: file), Data("two".utf8))
    }

    func testALookOrATagKeepsAnApprovalAndAFolderStaysTheFolderAsItFills() throws {
        let root = try folder(), file = root.appendingPathComponent("probe.txt"), sub = root.appendingPathComponent("New folder")
        try Data("one".utf8).write(to: file)
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: false)
        let shown = try XCTUnwrap(FolderRuleFileReader.read(file)), before = try XCTUnwrap(FolderRuleFileReader.read(sub))
        XCTAssertEqual(chmod(file.path, 0o600), 0)
        XCTAssertTrue(FolderRulesRunner.isSameReviewedVersion(shown, try XCTUnwrap(FolderRuleFileReader.read(file))))
        try Data("inside".utf8).write(to: sub.appendingPathComponent("a"))
        XCTAssertTrue(FolderRulesRunner.isSameReviewedVersion(before, try XCTUnwrap(FolderRuleFileReader.read(sub))))
    }

    func testEvictedOrUnverifiedFileCannotBeRunFromPreviewAndPDFIsNotAttached() throws {
        let root = try folder(), file = root.appendingPathComponent("probe.pdf")
        try Data("fixture".utf8).write(to: file)
        let shown = try XCTUnwrap(FolderRuleFileReader.read(file))
        var cloud = shown
        cloud.isCloudOnly = true
        XCTAssertFalse(FolderRulesRunner.isSameReviewedVersion(shown, cloud))
        var unknown = shown
        unknown.reviewedVersion = nil
        XCTAssertFalse(FolderRulesRunner.isSameReviewedVersion(unknown, shown))
        let rule = FolderRule(folderID: UUID(), name: "Read", conditions: [.init(attribute: .pdfText, values: ["fixture"])])
        FolderRulesRunner.attachPDF(&cloud, rules: [rule])
        XCTAssertNil(cloud.pdf, "preview must not try to open a cloud placeholder")
        var environment = FolderRulesEnvironment.live
        environment.download = { _ in XCTFail("An inspector must not request a cloud download") }
        let tested = FolderRulesRunner(environment: environment).test(rule, info: cloud, now: Date())
        guard case .needsReview(let reason) = tested.state else { return XCTFail("Cloud-only inspection cannot determine a match") }
        XCTAssertTrue(reason.contains("cloud"))
        XCTAssertTrue(tested.steps.isEmpty)
        XCTAssertNil(tested.info.pdf)
    }

    func testReaderRejectsAFilePathThatBecameASymbolicLink() throws {
        let root = try folder(), file = root.appendingPathComponent("probe.txt"), retained = root.appendingPathComponent("retained.txt")
        try Data("fixture".utf8).write(to: file)
        let shown = try XCTUnwrap(FolderRuleFileReader.read(file))
        try FileManager.default.moveItem(at: file, to: retained)
        try FileManager.default.createSymbolicLink(at: file, withDestinationURL: retained)
        // The URL may still hold resource values from the preview; the on-disk
        // leaf type must decide, not those cached values.
        XCTAssertNil(FolderRuleFileReader.read(shown.url))
    }
}
