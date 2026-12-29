import XCTest
@testable import AOMCore
@testable import AllOfMacOS

final class UploadNames913Tests: XCTestCase {
    func testReplaceUsesTheRequestedSpellingEvenWhenAnotherCaseIsListedFirst() {
        let name = "보고서📘.Txt"
        let other = name.lowercased()
        let remote = [other, name.decomposedStringWithCanonicalMapping].map {
            RemoteItem(path: "/" + $0, name: $0, isFolder: false, size: 1, modified: nil)
        }
        let files = [name, other].map { URL(fileURLWithPath: "/tmp/" + $0, isDirectory: false) }
        let targets = RemoteTransfer.targets(files, in: "/", among: remote, choice: .replace)
        guard case .path(let first) = targets[0], case .path(let second) = targets[1] else { return XCTFail() }
        XCTAssertEqual(Array(first.utf8), Array(remote[1].path.utf8))
        XCTAssertEqual(Array(second.utf8), Array(remote[0].path.utf8))
        let third = URL(fileURLWithPath: "/tmp/" + name.uppercased(), isDirectory: false)
        let unresolved = RemoteTransfer.targets([third], in: "/", among: remote, choice: .replace)
        guard case .impossible = unresolved[0] else { return XCTFail("Ambiguous replacement chose a file") }
        XCTAssertEqual(RemoteTransfer.targets([third], in: "/", among: remote, choice: .skip), [.skipped])
    }

    func testTruncatedS3PageCannotAuthorizeAnUnseenOverwrite() throws {
        func page(_ truncated: Bool) -> RemoteDirectoryListing {
            let raw = """
            <ListBucketResult><IsTruncated>\(truncated)</IsTruncated>
            <Contents><Key>first.txt</Key><Size>3</Size></Contents></ListBucketResult>
            """
            return S3ListParser.listing(Data(raw.utf8)).listing.checked(in: "/")
        }
        XCTAssertThrowsError(try RemoteTransfer.uploadListing(page(true)))
        XCTAssertEqual(try RemoteTransfer.uploadListing(page(false)).map(\.name), ["first.txt"])
        XCTAssertThrowsError(try RemoteTransfer.uploadListing(RemoteDirectoryListing(skippedUnsafeCount: 2)))
    }
}
