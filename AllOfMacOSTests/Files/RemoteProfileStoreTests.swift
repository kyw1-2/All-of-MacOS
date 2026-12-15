import Foundation
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// Isolated in-memory receipts only. No defaults, Keychain, transfers or system tools.
final class RemoteProfileStoreTests: XCTestCase {
    private final class Fixture {
        var data: Data?
        var destination: String
        var uploadAtWrite = [String]()
        var ignoreProfiles = false
        var ignoreUpload = false
        var denyInsert = false
        var denyRemoval: UUID?
        var stored = [UUID]()
        var removed = [UUID]()

        init(_ profiles: [RemoteConnection]) throws {
            data = try JSONEncoder().encode(profiles)
            destination = profiles.first?.id.uuidString ?? ""
        }

        var store: RemoteProfileStore {
            RemoteProfileStore(read: { self.data }, write: { value in
                self.uploadAtWrite.append(self.destination)
                if !self.ignoreProfiles { self.data = value }
            },
                               upload: { self.destination }, selectUpload: { if !self.ignoreUpload { self.destination = $0 } },
                               setSecret: { profile, value in
                if value == nil {
                    guard self.denyRemoval != profile.id else { return false }
                    self.removed.append(profile.id)
                } else {
                    guard !self.denyInsert else { return false }
                    self.stored.append(profile.id)
                }
                return true
            })
        }
    }

    private let original = RemoteConnection(name: "Work", kind: .webdav, address: "https://files.invalid", user: "editor")

    func testCosmeticEditKeepsExistingIdentityAndUploadChoice() throws {
        let fixture = try Fixture([original])
        var draft = original
        draft.name = "Projects"
        let receipt = try fixture.store.commit([original], original: original, draft: draft)
        XCTAssertEqual(receipt.profiles, [draft])
        XCTAssertFalse(receipt.uploadDisabled)
        XCTAssertEqual(fixture.destination, original.id.uuidString)
        XCTAssertTrue(fixture.stored.isEmpty && fixture.removed.isEmpty)
    }

    func testAuthenticatedTargetChangesRequireReentryAndUseDistinctWireScope() throws {
        let s3 = RemoteConnection(name: "Storage", kind: .s3, address: "", user: "owner", bucket: "media", region: "east")
        var renamed = original, moved = original, otherKind = original, bucket = s3, region = s3
        renamed.user = "reviewer"
        moved.address += ":8443"
        otherKind.kind = .s3
        bucket.bucket = "reports"
        region.region = "west"
        for (source, draft) in [(original, renamed), (original, moved), (original, otherKind), (s3, bucket), (s3, region)] {
            let fixture = try Fixture([source])
            let old = fixture.data
            XCTAssertThrowsError(try fixture.store.commit([source], original: source, draft: draft)) {
                XCTAssertEqual($0 as? RemoteProfileStore.Failure, .missing)
            }
            XCTAssertEqual(fixture.data, old)
            XCTAssertEqual(fixture.destination, source.id.uuidString)
            XCTAssertTrue(fixture.stored.isEmpty && fixture.removed.isEmpty)
        }
        var a = original, b = original
        a.user = "caf\u{e9}"
        b.user = "cafe\u{301}"
        XCTAssertNotEqual(RemoteCredentialScope(a), RemoteCredentialScope(b))
    }

    func testChangedServerSeparatesCredentialsAndRequiresExplicitUploadSelection() throws {
        let fixture = try Fixture([original])
        var draft = original
        draft.address = "https://archive.invalid"
        let receipt = try fixture.store.commit([original], original: original, draft: draft, secret: UUID().uuidString)
        let saved = try XCTUnwrap(receipt.saved)
        XCTAssertNotEqual(saved.id, original.id)
        XCTAssertEqual(fixture.stored, [saved.id])
        XCTAssertEqual(fixture.removed, [original.id])
        XCTAssertEqual(fixture.destination, "")
        XCTAssertTrue(receipt.uploadDisabled)
        XCTAssertEqual(try JSONDecoder().decode([RemoteConnection].self, from: XCTUnwrap(fixture.data)), [saved])
    }

    func testAnonymousAndSFTPDoNotStoreHiddenInputOrRetargetOtherUploads() throws {
        let other = RemoteConnection(name: "Other", kind: .webdav, address: "https://other.invalid")
        var anonymous = original, ssh = original
        anonymous.user = ""
        ssh.kind = .sftp
        ssh.address = "archive.invalid"
        for draft in [anonymous, ssh] {
            let fixture = try Fixture([other, original])
            let receipt = try fixture.store.commit([other, original], original: original, draft: draft, secret: UUID().uuidString)
            XCTAssertNotEqual(receipt.saved?.id, original.id)
            XCTAssertTrue(fixture.stored.isEmpty)
            XCTAssertEqual(fixture.removed, [original.id])
            XCTAssertEqual(fixture.destination, other.id.uuidString)
            XCTAssertFalse(receipt.uploadDisabled)
        }
    }

