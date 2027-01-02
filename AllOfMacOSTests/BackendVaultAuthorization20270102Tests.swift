import Foundation
import Security
@testable import AllOfMacOS
import XCTest

@MainActor
final class BackendVaultAuthorization20270102Tests: XCTestCase {
    private final class Fake: TwoFactorSecretStore {
        var storage: [String: Data] = [:]
        var reads = 0
        var writes = 0
        var refuseDelete = false

        func read(_ account: String) -> (OSStatus, Data?) {
            reads += 1
            return storage[account].map { (errSecSuccess, $0) } ?? (errSecItemNotFound, nil)
        }

        func set(_ data: Data?, account: String, label: String) -> OSStatus {
            writes += 1
            if data == nil, refuseDelete { return errSecInteractionNotAllowed }
            storage[account] = data
            return errSecSuccess
        }
    }

    private func fixture(_ screen: AOMScreenUse? = nil) throws -> (TwoFactorVault, Fake, URL) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("aom-vault-fixture-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let fake = Fake()
        let vault = TwoFactorVault(fileURL: folder.appendingPathComponent("accounts.json"), keychain: fake, screen: screen)
        return (vault, fake, folder)
    }

    func testScreenLockClearsSecretsAndForbidsAccountMutations() async throws {
        let session = NotificationCenter()
        let screen = AOMScreenUse(workspace: NotificationCenter(), session: session)
        let (vault, fake, folder) = try fixture(screen)
        defer { try? FileManager.default.removeItem(at: folder) }
        XCTAssertThrowsError(try vault.add(link: "JBSWY3DPEHPK3PXP")) {
            XCTAssertEqual($0 as? TwoFactorVault.AddError, .locked)
        }
        XCTAssertEqual(fake.writes, 0)
        let unlocked = await vault.unlock()
        XCTAssertTrue(unlocked)
        let account = try vault.add(link: "JBSWY3DPEHPK3PXP", fallbackName: "Fixture")
        XCTAssertNotNil(vault.code(for: account))
        XCTAssertEqual(vault.cachedSecretCount, 1)
        session.post(name: Notification.Name("com.apple.screenIsLocked"), object: nil)
        XCTAssertFalse(vault.isUnlocked)
        XCTAssertEqual(vault.cachedSecretCount, 0)
        XCTAssertFalse(vault.remove(account))
        XCTAssertEqual(fake.writes, 1)
        let rejected = await vault.unlock()
        XCTAssertFalse(rejected)
        session.post(name: Notification.Name("com.apple.screenIsUnlocked"), object: nil)
        XCTAssertFalse(vault.isUnlocked, "unlock does not revive itself")
    }

    func testRemovedAccountCannotReadOrReturnAnOrphanedCode() async throws {
        let (vault, fake, folder) = try fixture()
        defer { try? FileManager.default.removeItem(at: folder) }
        _ = await vault.unlock()
        let account = try vault.add(link: "JBSWY3DPEHPK3PXP", fallbackName: "Fixture")
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertNotNil(vault.code(for: account, at: now))
        fake.refuseDelete = true
        XCTAssertTrue(vault.remove(account))
        XCTAssertNotNil(fake.storage[account.id.uuidString], "simulated keychain deletion failed")
        XCTAssertNil(vault.code(for: account, at: now))
        XCTAssertNil(vault.code(for: account, at: now.addingTimeInterval(30)))
        XCTAssertEqual(fake.reads, 0)
    }

    func testScanCannotWriteIntoAReplacementUnlock() async throws {
        let (vault, fake, folder) = try fixture()
        defer { try? FileManager.default.removeItem(at: folder) }
        _ = await vault.unlock()
        let reading = expectation(description: "synthetic scan suspended")
        var result: CheckedContinuation<[String], Never>?
        let scan = Task { @MainActor in
            await vault.scanScreen(readPayloads: {
                await withCheckedContinuation { continuation in
                    result = continuation
                    reading.fulfill()
                }
            })
        }
        await fulfillment(of: [reading], timeout: 3)
        vault.lock()
        _ = await vault.unlock()
        try XCTUnwrap(result).resume(returning: ["otpauth://totp/Fixture:demo?secret=JBSWY3DPEHPK3PXP"])
        let message = await scan.value
        XCTAssertEqual(message, "Scan ended. Nothing was added.")
        XCTAssertTrue(vault.accounts.isEmpty)
        XCTAssertEqual(fake.writes, 0)
    }
}
