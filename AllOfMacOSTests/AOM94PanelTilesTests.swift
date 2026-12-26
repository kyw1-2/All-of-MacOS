@testable import AllOfMacOS
@testable import AOMCore
import AppKit
import XCTest

/// 9.4 (U16): the menu bar panel's tiles.
@MainActor
final class AOM94PanelTilesTests: XCTestCase {
    private func middle(_ layout: AOMTileLayout, _ id: String) -> CGPoint {
        let place = layout.placed().first { $0.spec.id == id }!
        let frame = AOMTileLayout.frame(column: place.column, row: place.row, size: place.spec.size,
                                        unit: AOMSize.tileUnit, height: AOMSize.tileRow, gap: AOMSpace.tileGap)
        return CGPoint(x: frame.midX, y: frame.midY)
    }

    private func moving(_ layout: AOMTileLayout, _ id: String, to point: CGPoint) -> AOMTileLayout {
        layout.moving(id, to: point, unit: AOMSize.tileUnit, height: AOMSize.tileRow, gap: AOMSpace.tileGap)
    }

    // MARK: In the hand

    /// Shelf is dropped where Area is: it lies there, and the rest keep their order.
    func testATileGoesWhereItIsDropped() {
        let start = AOMTileLayout.standard
        let moved = moving(start, "shelf", to: middle(start, "captureArea"))
        XCTAssertEqual(middle(moved, "shelf"), middle(start, "captureArea"))
        XCTAssertEqual(moved.tiles.map(\.id).filter { $0 != "shelf" }, start.tiles.map(\.id).filter { $0 != "shelf" })
        XCTAssertEqual(moved.tiles.count, start.tiles.count)
    }

    func testAHandThatStaysChangesNothing() {
        let start = AOMTileLayout.standard
        for tile in start.tiles {
            XCTAssertEqual(moving(start, tile.id, to: middle(start, tile.id)).placed().first { $0.spec.id == tile.id }.map { [$0.column, $0.row] },
                           start.placed().first { $0.spec.id == tile.id }.map { [$0.column, $0.row] }, tile.id)
        }
        XCTAssertEqual(moving(start, "nothing", to: .zero), start)
    }

    /// The same place of the hand gives the same order from any order on the
    /// way there, so two tiles never swap to and fro.
    func testTheOrderFollowsTheHandAlone() {
        let start = AOMTileLayout.standard
        for x in stride(from: 20.0, through: 310, by: 29) {
            for y in stride(from: 20.0, through: 270, by: 41) {
                let point = CGPoint(x: x, y: y)
                let once = moving(start, "snap", to: point)
                XCTAssertEqual(moving(once, "snap", to: point), once, "\(point)")
                XCTAssertEqual(moving(moving(start, "snap", to: .zero), "snap", to: point), once, "\(point)")
            }
        }
    }

    // MARK: To add

    func testEveryTileIsInOneGroupAndHasAName() {
        XCTAssertEqual(AOMTileLayout.available.count, Set(AOMTileLayout.available).count)
        for tile in AOMTileLayout.standard.tiles { XCTAssertTrue(AOMTileLayout.available.contains(tile.id), tile.id) }
        XCTAssertTrue(AOMTileLayout.available.contains("agentLimits"))
        var layout = AOMTileLayout.standard
        layout.resize("snap", to: .large)
        XCTAssertEqual(layout.tiles.first { $0.id == "snap" }?.size, .large)
    }

    // MARK: Why not

    /// The second line of the smallest tile holds the reason, and it fits.
    func testATileSaysWhyItCantBeUsed() {
        let off = AOMAgentLimitsTileHost.state([], isOn: false)
        XCTAssertEqual(off.word, "Off")
        XCTAssertEqual(off.subtitle, "Turn on in Settings")
        XCTAssertTrue(off.needsStep)
        let tile = AOMTileState(title: "App Audio", subtitle: "Needs macOS 14.2", symbol: "waveform", isOn: false, isEnabled: false,
                                reason: "macOS 14.2", run: {})
        XCTAssertEqual(tile.word, "macOS 14.2")
        XCTAssertEqual(tile.help, "App Audio, Needs macOS 14.2")
    }

