import XCTest
@testable import AOMCore
@testable import AllOfMacOS

final class RemoteListingTrust20270102Tests: XCTestCase {
    private func row(_ path: String = "/report.txt", size: Int64 = 5, modified: Date? = Date(timeIntervalSince1970: 10)) -> RemoteItem {
        RemoteItem(path: path, name: (path as NSString).lastPathComponent, isFolder: false, size: size, modified: modified)
    }

    private actor Server: RemoteClient {
        let browser: RemoteDirectoryListing
        let listing: RemoteDirectoryListing
        private(set) var legacyCalls = 0
        private(set) var deleted = 0

        init(browser: RemoteDirectoryListing, listing: RemoteDirectoryListing) {
            self.browser = browser
            self.listing = listing
        }
        func browseDirectory(_ path: String) async throws -> RemoteDirectoryListing { browser }
        func listDirectory(_ path: String) async throws -> RemoteDirectoryListing { listing }
        func list(_ path: String) async throws -> [RemoteItem] { legacyCalls += 1; return [] }
        func download(_ path: String, to local: URL, moved: @escaping @Sendable (Int64) -> Void) async throws {}
        func upload(_ local: URL, to path: String, moved: @escaping @Sendable (Int64) -> Void) async throws {}
        func delete(_ path: String) async throws { deleted += 1 }
        func makeFolder(_ path: String) async throws {}
    }

    func testAllUploadClientsUseTrustedListingAndRetainUnknownState() async throws {
        for listing in [RemoteDirectoryListing(complete: false),
                        RemoteDirectoryListing(skippedUnsafeCount: 1, mayHideAddressableItems: true)] {
            let server = Server(browser: listing, listing: listing)
            let result = try await RemoteTransfer.items(in: "/", client: server)
            XCTAssertNil(result)
            let legacyCalls = await server.legacyCalls
            XCTAssertEqual(legacyCalls, 0, "the unchecked name-only path must not bypass the upload question")
        }
        let complete = RemoteDirectoryListing()
        let server = Server(browser: complete, listing: complete)
        let result = try await RemoteTransfer.items(in: "/", client: server)
        XCTAssertEqual(result?.count, 0, "a proven empty directory is different from an unknown one")
    }

    func testConflictingButAddressableRowsCannotAuthorizeUploadOrDeleteByAbsence() {
        let item = row()
        let listing = RemoteDirectoryListing(items: [item, row(size: 55)]).checked(in: "/")
        XCTAssertTrue(listing.items.isEmpty)
        XCTAssertTrue(listing.mayHideAddressableItems)
        XCTAssertNil(RemoteTransfer.uploadListing(listing))
        XCTAssertFalse(RemoteFilesModel.reviewedForDeletion(item, in: listing))
        XCTAssertFalse(RemoteFilesModel.reviewedForDeletion(row(modified: nil),
                        in: RemoteDirectoryListing(items: [row(modified: nil)])))
        XCTAssertTrue(RemoteFilesModel.reviewedForDeletion(item, in: RemoteDirectoryListing(items: [item], complete: false)))
    }

    func testMissingDAVCollectionCannotBeMistakenForCompleteWhenOtherRowsAreBad() throws {
        let base = try XCTUnwrap(URL(string: "https://example.invalid/dav"))
        let xml = """
        <d:multistatus xmlns:d="DAV:">
          <d:response><d:href>/dav/folder/failed.txt</d:href><d:status>HTTP/1.1 403 Forbidden</d:status></d:response>
        </d:multistatus>
        """
        let listing = WebDAVParser.directory(Data(xml.utf8), base: base, folder: "/folder")
        XCTAssertTrue(listing.isCut)
        XCTAssertTrue(listing.mayHideAddressableItems)
        XCTAssertNil(RemoteTransfer.uploadListing(listing))
    }

    @MainActor func testPartialBrowserStateAndUnobservedDeleteNeverBecomeSuccess() async throws {
        let item = row(), browse = RemoteDirectoryListing(items: [item], complete: false)
        let server = Server(browser: browse, listing: RemoteDirectoryListing(complete: false))
        let conn = RemoteConnection(name: "Fixture", kind: .webdav, address: "https://example.invalid")
        let model = RemoteFilesModel([conn]) { _ in server }
        model.open(conn.id)
        for _ in 0..<100 where model.items.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(model.listingIncomplete)
        let pinned = try XCTUnwrap(model.items.first.flatMap { model.pin($0) })
        XCTAssertTrue(model.delete(pinned))
        let job = try XCTUnwrap(model.tasks.last)
        for _ in 0..<100 where !job.state.isEnded { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(job.state.end?.kind, .failed)
        let deleted = await server.deleted
        XCTAssertEqual(deleted, 0)
    }
}
