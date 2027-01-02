import Foundation
@testable import AOMCore
@testable import AllOfMacOS
import XCTest

final class BackendProcessOutput20270102Tests: XCTestCase {
    func testPipeDrainHonorsExactByteBudget() throws {
        let pipe = Pipe()
        try pipe.fileHandleForWriting.write(contentsOf: Data("abcdef".utf8))
        try pipe.fileHandleForWriting.close()
        XCTAssertEqual(pipe.fileHandleForReading.drainWithoutWaiting(limit: 3), Data("abc".utf8))
        XCTAssertEqual(pipe.fileHandleForReading.drainWithoutWaiting(), Data("def".utf8))
    }

    func testSuccessfulExitDoesNotClaimTruncatedOutputComplete() {
        let result = AOMProcessRunner.run("/usr/bin/printf", ["abcdef"], timeout: 5, outputLimit: 3)
        XCTAssertTrue(result.succeeded)
        XCTAssertEqual(result.stdoutText, "abc")
        XCTAssertTrue(result.stdoutIncomplete)
        let complete = AOMProcessRunner.run("/usr/bin/printf", ["abc"], timeout: 5, outputLimit: 16)
        XCTAssertTrue(complete.succeeded)
        XCTAssertFalse(complete.stdoutIncomplete)
        XCTAssertEqual(complete.stdoutText, "abc")
    }

    func testIncompleteOrInvalidRepositoryReplyCannotBecomeUpToDate() {
        let valid = "# branch.oid abc\n# branch.head main\n? draft.txt\n"
        var result = AOMProcessRunner.Result(status: 0, stdout: Data(valid.utf8), stderr: Data())
        XCTAssertEqual(RepositoriesModel.statusRow("/fixture", result: result, remote: { false }).status?.untracked, 1)
        result.stdoutIncomplete = true
        XCTAssertNil(RepositoriesModel.statusRow("/fixture", result: result, remote: { XCTFail("must not inspect repo"); return false }).status)
        result.stdoutIncomplete = false
        result.stdout = Data()
        XCTAssertNil(RepositoriesModel.statusRow("/fixture", result: result, remote: { false }).status)
    }
}