    func testTheAgentsTileNamesTheTightestLimit() {
        let now = Date()
        let state = AOMAgentLimitsTileHost.state([
            .init(agent: .claude, minutes: 300, used: 40, resets: now.addingTimeInterval(3600), seen: now),
            .init(agent: .codex, minutes: 10_080, used: 93, resets: nil, seen: now),
            .init(agent: .codex, minutes: 300, used: 99, resets: now.addingTimeInterval(-60), seen: now),
        ], isOn: true, now: now)
        XCTAssertEqual(state.value, "93%")
        XCTAssertEqual(state.bars.map(\.value), ["93%", "40%"], "a limit that began anew has no bar")
        XCTAssertEqual(state.bars.map(\.isHigh), [true, false])
    }

    // MARK: Colour and reasons

    func testAMeterThatIsFineIsGrey() {
        for meter in AOMPanelStatus.sample { XCTAssertEqual(AOMPanelMeterCell.tint(meter), .gray, meter.id) }
        let full = AOMPanelStatus.disk(.init(available: 40_000_000_000, total: 494_000_000_000))
        XCTAssertEqual(AOMPanelMeterCell.tint(full), .orange)
    }

    func testHealthNamesItsFirstReason() {
        let health = AOMMacHealth.assess(.init(diskFree: 0.08, memoryPressure: 2, uptime: 40 * 86_400))
        XCTAssertEqual(health.findings.map(\.brief), ["Disk 8% free", "Memory pressure high", "Up for 40 days"])
        XCTAssertNil(AOMMacHealth.assess(.init(diskFree: 0.5)).findings.first)
    }

    // MARK: Read only while seen

    /// The closing panel ends every reading, whatever its views were told.
    func testNoTimerRunsOnceThePanelIsClosed() {
        _ = NSApplication.shared // closing the panel asks NSApp, which is nil when these tests run on their own
        let monitor = SystemStatusMonitor(read: { previous, _ in .init(snapshot: previous, ticks: nil) })
        AOMTileReads.shared.begin("test one") { monitor.follow("one", true) } end: { monitor.follow("one", false) }
        AOMTileReads.shared.begin("test two") { monitor.follow("two", true) } end: { monitor.follow("two", false) }
        XCTAssertTrue(monitor.isReading)
        AOMTileReads.shared.end("test one")
        XCTAssertTrue(monitor.isReading, "one tile still shows it")
        AOMStatusPanelController.shared.close()
        XCTAssertFalse(monitor.isReading)
        XCTAssertEqual(AOMTileReads.shared.names, [])
        AOMTileReads.shared.end("test two")
        XCTAssertFalse(monitor.isReading, "the view that goes afterwards starts nothing")
    }

    /// Every tile reads by that one rule.
    func testTilesFollowNothingOnTheirOwn() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("AllOfMacOS/Views/MenuBar")
        for name in ["AOMPanelPage", "AOMPanelStatus", "AOMVolumeTile", "AOMAgentLimitsTile"] {
            let text = try String(contentsOf: folder.appendingPathComponent(name + ".swift"), encoding: .utf8)
            XCTAssertFalse(text.contains("Timer."), name)
            for line in text.split(separator: "\n") where line.contains(".follow(") {
                XCTAssertTrue(line.contains("aomTileReads") || line.contains("end: {"), "\(name): \(line)")
            }
        }
    }

    // MARK: Right-click

    func testTheFirstLineIsTheSettings() {
        for id in AOMTileLayout.available {
            let line = AOMBarAction.settings("X", at: .of(id))
            XCTAssertEqual(line.title, "Open Settings for X")
            if case .settings(let place) = AOMTileSettings.of(id) {
                let parts = place.split(separator: "#").map(String.init)
                XCTAssertNotNil(SettingsCategory(rawValue: parts[0]), id)
                if parts.count == 2 { XCTAssertTrue(AOMSettingsLink.rows.contains(place), id) }
            }
        }
    }
}