    func testFailedCommitPreservesOriginalAndRollsBackOnlyStagedEntry() throws {
        var moved = original
        moved.address = "https://new.invalid"
        for step in 0..<4 {
            let fixture = try Fixture([original])
            fixture.denyInsert = step == 0
            fixture.ignoreProfiles = step == 1
            fixture.ignoreUpload = step == 2
            fixture.denyRemoval = step == 3 ? original.id : nil
            let old = fixture.data
            XCTAssertThrowsError(try fixture.store.commit([original], original: original, draft: moved, secret: UUID().uuidString))
            XCTAssertEqual(fixture.data, old)
            XCTAssertEqual(fixture.destination, original.id.uuidString)
            XCTAssertEqual(fixture.removed, fixture.stored)
            XCTAssertFalse(fixture.removed.contains(original.id))
        }
    }

    func testRejectedRemovalAndRejectedSameServerUpdatePreserveSelection() throws {
        let fixture = try Fixture([original])
        let old = fixture.data
        fixture.denyRemoval = original.id
        XCTAssertThrowsError(try fixture.store.commit([original], original: original, draft: nil))
        fixture.denyInsert = true
        var edited = original
        edited.name = "New name"
        XCTAssertThrowsError(try fixture.store.commit([original], original: original, draft: edited, secret: UUID().uuidString))
        XCTAssertEqual(fixture.data, old)
        XCTAssertEqual(fixture.destination, original.id.uuidString)
        XCTAssertTrue(fixture.stored.isEmpty && fixture.removed.isEmpty)
    }

    func testStaleOrInvalidDraftDoesNotReachEitherStore() throws {
        let fixture = try Fixture([original])
        let old = fixture.data
        var stale = original, invalid = original
        stale.user = "different"
        invalid.address = ""
        XCTAssertThrowsError(try fixture.store.commit([original], original: stale, draft: stale))
        XCTAssertThrowsError(try fixture.store.commit([original], original: original, draft: invalid, secret: UUID().uuidString))
        XCTAssertThrowsError(try fixture.store.commit([original], original: nil, draft: original))
        XCTAssertEqual(fixture.data, old)
        XCTAssertEqual(fixture.destination, original.id.uuidString)
        XCTAssertTrue(fixture.stored.isEmpty && fixture.removed.isEmpty)
    }

    func testNewUploadScopeRequiresReselectionButPreservesAuthentication() throws {
        var folder = original, publicLink = original, signed = original
        folder.rootPath = "/photos"
        publicLink.publicBaseURL = "https://gallery.invalid"
        signed.kind = .s3
        signed.bucket = "pictures"
        var lifetime = signed
        lifetime.signedLinkDays = 3
        for (source, draft) in [(original, folder), (original, publicLink), (signed, lifetime)] {
            let fixture = try Fixture([source])
            let receipt = try fixture.store.commit([source], original: source, draft: draft)
            XCTAssertEqual(receipt.saved?.id, source.id)
            XCTAssertTrue(fixture.stored.isEmpty && fixture.removed.isEmpty)
            XCTAssertTrue(receipt.uploadDisabled)
            XCTAssertEqual(fixture.destination, "")
            XCTAssertEqual(fixture.uploadAtWrite, [""])
            XCTAssertFalse(RemoteUploadScope(source).isSelected(source.id.uuidString, in: receipt.profiles))
        }
    }

    func testCaptureRechecksExactlyOneApprovedDestinationAfterPreparation() {
        let scope = RemoteUploadScope(original)
        let id = original.id.uuidString
        var rename = original, moved = original
        rename.name = "Display name"
        moved.user = "different"
        XCTAssertTrue(scope.isSelected(id, in: [rename]))
        XCTAssertFalse(scope.isSelected(nil, in: [original]))
        XCTAssertFalse(scope.isSelected("", in: [original]))
        XCTAssertFalse(scope.isSelected(UUID().uuidString, in: [original]))
        XCTAssertFalse(scope.isSelected(id, in: []))
        XCTAssertFalse(scope.isSelected(id, in: [original, original]))
        XCTAssertFalse(scope.isSelected(id, in: [moved]))
    }
}
