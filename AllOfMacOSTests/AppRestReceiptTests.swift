import AOMCore
import Darwin
import Foundation
import XCTest
@testable import AllOfMacOS

final class AppRestReceiptTests: XCTestCase {
    private let owner = AppRestProcess(pid: 40001, started: 901)
    private let entry = AppRestRecovery.Entry(process: .init(pid: 40002, started: 902), resume: true)

    private func fixture(_ body: (AppRestReceiptStore, URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }
        try body(AppRestReceiptStore(base: root), root.appendingPathComponent(AppRestReceiptStore.directoryName))
    }

    func testLiveParentRawArgumentsAndReplayCannotRecover() throws {
        try fixture { store, dir in
            let plan = try XCTUnwrap(AppRestRecovery.encode([entry]))
            let receipt = try store.arm(plan, owner: owner)
            var restored = [AppRestRecovery.Entry]()
            for invalid in [plan, "../" + receipt.id, receipt.id.lowercased(), UUID().uuidString] where invalid != receipt.id {
                XCTAssertFalse(store.consume(invalid, ownerGone: { _ in true }, restore: { _ in XCTFail() }))
            }
            XCTAssertFalse(store.consume(receipt.id, ownerGone: { _ in false }, restore: { _ in XCTFail() }))
            XCTAssertTrue(receipt.isPresent)
            XCTAssertTrue(store.consume(receipt.id, ownerGone: { $0 == owner }, restore: { restored = $0 }))
            XCTAssertEqual(restored, [entry])
            XCTAssertFalse(receipt.isPresent)
            XCTAssertFalse(store.consume(receipt.id, ownerGone: { _ in true }, restore: { _ in XCTFail() }))
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path), [])
        }
    }

    func testDisarmCleansOwnReceiptButPreservesReplacement() throws {
        try fixture { store, dir in
            let plan = try XCTUnwrap(AppRestRecovery.encode([entry]))
            let removed = try store.arm(plan, owner: owner)
            removed.discard()
            XCTAssertFalse(removed.isPresent)
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path), [])
            let original = try store.arm(plan, owner: owner)
            let file = dir.appendingPathComponent(original.id)
            try FileManager.default.moveItem(at: file, to: dir.appendingPathComponent("previous"))
            let replacement = Data("unrelated".utf8)
            try replacement.write(to: file)
            XCTAssertEqual(chmod(file.path, 0o600), 0)
            XCTAssertFalse(original.isPresent)
            original.discard()
            XCTAssertEqual(try Data(contentsOf: file), replacement)
            XCTAssertFalse(store.consume(original.id, ownerGone: { _ in true }, restore: { _ in XCTFail() }))
        }
    }

    func testRejectsReceiptSymlinkHardLinkAndBroadModes() throws {
        try fixture { store, dir in
            let plan = try XCTUnwrap(AppRestRecovery.encode([entry]))
            let receipt = try store.arm(plan, owner: owner)
            let file = dir.appendingPathComponent(receipt.id), other = dir.appendingPathComponent("other")
            try FileManager.default.moveItem(at: file, to: other)
            try FileManager.default.createSymbolicLink(at: file, withDestinationURL: other)
            XCTAssertFalse(store.consume(receipt.id, ownerGone: { _ in true }, restore: { _ in XCTFail() }))
            try FileManager.default.removeItem(at: file)
            XCTAssertEqual(link(other.path, file.path), 0)
            XCTAssertFalse(store.consume(receipt.id, ownerGone: { _ in true }, restore: { _ in XCTFail() }))
            try FileManager.default.removeItem(at: other)
            XCTAssertEqual(chmod(file.path, 0o644), 0)
            XCTAssertFalse(store.consume(receipt.id, ownerGone: { _ in true }, restore: { _ in XCTFail() }))
            XCTAssertEqual(chmod(file.path, 0o600), 0)
            XCTAssertEqual(chmod(dir.path, 0o755), 0)
            XCTAssertFalse(store.consume(receipt.id, ownerGone: { _ in true }, restore: { _ in XCTFail() }))
            XCTAssertThrowsError(try store.arm(plan, owner: owner))
        }
    }

    func testConcurrentHelpersCanOnlyClaimTheReceiptOnce() throws {
        try fixture { store, dir in
            let plan = try XCTUnwrap(AppRestRecovery.encode([entry]))
            let id = try store.arm(plan, owner: owner).id
            let calls = AOMLocked(0)
            DispatchQueue.concurrentPerform(iterations: 8) { _ in
                _ = store.consume(id, ownerGone: { _ in true }, restore: { _ in calls.withValue { $0 += 1 } })
            }
            XCTAssertEqual(calls.value, 1)
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path), [])
        }
    }
}
