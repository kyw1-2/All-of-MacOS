import Foundation
import XCTest
@testable import AOMCore

/// No real server, executable or local transfer; only validators and mock directory data.
final class RemoteSyncPathTests: XCTestCase {
    func testRelativeCoordinatesAreCheckedWithoutCleaningOrDecoding() {
        for invalid in ["", "/", "/notes", ".", "notes/.", "notes/..", "notes//draft", "notes/",
                        "notes\\draft", "notes/line\nbreak", "notes/null\0entry", "~notes"] {
            XCTAssertNil(RemotePath.syncRelativePath(invalid), "An invalid coordinate must not be cleaned into a new target")
        }
        let allowed = "가나다/in progress/100%20notes.txt"
        XCTAssertEqual(RemotePath.syncRelativePath(allowed), allowed)
        XCTAssertEqual(RemotePath.validatedJoin("/chosen/", relative: allowed), "/chosen/" + allowed)
        XCTAssertNil(RemotePath.validatedJoin("/chosen//", relative: allowed))
        XCTAssertNil(RemotePath.canonicalFolder("chosen"))
        XCTAssertEqual(RemotePath.canonicalFolder("/"), "/")
    }

    func testTreeReadsOnlyConfirmedChildrenAndReportsSkippedEntries() async throws {
        let reads = Reads()
        let client = ListingStub(tree: [
            "/chosen": [
                item("/chosen/valid", folder: true), item("/chosen-sibling/other", folder: true),
                item("/chosen/unlisted/grandchild"), item("/chosen/"), item("/chosen/Z.txt")
            ],
            "/chosen/valid": [item("/chosen/valid/B.txt"), item("/chosen/valid/A.txt")]
        ], reads: reads)
        let result = try await client.listRecursively("/chosen/")
        let requested = await reads.folders
        XCTAssertEqual(requested, ["/chosen", "/chosen/valid"])
        XCTAssertEqual(Set(result.items.keys), ["Z.txt", "valid/A.txt", "valid/B.txt"])
        XCTAssertEqual(result.skippedUnsafeCount, 3)
        XCTAssertFalse(result.complete)
    }

    func testConflictingRowsAreBothOmittedRatherThanPickingOne() {
        let original = item("/chosen/a")
        var conflict = original
        conflict.size += 1
        let page = RemoteDirectoryListing(items: [original, conflict, item("/chosen/b"), item("/chosen/b")])
            .checked(in: "/chosen")
        XCTAssertEqual(page.items.map(\.path), ["/chosen/b"])
        XCTAssertEqual(page.skippedUnsafeCount, 2)
        XCTAssertFalse(page.complete)
    }

    func testWebDAVHrefWithDotDotIsDropped() throws {
        let base = try XCTUnwrap(URL(string: "https://sync.example.invalid/dav"))
        let xml = """
        <d:multistatus xmlns:d="DAV:">
          <d:response><d:href>https://sync.example.invalid:443/dav/chosen/100%2520notes.txt</d:href></d:response>
          <d:response><d:href>/dav/chosen/report%20draft.txt</d:href></d:response>
          <d:response><d:href>/dav/chosen/notes/../draft.txt</d:href></d:response>
          <d:response><d:href>/dav/chosen/a%2Fb</d:href></d:response>
          <d:response><d:href>/dav-sibling/chosen/a</d:href></d:response>
          <d:response><d:href>https://unrelated.example.invalid/dav/chosen/a</d:href></d:response>
          <d:response><d:href>/dav/chosen/raw space</d:href></d:response>
        </d:multistatus>
        """
        let listing = WebDAVParser.listing(Data(xml.utf8), base: base).checked(in: "/chosen")
        XCTAssertEqual(listing.items.map(\.path), ["/chosen/100%20notes.txt", "/chosen/report draft.txt"])
        XCTAssertEqual(listing.skippedUnsafeCount, 5)
        XCTAssertFalse(listing.complete)
        let client = WebDAVClient(base: base, user: "", password: "")
        XCTAssertTrue(client.url(listing.items[0].path).absoluteString.hasSuffix("/chosen/100%2520notes.txt"))
    }

    func testS3KeyTraversalDropped() {
        let raw = """
        <ListBucketResult>
          <IsTruncated>false</IsTruncated>
          <Contents><Key>chosen/raw%20name</Key><Size>1</Size></Contents>
          <Contents><Key>chosen/ lead and trailing </Key><Size>1</Size></Contents>
          <Contents><Key>chosen/folder/../draft.txt</Key><Size>1</Size></Contents>
        </ListBucketResult>
        """
        let plain = S3ListParser.listing(Data(raw.utf8)).listing
        XCTAssertEqual(plain.items.map(\.name), ["raw%20name", " lead and trailing "])
        XCTAssertEqual(plain.skippedUnsafeCount, 1)
        XCTAssertFalse(plain.complete)
        let encoded = """
        <ListBucketResult>
          <EncodingType>url</EncodingType>
          <IsTruncated>true</IsTruncated><NextContinuationToken>ab+%2F=</NextContinuationToken>
          <Contents><Key>chosen%2Fpercent%2520notes</Key><Size>1</Size></Contents>
          <Contents><Key>chosen%2F</Key><Size>0</Size></Contents>
          <CommonPrefixes><Prefix>chosen%2Ffolder%2F</Prefix></CommonPrefixes>
        </ListBucketResult>
        """
        let page = S3ListParser.listing(Data(encoded.utf8))
        XCTAssertTrue(page.listing.complete)
        XCTAssertEqual(page.next, "ab+%2F=")
        XCTAssertEqual(page.listing.items.map(\.path), ["/chosen/folder", "/chosen/percent%20notes"])
        XCTAssertTrue(page.listing.items[0].isFolder)
    }

