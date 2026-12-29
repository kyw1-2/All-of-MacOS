import XCTest
@testable import AllOfMacOS

/// All requests terminate in a fake readback. Never touch macOS sound settings.
@MainActor
final class AudioAlertVolumeTests: XCTestCase {
    func testFailedScriptOrInvalidResponseIsNotReportedAsMuted() {
        XCTAssertEqual(AudioOutputService.alertVolumeReply(succeeded: true, output: "0\n"), 0)
        XCTAssertEqual(AudioOutputService.alertVolumeReply(succeeded: true, output: "100\n"), 100)
        XCTAssertNil(AudioOutputService.alertVolumeReply(succeeded: false, output: "0\n"))
        for value in ["", "101", "-1", "50\n0", "not readable"] {
            XCTAssertNil(AudioOutputService.alertVolumeReply(succeeded: true, output: value))
        }
    }

    func testUnavailableReadLocksControlsUntilRetryWithoutGuessing() async {
        var readings: [Double?] = [nil, .nan, .infinity, 36]
        let alerts = AudioAlertVolume { request in
            XCTAssertNil(request)
            return readings.removeFirst()
        }
        for _ in 0..<3 {
            await alerts.refresh()
            XCTAssertEqual(alerts.state, .unavailable)
            XCTAssertNil(alerts.muteTarget)
            XCTAssertNil(alerts.set(0))
        }
        await alerts.refresh()
        XCTAssertEqual(alerts.state, .ready(36))
        XCTAssertEqual(alerts.muteTarget, 0)
    }

    func testSilentFirstReadDoesNotOfferAnArbitraryUnmuteLevel() async {
        var requests: [Int?] = []
        let alerts = AudioAlertVolume { request in
            requests.append(request)
            return Double(request ?? 0)
        }
        await alerts.refresh()
        XCTAssertEqual(alerts.state, .ready(0))
        XCTAssertNil(alerts.muteTarget)
        XCTAssertNil(alerts.set(.nan))
        XCTAssertNil(alerts.set(101))
        XCTAssertNil(alerts.set(0))
        await alerts.set(42.6)?.value
        XCTAssertEqual(alerts.state, .ready(43))
        XCTAssertEqual(alerts.muteTarget, 0)
        let operation = alerts.set(0)
        XCTAssertEqual(alerts.state, .applying(0))
        XCTAssertNil(alerts.muteTarget)
        await operation?.value
        XCTAssertEqual(alerts.state, .ready(0))
        XCTAssertEqual(alerts.muteTarget, 43)
        XCTAssertEqual(requests, [nil, 43, 0])
    }

    func testFailedOrMismatchedWriteNeverClaimsMutedAndRetryOnlyReads() async {
        for reply: Double? in [nil, 21, .nan] {
            var requests: [Int?] = []
            let alerts = AudioAlertVolume { request in
                requests.append(request)
                return request == nil ? 39 : reply
            }
            await alerts.refresh()
            await alerts.set(0)?.value
            XCTAssertEqual(alerts.state, .unconfirmed)
            XCTAssertNil(alerts.muteTarget)
            XCTAssertNil(alerts.set(50))
            await alerts.refresh()
            XCTAssertEqual(alerts.state, .ready(39))
            XCTAssertEqual(requests, [nil, 0, nil])
        }
    }

    func testDragKeepsOnlyLatestPendingValueAndIgnoresSupersededFailure() async {
        weak var control: AudioAlertVolume?
        var writes: [Int] = []
        let alerts = AudioAlertVolume { request in
            guard let request else { return 12 }
            writes.append(request)
            if writes.count == 1 {
                for next in 21...100 { XCTAssertNil(control?.set(Double(next))) }
                await control?.refresh()
                XCTAssertEqual(control?.state, .applying(100))
                return nil
            }
            return Double(request)
        }
        control = alerts
        await alerts.refresh()
        await alerts.set(20)?.value
        XCTAssertEqual(writes, [20, 100])
        XCTAssertEqual(alerts.state, .ready(100))
    }

    func testOldReadCannotReplaceNewerResult() async {
        weak var control: AudioAlertVolume?
        var reads = 0
        let alerts = AudioAlertVolume { request in
            XCTAssertNil(request)
            reads += 1
            if reads == 1 {
                await control?.refresh()
                return 0
            }
            return 78
        }
        control = alerts
        await alerts.refresh()
        XCTAssertEqual(alerts.state, .ready(78))
        XCTAssertEqual(reads, 2)
    }

    func testStaleMenuCannotReverseActionOrRestoreDifferentVolume() async {
        var writes: [Int] = []
        let alerts = AudioAlertVolume { request in
            if let request { writes.append(request) }
            return Double(request ?? 40)
        }
        await alerts.refresh()
        let firstMute = alerts.muteTarget
        await alerts.applyMuteTarget(firstMute)?.value
        let firstUnmute = alerts.muteTarget
        XCTAssertNil(alerts.applyMuteTarget(firstMute))
        await alerts.set(23)?.value
        XCTAssertNil(alerts.applyMuteTarget(firstUnmute))
        await alerts.applyMuteTarget(alerts.muteTarget)?.value
        XCTAssertNil(alerts.applyMuteTarget(firstUnmute))
        await alerts.applyMuteTarget(alerts.muteTarget)?.value
        XCTAssertEqual(writes, [0, 23, 0, 23])
        XCTAssertEqual(alerts.state, .ready(23))
    }

    func testInvalidInjectedReadNeverFallsThroughToAppleScript() async {
        let result = await AudioOutputService.loadSystemAlertVolumePercent(read: { .nan })
        XCTAssertNil(result)
    }
}
