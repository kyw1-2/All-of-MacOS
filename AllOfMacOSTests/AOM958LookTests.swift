import AppKit
import SwiftUI
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.5.8: figures that fit, and the folders beside an Open dialog.
@MainActor
final class AOM958LookTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func width(_ text: String, _ weight: NSFont.Weight) -> CGFloat {
        let size = NSFont.preferredFont(forTextStyle: .callout).pointSize
        return (text as NSString).size(withAttributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight)]).width
    }

    private func cell(_ used: Double) throws -> AOMAgentUsage.Cell {
        let limits = [300, 10_080].map { AgentLimit(agent: .codex, minutes: $0, used: used, resets: now.addingTimeInterval(600), seen: now) }
        return try XCTUnwrap(AOMAgentUsage.cells(limits, troubles: [:], present: [], now: now).first)
    }

    /// "100%" was "10…": its column was 32 points wide.
    func testAFullLimitIsWholeAndNothingMoves() throws {
        func size(_ used: Double) throws -> CGSize { NSHostingView(rootView: AOMAgentRingCell(cell: try cell(used))).fittingSize }
        let full = try size(100), ring = AOMSize.usageRing + AOMSpace.x1
        XCTAssertGreaterThanOrEqual(full.width - ring + 0.5, width("7d", .regular) + AOMSpace.x1 + width("100%", .semibold))
        XCTAssertEqual(try size(0).width, full.width, accuracy: 0.5, "the ring stands still from 0 to 100")
        XCTAssertLessThanOrEqual(full.width * 3, AOMSize.menuPanelWidth - 2 * AOMSpace.x3 - 2 * AOMSpace.x1)
    }

    /// The words that stand in for figures stay inside a third of the panel.
    func testEveryWordFitsItsPlace() {
        let third = (AOMSize.menuPanelWidth - 2 * AOMSpace.x3 - 2 * AOMSpace.x1) / 3
        for trouble: AgentTrouble in [.missing, .signedOut, .old, .none, .silent] {
            for cell in AOMAgentUsage.cells([], troubles: [.codex: trouble], present: [.codex], now: now) {
                XCTAssertLessThanOrEqual(NSHostingView(rootView: AOMAgentRingCell(cell: cell)).fittingSize.width, third, cell.word ?? "")
            }
        }
    }

    func testAHiddenRecentFolderIsLeftOutOfRecentOnly() throws {
        let name = "AOM958LookTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = FilesSettings(defaults: defaults)
        settings.favorites = ["/tmp/a/Invoices"]
        settings.hideRecent("/tmp/a/Invoices")
        settings.hideRecent("/tmp/a/Invoices/")
        XCTAssertEqual(settings.hiddenRecents.count, 1)
        XCTAssertTrue(settings.isFavorite("/tmp/a/Invoices"))

        let jumps = ["/tmp/a/Invoices", "/tmp/a/Invoices 2"].map { FilesRecentJump(path: $0, date: now) }
        let newest = [FilesNewestFile(url: URL(fileURLWithPath: "/tmp/a/Invoices/new.pdf"), added: now)]
        func shown() -> [String] {
            FilesFolderLists.recents(jumps: jumps, newestFiles: newest, excluding: Set(settings.hiddenRecents)).map(\.name)
        }
        XCTAssertEqual(shown(), ["Invoices 2"], "from either source, and not the one beside it")
        XCTAssertEqual(FilesSettings(defaults: defaults).hiddenRecents, settings.hiddenRecents, "kept")
        settings.showRecent("/tmp/a/Invoices")
        XCTAssertEqual(Set(shown()), ["Invoices", "Invoices 2"])
    }

    func testTheListsAreNamedOnlyWhereTheyDoNotFit() {
        let model = FilesDialogPanelModel()
        func folders(_ count: Int, _ source: FilesFolderEntry.Source) -> [FilesFolderEntry] {
            (0..<count).map { FilesFolderEntry(path: "/tmp/\($0)", source: source, name: "\($0)") }
        }
        model.finderState = .ready
        model.favorites = folders(3, .favorite)
        model.recents = folders(3, .recent)
        XCTAssertFalse(FilesDialogPanelController.overflows(model))
        model.finder = folders(12, .finder)
        XCTAssertTrue(FilesDialogPanelController.overflows(model))
        XCTAssertEqual(FilesDialogPanelView.places(model), [.finder, .favorites, .recent])
        XCTAssertLessThanOrEqual(FilesDialogPanelController.contentHeight(for: model), FilesDialogPanelController.maxHeight)
    }
}
