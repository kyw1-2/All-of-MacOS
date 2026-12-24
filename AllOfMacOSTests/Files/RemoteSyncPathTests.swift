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
          <d:response><d:href>/dav/chosen/notes/%2e%2e/draft.txt</d:href></d:response>
          <d:response><d:href>/dav/chosen/a%2fb</d:href></d:response>
          <d:response><d:href>/dav-sibling/chosen/a</d:href></d:response>
          <d:response><d:href>/DAV/chosen/a</d:href></d:response>
          <d:response><d:href>https://unrelated.example.invalid/dav/chosen/a</d:href></d:response>
          <d:response><d:href>/dav/chosen/raw space</d:href></d:response>
        </d:multistatus>
        """
        let listing = WebDAVParser.listing(Data(xml.utf8), base: base).checked(in: "/chosen")
        XCTAssertEqual(listing.items.map(\.path), ["/chosen/100%20notes.txt", "/chosen/report draft.txt"])
        XCTAssertEqual(listing.skippedUnsafeCount, 7)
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
          <Contents><Key>chosen%2Ffolder%2F%2e%2e%2Fdraft.txt</Key><Size>1</Size></Contents>
          <Contents><Key>chosen%2F</Key><Size>0</Size></Contents>
          <CommonPrefixes><Prefix>chosen%2Ffolder%2F</Prefix></CommonPrefixes>
        </ListBucketResult>
        """
        let page = S3ListParser.listing(Data(encoded.utf8))
        XCTAssertFalse(page.listing.complete)
        XCTAssertEqual(page.listing.skippedUnsafeCount, 1)
        XCTAssertEqual(page.next, "ab+%2F=")
        XCTAssertEqual(page.listing.items.map(\.path), ["/chosen/folder", "/chosen/percent%20notes"])
        XCTAssertTrue(page.listing.items[0].isFolder)
    }

    func testRemoteRootComparisonPreservesUnicodeWireSpellingAndCase() throws {
        let base = try XCTUnwrap(URL(string: "https://sync.example.invalid/caf%C3%A9"))
        let xml = """
        <d:multistatus xmlns:d="DAV:">
          <d:response><d:href>/caf%C3%A9/notes.txt</d:href></d:response>
          <d:response><d:href>/cafe%CC%81/notes.txt</d:href></d:response>
          <d:response><d:href>/Caf%C3%A9/notes.txt</d:href></d:response>
        </d:multistatus>
        """
        let dav = WebDAVParser.listing(Data(xml.utf8), base: base)
        XCTAssertEqual(dav.items.map(\.path), ["/notes.txt"])
        XCTAssertEqual(dav.skippedUnsafeCount, 2)
        let s3 = RemoteDirectoryListing(items: [
            item("/café/notes.txt"), item("/cafe\u{301}/notes.txt"), item("/Café/notes.txt")
        ]).checked(in: "/café")
        XCTAssertEqual(s3.items.map(\.path), ["/café/notes.txt"])
        XCTAssertEqual(s3.skippedUnsafeCount, 2)
    }

    func testDAVNeedsItsOwnSuccessfulCollectionBeforeInferringAbsence() throws {
        let base = try XCTUnwrap(URL(string: "https://sync.example.invalid/dav"))
        let folder = """
        <d:response><d:href>/dav/chosen/</d:href>
          <d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat>
        </d:response>
        """
        let child = """
        <d:response><d:href>/dav/chosen/notes.txt</d:href>
          <d:propstat><d:prop><d:resourcetype/><d:getcontentlength>12</d:getcontentlength></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat>
          <d:propstat><d:prop><d:getlastmodified/></d:prop><d:status>HTTP/1.1 404 Not Found</d:status></d:propstat>
        </d:response>
        """
        func read(_ responses: String) -> RemoteDirectoryListing {
            let xml = "<d:multistatus xmlns:d=\"DAV:\">" + responses + "</d:multistatus>"
            return WebDAVParser.directory(Data(xml.utf8), base: base, folder: "/chosen")
        }
        XCTAssertTrue(read(folder).complete)
        XCTAssertTrue(read(folder).items.isEmpty)
        XCTAssertFalse(read(child).complete, "A valid child is not a confirmation of a complete directory")
        XCTAssertEqual(read(child).items.map(\.name), ["notes.txt"])
        XCTAssertTrue(read(folder + child).complete, "A failed optional property doesn't invalidate a successful resource")
        XCTAssertEqual(read(folder + child).items.first?.size, 12)
        XCTAssertFalse(read(folder.replacingOccurrences(of: "200 OK", with: "403 Forbidden") + child).complete)
        XCTAssertFalse(read(folder.replacingOccurrences(of: "/dav/chosen/", with: "/dav/")).complete)
    }

    func testDAVRejectsFailedResourcesEvenWithAnObservedParent() throws {
        let base = try XCTUnwrap(URL(string: "https://sync.example.invalid"))
        let xml = """
        <d:multistatus xmlns:d="DAV:">
          <d:response><d:href>/chosen/</d:href>
            <d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat>
          </d:response>
          <d:response><d:href>/chosen/no-resource.txt</d:href><d:status>HTTP/1.1 404 Not Found</d:status></d:response>
          <d:response><d:href>/chosen/no-properties.txt</d:href>
            <d:propstat><d:prop><d:resourcetype/></d:prop><d:status>HTTP/1.1 403 Forbidden</d:status></d:propstat>
          </d:response>
          <d:response><d:href>/chosen/no-access.txt</d:href><d:status>HTTP/1.1 403 Forbidden</d:status>
            <d:propstat><d:prop><d:resourcetype/></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat>
          </d:response>
        </d:multistatus>
        """
        let page = WebDAVParser.directory(Data(xml.utf8), base: base, folder: "/chosen")
        XCTAssertTrue(page.items.isEmpty)
        XCTAssertFalse(page.complete)
        XCTAssertEqual(page.skippedUnsafeCount, 3)
    }

    func testSFTPSyncDiscardsLinksMalformedRowsAndFullPathsFromOtherFolders() {
        let output = """
        sftp> ls -la "/chosen"
        drwxr-xr-x    3 me  staff     96 Nov 20 09:15 .
        drwxr-xr-x    5 me  staff    160 Nov 20 09:15 ..
        -rw-r--r--    1 me  staff   1234 Nov 20 09:15 /chosen/report final.pdf
        lrwxr-xr-x    1 me  staff     10 Nov 19 08:00 link -> elsewhere
        -rw-r--r--    1 me  staff    500 Nov 19 08:00 /unrelated/another.pdf
        -rw-r--r--    1 me  staff    500 bad row
        """
        let page = SFTPListParser.syncListing(output, in: "/chosen")
        XCTAssertEqual(page.items.map(\.path), ["/chosen/report final.pdf"])
        XCTAssertEqual(page.skippedUnsafeCount, 3)
        XCTAssertFalse(page.complete)
        XCTAssertTrue(SFTPListParser.items(output, in: "/chosen").contains { $0.name == "link" },
                      "Browser semantics are unchanged")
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

    func testPlannerHoldsDistinctUnicodeWireSpellingsOnEveryLocalVolume() {
        let entry = FileSyncPlanner.Entry(size: 1)
        let nfc = "café.txt", nfd = "cafe\u{301}.txt"
        for caseSensitive in [false, true] {
            let plan = FileSyncPlanner.plan(local: [nfc: entry], remote: [nfd: entry],
                                            direction: .twoWay, policy: .local, caseSensitiveLocalNames: caseSensitive)
            XCTAssertEqual(plan.nameAliasCount, 2)
            XCTAssertEqual(plan.skippedUnsafeCount, 2)
            XCTAssertEqual(plan.held.map { Data($0.utf8) }, [Data(nfd.utf8), Data(nfc.utf8)])
            XCTAssertEqual(plan.unchanged, 0)
            XCTAssertTrue(plan.operations.isEmpty)
        }
    }

    func testPlannerHoldsCaseAliasesAtParentButKnownSensitiveVolumeKeepsDistinctPaths() {
        let entry = FileSyncPlanner.Entry(size: 1)
        let local = ["Reports/local.txt": entry], remote = ["reports/remote.txt": entry]
        let conservative = FileSyncPlanner.plan(local: local, remote: remote, direction: .twoWay, policy: .local)
        XCTAssertEqual(conservative.held, ["Reports/local.txt", "reports/remote.txt"])
        XCTAssertEqual(conservative.nameAliasCount, 2)
        XCTAssertTrue(conservative.operations.isEmpty)

        let sensitive = FileSyncPlanner.plan(local: local, remote: remote, direction: .twoWay, policy: .local,
                                             caseSensitiveLocalNames: true)
        XCTAssertTrue(sensitive.held.isEmpty)
        XCTAssertEqual(sensitive.nameAliasCount, 0)
        XCTAssertEqual(sensitive.operations, [.upload("Reports/local.txt"), .download("reports/remote.txt")])
        let wireRows = RemoteDirectoryListing(items: [
            item("/chosen/Reports", folder: true), item("/chosen/reports", folder: true)
        ]).checked(in: "/chosen")
        XCTAssertTrue(wireRows.complete, "A server listing must not impose the local volume's case policy")
        XCTAssertEqual(wireRows.items.map(\.name), ["Reports", "reports"])
    }

    func testTwoWayHoldsUnknownDatesOnEitherSideAndKeepsTheReviewedBaseline() {
        let known = FileSyncPlanner.Entry(size: 9, modified: Date(timeIntervalSince1970: 1_600_000_000))
        let unknown = FileSyncPlanner.Entry(size: 9)
        XCTAssertTrue(FileSyncPlanner.changed(unknown, since: known))
        XCTAssertTrue(FileSyncPlanner.changed(known, since: unknown))
        let before = FileSyncPlanner.Baseline(local: known, remote: known)
        let old: [String: FileSyncPlanner.Baseline] = [
            "local": before, "remote": before,
            "priorLocal": .init(local: unknown, remote: known),
            "priorRemote": .init(local: known, remote: unknown),
            "both": before
        ]
        let local = ["local": unknown, "priorLocal": known, "both": known]
        let remote = ["remote": unknown, "priorRemote": known, "both": unknown]
        for policy in FileSyncPlanner.ConflictPolicy.allCases {
            let plan = FileSyncPlanner.plan(local: local, remote: remote, baseline: old, direction: .twoWay, policy: policy)
            XCTAssertEqual(Set(plan.held), Set(old.keys))
            XCTAssertEqual(plan.unverifiedVersionCount, 5)
            XCTAssertEqual(plan.unchanged, 0)
            XCTAssertTrue(plan.operations.isEmpty)
            XCTAssertEqual(FileSyncPlanner.nextBaseline(old: old, plan: plan, local: local, remote: remote, complete: true,
                                                         done: [], landed: [:], after: remote), old)
        }
    }

    func testTwoWayDoesNotInferAnOverwriteFromSizeOnlyOrDeleteAfterASubsecondEdit() {
        let t = Date(timeIntervalSince1970: 1_600_000_000)
        let known = FileSyncPlanner.Entry(size: 9, modified: t)
        let edited = FileSyncPlanner.Entry(size: 9, modified: t.addingTimeInterval(0.25))
        let unknown = FileSyncPlanner.Entry(size: 9)
        let previous = FileSyncPlanner.Baseline(local: known, remote: known)
        let plan = FileSyncPlanner.plan(
            local: ["localEdit": edited, "changed": .init(size: 12, modified: t), "first": known],
            remote: ["remoteEdit": edited, "changed": unknown, "first": unknown],
            baseline: ["localEdit": previous, "remoteEdit": previous, "changed": previous],
            direction: .twoWay, policy: .newer)
        XCTAssertEqual(plan.held, ["changed", "first"])
        XCTAssertEqual(plan.operations, [.upload("localEdit"), .download("remoteEdit")])
        XCTAssertEqual(plan.deletions, 0)
    }

    func testUnknownDatesDoNotPreventNewCopiesOrAnExplicitOneWayMirror() {
        let unknown = FileSyncPlanner.Entry(size: 9)
        let local = ["local": unknown]
        let remote = ["remote": unknown]
        let fresh = FileSyncPlanner.plan(local: local, remote: remote, direction: .twoWay, policy: .newer)
        XCTAssertEqual(fresh.operations, [.upload("local"), .download("remote")])
        XCTAssertTrue(fresh.held.isEmpty)
        let upload = FileSyncPlanner.plan(local: local, remote: remote, direction: .upload, policy: .newer)
        XCTAssertEqual(upload.operations, [.upload("local"), .deleteRemote("remote")])
        let download = FileSyncPlanner.plan(local: local, remote: remote, direction: .download, policy: .newer)
        XCTAssertEqual(download.operations, [.deleteLocal("local"), .download("remote")])
    }

    func testBaselineDoesNotRememberLocallyAliasedNamesAsSynced() {
        let entry = FileSyncPlanner.Entry(size: 1, modified: Date(timeIntervalSince1970: 1_000))
        let old = ["prior": FileSyncPlanner.Baseline(local: entry, remote: entry)]
        let both = ["Notes": entry, "notes": entry]
        func remembered(caseSensitive: Bool) -> [String: FileSyncPlanner.Baseline] {
            let plan = FileSyncPlanner.plan(local: both, remote: both, baseline: old, direction: .twoWay, policy: .newer,
                                            caseSensitiveLocalNames: caseSensitive)
            return FileSyncPlanner.nextBaseline(old: old, plan: plan, local: both, remote: both, complete: true,
                                                done: [], landed: [:], after: both)
        }
        XCTAssertEqual(remembered(caseSensitive: false), old)
        XCTAssertEqual(Set(remembered(caseSensitive: true).keys), ["Notes", "notes"])
    }

    func testSFTPQuotedBatchPathsRefusePatternMetacharacters() throws {
        XCTAssertEqual(try SFTPClient.quote("/chosen/100% final.txt"), #""/chosen/100% final.txt""#)
        for name in ["draft.txt*", "draft?.txt", "draft[1].txt", "draft].txt", "draft{A}.txt", "draft}.txt"] {
            XCTAssertThrowsError(try SFTPClient.quote("/chosen/" + name))
        }
    }

    func testSFTPUnsupportedLiteralNamesMakeSyncEvidenceIncomplete() {
        let output = """
        drwxr-xr-x    3 me  staff     96 Nov 20 09:15 .
        -rw-r--r--    1 me  staff   1234 Nov 20 09:15 report final.pdf
        -rw-r--r--    1 me  staff   1234 Nov 20 09:15 report[1].pdf
        """
        let page = SFTPListParser.syncListing(output, in: "/chosen")
        XCTAssertEqual(page.items.map(\.name), ["report final.pdf"])
        XCTAssertEqual(page.skippedUnsafeCount, 1)
        XCTAssertFalse(page.complete)
        XCTAssertEqual(SFTPListParser.items(output, in: "/chosen").map(\.name), ["report final.pdf", "report[1].pdf"])
    }

    func testMissingRootIsNotAnEmptyAuthoritativeMirror() async throws {
        let client = ListingStub(tree: [:], reads: Reads(), notFound: ["/mirror"])
        let listing = try await client.listRecursively("/mirror")
        XCTAssertFalse(listing.complete)
        let local = ["keep.txt": FileSyncPlanner.Entry(size: 1)]
        let plan = FileSyncPlanner.plan(local: local, remote: [:], direction: .download, policy: .newer,
                                        remoteComplete: listing.complete)
        XCTAssertTrue(plan.operations.isEmpty)
        XCTAssertEqual(plan.held, ["keep.txt"])
    }

    // MARK: 9.2 (re-review 11-10): fewer steps, the same listing

    func testAFlatListIsHeldToWhatTheWalkIsHeldTo() async throws {
        let tree = ["/chosen": [item("/chosen/b", folder: true), item("/chosen/a.txt")],
                    "/chosen/b": [item("/chosen/b/c", folder: true), item("/chosen/b/d.txt")],
                    "/chosen/b/c": [item("/chosen/b/c/e.txt")]]
        let walked = try await ListingStub(tree: tree, reads: Reads()).listRecursively("/chosen")
        let files = tree.values.joined().filter { !$0.isFolder }
        let flat = RemoteListing(flat: Array(files), under: "/chosen")
        XCTAssertEqual(Set(flat.items.keys), Set(walked.items.keys))
        XCTAssertTrue(flat.complete)
        XCTAssertFalse(RemoteListing(flat: Array(files), under: "/chosen", complete: false).complete)

        // A name that is a file and a folder, and a folder spelled in two ways.
        let mixed = RemoteListing(flat: [item("/chosen/a"), item("/chosen/a/b"), item("/chosen/c/d")], under: "/chosen")
        XCTAssertEqual(Array(mixed.items.keys), ["c/d"])
        XCTAssertEqual(mixed.skippedUnsafeCount, 2)
        XCTAssertFalse(mixed.complete)
        let spelled = RemoteListing(flat: [item("/chosen/e\u{301}/x"), item("/chosen/\u{e9}/y"), item("/chosen/z")], under: "/chosen")
        XCTAssertEqual(Array(spelled.items.keys), ["z"])
        XCTAssertFalse(spelled.complete)
        // Two rows of one file that say different things, one outside, one unsafe.
        var other = item("/chosen/f")
        other.size = 9
        let rows = RemoteListing(flat: [item("/chosen/f"), other, item("/elsewhere/g"), item("/chosen/../h"), item("/chosen/i")], under: "/chosen")
        XCTAssertEqual(Array(rows.items.keys), ["i"])
        XCTAssertEqual(rows.skippedUnsafeCount, 4)
    }

    func testSeveralFoldersAreAskedForAtATime() async throws {
        let names = (0..<12).map { "f\($0)" }
        var tree = ["/chosen": names.map { item("/chosen/\($0)", folder: true) }]
        for name in names { tree["/chosen/\(name)"] = [item("/chosen/\(name)/file")] }
        let crowd = Crowd()
        let client = CrowdedStub(tree: tree, crowd: crowd)
        let listing = try await client.listRecursively("/chosen")
        XCTAssertEqual(listing.items.count, 12)
        XCTAssertTrue(listing.complete)
        let most = await crowd.most
        XCTAssertEqual(most, 4)
        // The limit is for folders too: the first and four in it are five.
        let cut = try await client.listRecursively("/chosen", limit: 5)
        XCTAssertEqual(cut.items.count, 4)
        XCTAssertFalse(cut.complete)
    }

    private actor Crowd {
        private(set) var most = 0
        private var inside = 0
        func enter() { inside += 1; most = max(most, inside) }
        func leave() { inside -= 1 }
    }

    private struct CrowdedStub: RemoteClient {
        let tree: [String: [RemoteItem]]
        let crowd: Crowd
        var simultaneousListings: Int { 4 }

        func list(_ path: String) async throws -> [RemoteItem] {
            await crowd.enter()
            try await Task.sleep(for: .milliseconds(30))
            // 9.3.1: 30 ms may not be enough for four to start on a busy Mac.
            // The first ones wait for the fourth; a fifth would have come in by now.
            for _ in 0..<200 where path != "/chosen" {
                let most = await crowd.most
                if most >= simultaneousListings { break }
                try await Task.sleep(for: .milliseconds(10))
            }
            await crowd.leave()
            return tree[path] ?? []
        }
        func download(_ path: String, to local: URL, moved: @escaping @Sendable (Int64) -> Void) async throws {}
        func upload(_ local: URL, to path: String, moved: @escaping @Sendable (Int64) -> Void) async throws {}
        func delete(_ path: String) async throws {}
        func makeFolder(_ path: String) async throws {}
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
        func download(_ path: String, to local: URL, moved: @escaping @Sendable (Int64) -> Void) async throws { XCTFail("No transfer in a listing test") }
        func upload(_ local: URL, to path: String, moved: @escaping @Sendable (Int64) -> Void) async throws { XCTFail("No transfer in a listing test") }
        func delete(_ path: String) async throws { XCTFail("No transfer in a listing test") }
        func makeFolder(_ path: String) async throws { XCTFail("No transfer in a listing test") }
    }
}