    func testUnsupportedOrTruncatedListingIsNotProofOfAbsence() async throws {
        let base = try XCTUnwrap(URL(string: "https://sync.example.invalid"))
        XCTAssertFalse(WebDAVParser.listing(Data("<html/>".utf8), base: base).complete)
        XCTAssertFalse(S3ListParser.listing(Data("<ListBucketResult><IsTruncated>true</IsTruncated></ListBucketResult>".utf8))
            .listing.complete)
        XCTAssertFalse(S3ListParser.listing(Data("<ListBucketResult>".utf8)).listing.complete)
        XCTAssertFalse(S3ListParser.listing(Data("<ListBucketResult/>".utf8)).listing.complete)
        let missing = try await ListingStub(tree: [:], reads: Reads(), notFound: ["/chosen"]).listRecursively("/chosen")
        XCTAssertFalse(missing.complete)
        let entry = FileSyncPlanner.Entry(size: 1)
        let down = FileSyncPlanner.plan(local: ["keep": entry], remote: [:], direction: .download,
                                        policy: .remote, remoteComplete: missing.complete)
        XCTAssertEqual(down.held, ["keep"])
        let up = FileSyncPlanner.plan(local: ["keep": entry], remote: [:], direction: .upload,
                                      policy: .local, remoteComplete: missing.complete)
        XCTAssertEqual(up.operations, [.upload("keep")])
    }

    func testPlannerSkipsRejectedPathsAndDoesNotInferAbsence() {
        let a = FileSyncPlanner.Entry(size: 8)
        let b = FileSyncPlanner.Entry(size: 9)
        let plan = FileSyncPlanner.plan(local: ["matched.txt": a, "local-only.txt": a],
                                        remote: ["matched.txt": b, "remote-only.txt": b, "malformed//entry": b],
                                        direction: .upload, policy: .newer, skippedUnsafeCount: 2)
        XCTAssertEqual(plan.operations, [.upload("matched.txt")])
        XCTAssertEqual(plan.skippedUnsafeCount, 3)
        XCTAssertEqual(plan.held, ["local-only.txt", "remote-only.txt"])
        XCTAssertFalse(plan.summary.contains("malformed"))
    }

    func testPlannerDoesNotMergeDistinctWireSpellingsOfUnicodePaths() {
        let entry = FileSyncPlanner.Entry(size: 1)
        let plan = FileSyncPlanner.plan(local: ["café.txt": entry], remote: ["cafe\u{301}.txt": entry],
                                        direction: .twoWay, policy: .local)
        XCTAssertEqual(plan.skippedUnsafeCount, 1)
        XCTAssertEqual(plan.unchanged, 0)
        XCTAssertTrue(plan.operations.isEmpty)
    }

    func testMissingRootIsNotAnEmptyAuthoritativeMirror() async throws {
        let client = ListingStub(tree: [:], reads: Reads(), throwIfMissing: true)
        let listing = try await client.listRecursively("/mirror")
        XCTAssertFalse(listing.complete)
        let local = ["keep.txt": FileSyncPlanner.Entry(size: 1)]
        let plan = FileSyncPlanner.plan(local: local, remote: [:], direction: .download, policy: .newer,
                                        remoteComplete: listing.complete)
        XCTAssertTrue(plan.operations.isEmpty)
        XCTAssertEqual(plan.held, ["keep.txt"])
    }

    private func item(_ path: String, folder: Bool = false) -> RemoteItem {
        RemoteItem(path: path, name: "ignored display name", isFolder: folder, size: 1, modified: nil)
    }

    private actor Reads {
        private(set) var folders: [String] = []
        func record(_ path: String) { folders.append(path) }
    }

    private struct ListingStub: RemoteClient {
        let tree: [String: [RemoteItem]]
        let reads: Reads
        var notFound: Set<String> = []

        func list(_ path: String) async throws -> [RemoteItem] {
            await reads.record(path)
            if notFound.contains(path) { throw RemoteError.notFound }
            return tree[path] ?? []
        }
        func download(_ path: String, to local: URL) async throws { XCTFail("No transfer in a listing test") }
        func upload(_ local: URL, to path: String) async throws { XCTFail("No transfer in a listing test") }
        func delete(_ path: String) async throws { XCTFail("No transfer in a listing test") }
        func makeFolder(_ path: String) async throws { XCTFail("No transfer in a listing test") }
    }
}
