import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 7.46 (Audio, System Tools, the menu bar panel and Displays): objects, not
/// plates or card rows; a row names its state in words.
@MainActor
final class AOM746AudioTests: XCTestCase {
    private func source(_ path: String) throws -> String {
        try String(contentsOf: AOMSourceTree.repository.appendingPathComponent(path), encoding: .utf8)
    }

    func testOutputDevicesAreObjectsAndTheCurrentOneIsSelected() throws {
        let audio = try source("AllOfMacOS/Views/AudioWorkspaceView.swift")
        let line = audio.components(separatedBy: "private struct AudioMasterLine")[1]
            .components(separatedBy: "private struct OutputBoostRow")[0]
        XCTAssertFalse(line.contains("AOMDisplayPlate"), "no black plate on the master line")
        XCTAssertFalse(line.contains("Picker("), "devices are picked as objects")
        XCTAssertTrue(line.contains("AudioOutputTile(device: device, isCurrent: isCurrent"))
        let tile = audio.components(separatedBy: "private struct AudioOutputTile")[1]
            .components(separatedBy: "/// The symbol a device's tile wears")[0]
        XCTAssertTrue(tile.contains(".aomObjectCard(selected: isCurrent)"))
        XCTAssertTrue(tile.contains(".aomFocusRing(focused, radius: AOMRadius.object)"))
        XCTAssertTrue(tile.contains(".focusEffectDisabled()"))
    }

    func testChannelStripsAreObjectCardsNotAFill() throws {
        let audio = try source("AllOfMacOS/Views/AudioWorkspaceView.swift")
        XCTAssertTrue(audio.contains(".aomObjectCard(selected: isSelected)"))
        let strip = audio.components(separatedBy: "struct AudioChannelStrip: View {")[1]
            .components(separatedBy: "private struct AudioChannelFader")[0]
        XCTAssertFalse(strip.contains("AOMColor.accent.opacity(0.10)"), "the selection is the card's ring")
    }

    func testOutputSymbolsReadTheDeviceName() {
        XCTAssertEqual(AudioOutputSymbol.symbol(for: "AirPods Pro"), "airpods")
        XCTAssertEqual(AudioOutputSymbol.symbol(for: "Kitchen HomePod"), "homepod")
        XCTAssertEqual(AudioOutputSymbol.symbol(for: "Sony Headphones"), "headphones")
        XCTAssertEqual(AudioOutputSymbol.symbol(for: "Built-in Speakers"), "hifispeaker")
    }

    func testApplicationsSitOnTheCanvasNotInACard() throws {
        let audio = try source("AllOfMacOS/Views/AudioWorkspaceView.swift")
        XCTAssertFalse(audio.contains("AOMSectionCard(\"Applications\""), "the channels are objects on the page")
        XCTAssertTrue(audio.contains("applicationsContent(total: total)"))
    }

    func testAudioHeaderNamesThePageAndSaysTheStateInWords() throws {
        let audio = try source("AllOfMacOS/Views/AudioWorkspaceView.swift")
        XCTAssertTrue(audio.contains("private var headerTitle: String { \"App Audio\" }"))
        XCTAssertFalse(audio.contains("App audio is on"), "a sentence is not a title")
    }

    func testSystemToolsAreTilesWithOneActionAndNoCardRow() throws {
        let view = try source("AllOfMacOS/Views/SystemToolsView.swift")
        let grid = view.components(separatedBy: "private func grid(")[1].components(separatedBy: "private func toggleGrid(")[0]
        XCTAssertFalse(grid.contains("aomCard"), "tools are objects, not rows in one card")
        let tiles = try source("AllOfMacOS/Views/SystemToolsTiles.swift")
        let tile = tiles.components(separatedBy: "struct SystemToolTile: View {")[1].components(separatedBy: "/// A compact switch tile")[0]
        XCTAssertTrue(tile.contains(".aomObjectCard()"))
        XCTAssertTrue(tile.contains("private var actionTitle: String"))
        XCTAssertTrue(tile.contains("\"Open…\""))
        XCTAssertFalse(tile.contains(".buttonStyle(AOMRowButtonStyle"), "the tile is not a row button")
    }

    func testStatusFiguresShareOneGroup() throws {
        let tiles = try source("AllOfMacOS/Views/SystemToolsTiles.swift")
        let strip = tiles.components(separatedBy: "struct SystemStatusStrip: View {")[1].components(separatedBy: "// MARK: - Review sheets")[0]
        XCTAssertFalse(strip.contains("aomCard"), "no card per figure")
        XCTAssertTrue(strip.contains("AOMColor.group"))
    }

    func testMenuBarRowsNameTheirStateInWords() {
        XCTAssertEqual(AOMMenuBarCraftPanel.rowDetail("On", hasSwitch: true), "On")
        XCTAssertEqual(AOMMenuBarCraftPanel.rowDetail("Off", hasSwitch: true), "Off")
        XCTAssertNil(AOMMenuBarCraftPanel.rowDetail("", hasSwitch: false))
    }

    func testDisplaysAreObjectsNotCardsOfGroups() throws {
        let displays = try source("AllOfMacOS/Views/DisplayWorkspace.swift")
        let row = displays.components(separatedBy: "private struct DisplayWorkspaceRow: View {")[1]
            .components(separatedBy: "private var header: some View {")[0]
        XCTAssertFalse(row.contains(".aomCard("))
        XCTAssertTrue(row.contains(".aomObjectCard()"))
    }
}
