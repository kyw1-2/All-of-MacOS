import AppKit
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// Pure checks only: no live AX, layout switching, devices or user defaults.
@MainActor
final class AOM748FlowDefectTests: XCTestCase {
    func testSnapCenterTracksTheDragAfterTheFirstConfirmedMove() throws {
        let screen = CGRect(x: 0, y: 0, width: 1000, height: 1000)
        let start = CGPoint(x: 250, y: 880)
        let drag = try XCTUnwrap(SnapDragCenter(frame: CGRect(x: 100, y: 100, width: 400, height: 200),
                                                pointer: start, primaryTop: screen.maxY))
        XCTAssertEqual(drag.at(start), CGPoint(x: 300, y: 800), "AX y=200 is Cocoa y=800")
        let pointer = CGPoint(x: 450, y: 580)
        let centered = drag.at(pointer)
        XCTAssertEqual(centered, CGPoint(x: 500, y: 500))
        let zone = CustomSnapZone.Layout.center.zone()
        let cursor = try XCTUnwrap(WindowGeometry.screenEdgeDropPoint(pointer, screen: screen, visible: screen))
        let fallback = try XCTUnwrap(WindowGeometry.screenEdgeDropPoint(centered, screen: screen, visible: screen))
        XCTAssertFalse(zone.hit(x: cursor.x, y: cursor.y))
        XCTAssertTrue(zone.hit(x: fallback.x, y: fallback.y))
    }

    func testSnapCenterCanBeAboveAndLeftOfPrimaryAndDropUsesActualFrame() throws {
        let pointer = CGPoint(x: -275, y: 1490)
        let preview = try XCTUnwrap(SnapDragCenter(frame: CGRect(x: -400, y: -500, width: 300, height: 200),
                                                   pointer: pointer, primaryTop: 1000))
        XCTAssertEqual(preview.at(pointer), CGPoint(x: -250, y: 1400))
        let release = CGPoint(x: -275, y: 1600)
        let constrained = try XCTUnwrap(SnapDragCenter(frame: CGRect(x: -400, y: -520, width: 300, height: 200),
                                                       pointer: release, primaryTop: 1000))
        XCTAssertNotEqual(preview.at(release), constrained.at(release))
        XCTAssertEqual(constrained.at(release), CGPoint(x: -250, y: 1420))
        for rect in [CGRect.zero, .null, .infinite] {
            XCTAssertNil(SnapDragCenter(frame: rect, pointer: release, primaryTop: 1000))
        }
    }

    func testInputBadgeInSecondaryMenuBarOrDockStaysOnThatDisplay() {
        let frames = [CGRect(x: 0, y: 0, width: 1000, height: 800),
                      CGRect(x: -1000, y: 0, width: 1000, height: 800)]
        let visible = [frames[0], CGRect(x: -1000, y: 60, width: 1000, height: 714)]
        for y in [CGFloat(790), 20] {
            let frame = InputSourceBadgeLogic.frame(size: CGSize(width: 34, height: 30),
                                                    anchor: CGRect(x: -100, y: y, width: 0, height: 0),
                                                    isCaret: false, screens: visible, screenFrames: frames)
            XCTAssertTrue(visible[1].contains(frame), "\(frame) should stay on the second screen")
        }
    }

    func testInputBadgeAtDisplaySeamUsesTheActualContainingDisplay() {
        let screens = [CGRect(x: 0, y: 0, width: 1000, height: 800),
                       CGRect(x: 1000, y: 0, width: 1000, height: 800)]
        let frame = InputSourceBadgeLogic.frame(size: CGSize(width: 34, height: 30),
                                                anchor: CGRect(x: 1000, y: 60, width: 1, height: 16),
                                                isCaret: true, screens: screens, screenFrames: screens)
        XCTAssertTrue(screens[1].contains(frame))
    }

