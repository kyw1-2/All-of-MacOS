import XCTest
@testable import AOMCore

final class EjectDiagnostics20270102Tests: XCTestCase {
    private func pin(_ inode: UInt64) -> EjectDiagnostics.Pin {
        .init(device: 11, inode: inode, fsid: Data([1, 2]), mountSource: Data([4]), uuid: "synthetic")
    }

    private func target() -> EjectDiagnostics.Target {
        .init(url: URL(fileURLWithPath: "/Volumes/Demo"), name: "Demo", available: 100, capacity: 200, pin: pin(1))
    }

    func testChangedOrUnobservableMountIsNeverEjected() {
        let target = target()
        for observation in [EjectDiagnostics.Observation.present(pin(2)), .absent, .unknown] {
            XCTAssertEqual(EjectDiagnostics.attempt(target, current: { _ in observation }, eject: { _ in XCTFail("must not eject another or unknown mount") }), .changed)
        }
    }

    func testReturnDoesNotProveEjectionWithoutObservedUnmount() {
        let target = target()
        for (after, result) in [(EjectDiagnostics.Observation.absent, EjectDiagnostics.Outcome.ejected),
                                (.unknown, .notConfirmed), (.present(pin(1)), .notConfirmed), (.present(pin(2)), .notConfirmed)] {
            var issued = false
            let outcome = EjectDiagnostics.attempt(target, current: { _ in issued ? after : .present(target.pin) },
                                                    eject: { url in XCTAssertEqual(url, target.url); issued = true })
            XCTAssertTrue(issued)
            XCTAssertEqual(outcome, result)
        }
    }

    func testRefusalAndRelatedPathScopeNotPrefix() {
        let target = target()
        let outcome = EjectDiagnostics.attempt(target, current: { _ in .present(target.pin) }, eject: { _ in
            throw NSError(domain: "SyntheticDissent", code: 50, userInfo: [NSLocalizedDescriptionKey: "In use"])
        })
        XCTAssertEqual(outcome, .refused(domain: "SyntheticDissent", code: 50, description: "In use"))
        XCTAssertTrue(EjectDiagnostics.includes(URL(fileURLWithPath: "/Volumes/Demo/Work/a"), in: target.url))
        XCTAssertFalse(EjectDiagnostics.includes(URL(fileURLWithPath: "/Volumes/Demo 2/Work/a"), in: target.url))
        XCTAssertFalse(EjectDiagnostics.includes(URL(fileURLWithPath: "/Volumes/Demo/../Other"), in: target.url))
    }
}