    func testSavedLayoutIsIdentifiableUntilItReturns() {
        let source = InputSources.Source(id: "com.apple.inputmethod.Korean.2SetKorean", name: "두벌식")
        XCTAssertEqual(InputSourcesSettingsModel.missingSourceLabel(for: source.id, in: []), "Not Enabled (2SetKorean)")
        XCTAssertNil(InputSourcesSettingsModel.missingSourceLabel(for: source.id, in: [source]))
    }

    func testAudioInputPickerDoesNotSubstituteTheFirstMicDuringReconnect() {
        let first = AudioOutputDevice(id: 7, uid: "builtin", name: "Microphone")
        let replacement = AudioOutputDevice(id: 9, uid: "usb", name: "Microphone")
        let empty = AudioInputPickerSnapshot()
        XCTAssertEqual(empty.unavailableLabel, "No Input Device")
        XCTAssertEqual(empty.selectedUID, "")
        let stale = AudioInputPickerSnapshot(devices: [first], currentID: replacement.id)
        XCTAssertEqual(stale.unavailableLabel, "Current Input Unavailable")
        XCTAssertEqual(stale.selectedUID, "")
        let ready = AudioInputPickerSnapshot(devices: [first, replacement], currentID: replacement.id)
        XCTAssertNil(ready.unavailableLabel)
        XCTAssertEqual(ready.selectedUID, replacement.uid)
    }

    func testRecordedDropoutWithoutAnOverloadDoesNotGetAnAllClear() {
        let now = Date(timeIntervalSince1970: 2_000_000)
        func gap(_ offset: TimeInterval) -> AudioIncidents.Gap {
            let context = AudioGapContext(missingFrames: 256, intervalMicros: 8_008, cause: .lateEntry,
                                          silentBefore: false, sampleTimeValid: true, inputFrames: 128,
                                          frames: 128, renderBeforeMicros: 30, renderAfterMicros: 31)
            return AudioIncidents.Gap(time: now.addingTimeInterval(offset), source: "app:test",
                                      receiver: "rx-test", session: 1, sampleRate: 48_000, context: context)
        }
        let grouping = AudioIncidents.group([gap(-1805), gap(-4), gap(-3.7), gap(10)])
        let snapshot = AudioEventLog.Snapshot(events: [], sinceReset: [:], resetAt: now, lost: 0, grouping: grouping)
        let recent = AudioGlitchAdvisor.recent(in: snapshot, now: now)
        XCTAssertEqual(recent.dropouts, 1, "two recent gaps are one incident; ignore old and future incidents")
        XCTAssertEqual(recent.overloads, 0)
        let report = AudioGlitchAdvisor.report(recent: recent, causes: [], top: [], physical: 8_000_000_000)
        XCTAssertEqual(report.title, "HomePod audio dropped out")
        XCTAssertTrue(report.detail.contains("1 dropout in the last 30 minutes"))
        let quiet = AudioGlitchAdvisor.recent(in: snapshot, now: now, window: 2)
        XCTAssertEqual(quiet.dropouts, 0)
    }

    func testLatestStreamStartIsNotReportedAsTheTimeOfFailure() throws {
        let now = Date(timeIntervalSince1970: 2_000_000)
        let latest = AudioHistoryRecord(kind: .endedWhileStreaming, time: now.addingTimeInterval(-300), version: "7.48")
        let older = AudioHistoryRecord(kind: .endedWhileStreaming, time: now.addingTimeInterval(-800), version: "7.47")
        let future = AudioHistoryRecord(kind: .endedWhileStreaming, time: now.addingTimeInterval(100), version: "future")
        let summary = try XCTUnwrap(AudioIncidentHistory.summary([latest, older, future], now: now))
        XCTAssertTrue(summary.contains("2 times"))
        XCTAssertTrue(summary.contains("Last stream started \(latest.time.formatted(date: .abbreviated, time: .shortened)) with AOM 7.48"))
        XCTAssertTrue(summary.contains("end time unknown"))
        XCTAssertNil(AudioIncidentHistory.summary([future], now: now))
    }
}
