import AppKit
import SwiftUI
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.6: a file for an Open dialog, the window beside, a word on the screen,
/// and covers for faces.
@MainActor
final class AOM960Tests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("aom960-\(UUID().uuidString)", isDirectory: true)
        for name in ["Downloads", "Shots"] {
            try FileManager.default.createDirectory(at: folder.appendingPathComponent(name), withIntermediateDirectories: true)
        }
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    @discardableResult
    private func file(_ path: String, _ text: String = "x") throws -> URL {
        let url = folder.appendingPathComponent(path)
        try Data(text.utf8).write(to: url)
        return url
    }

    private func read(now: Date = Date()) -> [FilesAttachable] {
        FilesAttachList.read(downloads: folder.appendingPathComponent("Downloads"), shots: [folder.appendingPathComponent("Shots")], now: now)
    }

    // MARK: Recent files

    func testFinishedDownloadsAndScreenshotsAreOffered() throws {
        try file("Downloads/report.pdf")
        try file("Downloads/movie.mp4.crdownload")
        // Firefox: the last name is there already, the parts beside it.
        try file("Downloads/paper.pdf", "part")
        try file("Downloads/paper.pdf.part")
        try file("Downloads/empty.zip", "")
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("Downloads/Unpacked"), withIntermediateDirectories: true)
        try file("Shots/Screenshot 2026-12-27.png")
        try file("Shots/holiday.png")

        let found = read()
        XCTAssertEqual(Set(found.map(\.name)), ["report.pdf", "Screenshot 2026-12-27.png"])
        XCTAssertEqual(found.first { $0.name == "report.pdf" }?.kind, "PDF")
        XCTAssertEqual(found.first { $0.name.hasPrefix("Screenshot") }?.kind, "Screenshot")
        XCTAssertTrue(found.allSatisfy { $0.place == nil })
        XCTAssertTrue(read(now: Date().addingTimeInterval(8 * 86_400)).isEmpty, "a week old is not recent")
    }

    func testTheNewestComeFirstAndOneNameTellsItsFolder() {
        let now = Date()
        let files = (0..<6).map { (url: URL(fileURLWithPath: "/A/\($0).pdf"), added: now.addingTimeInterval(-Double($0 * 60)), kind: "PDF") }
        XCTAssertEqual(FilesAttachList.offered(files.shuffled()).map(\.name), ["0.pdf", "1.pdf", "2.pdf", "3.pdf"])
        let twins = [(url: URL(fileURLWithPath: "/A/Downloads/a.pdf"), added: now, kind: "PDF"),
                     (url: URL(fileURLWithPath: "/A/Desktop/A.pdf"), added: now.addingTimeInterval(-1), kind: "PDF"),
                     (url: URL(fileURLWithPath: "/A/Downloads/a.pdf"), added: now.addingTimeInterval(-2), kind: "Screenshot"),
                     (url: URL(fileURLWithPath: "/A/Downloads/b.pdf"), added: now.addingTimeInterval(-3), kind: "PDF")]
        XCTAssertEqual(FilesAttachList.offered(twins).map(\.place), ["Downloads", "Desktop", nil])
    }

    func testADeletedOrReplacedFileIsNotTheOneListed() throws {
        let url = try file("Downloads/report.pdf")
        let listed = try XCTUnwrap(read().first)
        XCTAssertTrue(listed.isStillThere)
        // Another file under its name, as a second download leaves one.
        let other = try file("Downloads/other")
        try FileManager.default.removeItem(at: url)
        XCTAssertFalse(listed.isStillThere)
        try FileManager.default.moveItem(at: other, to: url)
        XCTAssertFalse(listed.isStillThere)
    }

    func testAFileIsToldBySelectedPathBeforeName() {
        let file = URL(fileURLWithPath: "/A/Downloads/a.pdf")
        XCTAssertTrue(FilesDialogSelection.holds(file, in: [.init(path: "/A", names: ["A"]), .init(path: "/A/Downloads/a.pdf")]))
        XCTAssertFalse(FilesDialogSelection.holds(file, in: [.init(path: "/A/Desktop/a.pdf", names: ["a.pdf"])]))
        XCTAssertTrue(FilesDialogSelection.holds(file, in: [.init(path: nil, names: ["a.pdf"])]))
        XCTAssertFalse(FilesDialogSelection.holds(file, in: []))
    }

    func testNoFolderThatMacOSWouldAskFor() {
        let home = "/Users/someone"
        for (path, isReadable) in [("Desktop", true), ("Downloads/Shots", true), ("Screens", true), ("Documents/Shots", false), ("Library/X", false)] {
            XCTAssertEqual(FilesAttachList.isReadable(URL(fileURLWithPath: home + "/" + path), home: home), isReadable, path)
        }
        XCTAssertFalse(FilesAttachList.isReadable(URL(fileURLWithPath: "/Volumes/Disk/Shots"), home: home))
    }

    func testThePanelHasRoomForTheFiles() {
        let model = FilesDialogPanelModel()
        model.finderState = .ready
        let before = FilesDialogPanelController.contentHeight(for: model)
        model.files = (0..<4).map { FilesAttachable(url: URL(fileURLWithPath: "/A/\($0).pdf"), added: Date(), kind: "PDF") }
        XCTAssertGreaterThan(FilesDialogPanelController.contentHeight(for: model), before + 100)
        XCTAssertLessThanOrEqual(FilesDialogPanelController.contentHeight(for: model), FilesDialogPanelController.maxHeight)
    }

    // MARK: The window beside

    private func ids(_ direction: NeighborWindow.Direction, from: CGRect, _ frames: [CGRect]) -> [UInt32] {
        NeighborWindow.ordered(from: from, direction, among: frames.enumerated().map { .init(id: UInt32($0.offset + 1), frame: $0.element) }).map(\.id)
    }

    func testTheWindowBesideAboveAndBelow() {
        let left = CGRect(x: 0, y: 0, width: 700, height: 900), right = CGRect(x: 708, y: 0, width: 700, height: 900)
        XCTAssertEqual(ids(.right, from: left, [right]), [1])
        XCTAssertEqual(ids(.left, from: right, [left]), [1])
        XCTAssertEqual(ids(.left, from: left, [right]), [])
        XCTAssertEqual(ids(.up, from: left, [right]), [])
        let top = CGRect(x: 0, y: 0, width: 1400, height: 440), bottom = CGRect(x: 0, y: 448, width: 1400, height: 440)
        XCTAssertEqual(ids(.down, from: top, [bottom]), [1])
        XCTAssertEqual(ids(.up, from: bottom, [top]), [1])
        XCTAssertEqual(ids(.right, from: top, [bottom]), [])
    }

    func testTheNearestLevelWindowComesFirstAndEqualOnesAnswerAlike() {
        let here = CGRect(x: 0, y: 0, width: 400, height: 400)
        let far = CGRect(x: 900, y: 0, width: 400, height: 400), near = CGRect(x: 410, y: 0, width: 400, height: 400)
        let diagonal = CGRect(x: 405, y: 420, width: 400, height: 300), over = CGRect(x: 200, y: 20, width: 400, height: 400)
        XCTAssertEqual(ids(.right, from: here, [far, diagonal, over, near]).prefix(2), [4, 1])
        XCTAssertEqual(ids(.right, from: here, [near, near]), [1, 2])
    }

    func testAWindowBehindOthersIsNotSeen() {
        let window = CGRect(x: 0, y: 0, width: 100, height: 100)
        XCTAssertEqual(NeighborWindow.visibleShare(of: window, behind: []), 1)
        XCTAssertEqual(NeighborWindow.visibleShare(of: window, behind: [CGRect(x: 0, y: 0, width: 50, height: 100), CGRect(x: 25, y: 0, width: 50, height: 100)]), 0.25, accuracy: 0.001)
        XCTAssertEqual(NeighborWindow.visibleShare(of: window, behind: [window.insetBy(dx: -1, dy: -1)]), 0)
    }

    // MARK: Find on Screen

    private func line(_ text: String, y: CGFloat = 0) -> TextLayoutLine { TextLayoutLine(text: text, box: CGRect(x: 100, y: y, width: 400, height: 20)) }

    func testEveryMatchIsFound() {
        let lines = [line("Budget and budget"), line("nothing here", y: 30), line("The BUDGÉT", y: 60)]
        let boxes = ScreenFindMatches.boxes(of: " budget ", in: lines)
        XCTAssertEqual(boxes.map(\.minY), [0, 0, 60])
        XCTAssertEqual(boxes[0].minX, 100)
        XCTAssertEqual(boxes[1].maxX, 500, accuracy: 0.5)
        XCTAssertLessThan(boxes[0].maxX, boxes[1].minX)
        XCTAssertTrue(ScreenFindMatches.boxes(of: "invoice", in: lines).isEmpty)
        XCTAssertTrue(ScreenFindMatches.boxes(of: "  ", in: lines).isEmpty)
    }

    func testKoreanIsFoundWithOrWithoutItsSpaces() throws {
        let lines = [line("이번 주 회의 자료 를 보내요")]
        let spaced = try XCTUnwrap(ScreenFindMatches.boxes(of: "회의 자료", in: lines).first)
        let joined = try XCTUnwrap(ScreenFindMatches.boxes(of: "회의자료를", in: lines).first)
        XCTAssertEqual(spaced.minX, joined.minX, accuracy: 0.5)
        XCTAssertGreaterThan(joined.maxX, spaced.maxX)
        XCTAssertEqual(ScreenFindMatches.boxes(of: "자료".decomposedStringWithCanonicalMapping, in: lines).count, 1)
    }

    func testMarksAndStepsStayInPlace() {
        let rect = ScreenFindMatches.onScreen(CGRect(x: 200, y: 100, width: 40, height: 20), imageSize: CGSize(width: 2000, height: 1000),
                                              rect: CGRect(x: 50, y: 30, width: 1000, height: 500))
        XCTAssertEqual(rect, CGRect(x: 150, y: 80, width: 20, height: 10))
        XCTAssertEqual(ScreenFindMatches.index(2, moved: 1, of: 3), 0)
        XCTAssertEqual(ScreenFindMatches.index(0, moved: -1, of: 3), 2)
        XCTAssertEqual(ScreenFindMatches.index(0, moved: 1, of: 0), 0)
        let visible = CGRect(x: 0, y: 0, width: 1400, height: 860), size = CGSize(width: 416, height: 64)
        for window in [CGRect(x: 100, y: 100, width: 700, height: 500), CGRect(x: 0, y: 0, width: 1400, height: 860), CGRect(x: -300, y: 200, width: 500, height: 300)] {
            XCTAssertTrue(visible.contains(ScreenFind.barFrame(over: window, visible: visible, size: size)))
        }
    }

    func testTheBarSaysWhereOneIsAndFits() {
        let model = ScreenFindModel()
        XCTAssertNil(model.summary)
        model.phase = .ready
        XCTAssertNil(model.summary)
        model.query = "budget"
        XCTAssertEqual(model.summary, "No matches")
        model.count = 200; model.index = 1
        XCTAssertEqual(model.summary, "2 of 200+", "the look stops at 200, so there may be more")
        for phase: ScreenFindModel.Phase in [.reading, .ready, .changed, .failed("No window")] {
            model.phase = phase
            XCTAssertLessThanOrEqual(NSHostingView(rootView: ScreenFindBar(model: model)).fittingSize.width, ScreenFindPanel.width)
        }
    }

    // MARK: Faces

    func testAFaceIsCoveredWholeAndInsideThePicture() {
        let size = CGSize(width: 400, height: 300)
        let face = CGRect(x: 100, y: 100, width: 60, height: 60), cover = FaceFinder.cover(face, within: size)
        XCTAssertTrue(cover.contains(face))
        XCTAssertGreaterThan(face.minY - cover.minY, cover.maxY - face.maxY, "hair is above")
        XCTAssertTrue(CGRect(origin: .zero, size: size).contains(FaceFinder.cover(CGRect(x: 0, y: 0, width: 50, height: 50), within: size)))
    }

    func testPartsCoverALargePictureAndOneFaceIsOneCover() {
        XCTAssertTrue(FaceFinder.parts(of: CGSize(width: 1280, height: 800)).isEmpty)
        for size in [CGSize(width: 2880, height: 1800), CGSize(width: 6016, height: 3384), CGSize(width: 900, height: 9000)] {
            let parts = FaceFinder.parts(of: size), whole = CGRect(origin: .zero, size: size)
            XCTAssertEqual(NeighborWindow.visibleShare(of: whole, behind: parts), 0, accuracy: 0.0001)
            XCTAssertLessThanOrEqual(parts.count, 16)
        }
        let merged = FaceFinder.merged([CGRect(x: 0, y: 0, width: 0.1, height: 0.1), CGRect(x: 0.01, y: 0, width: 0.1, height: 0.1), CGRect(x: 0.5, y: 0.5, width: 0.1, height: 0.1)])
        XCTAssertEqual(merged.count, 2)
    }

    func testAPictureWithoutFacesHasNone() async throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 400, height: 300, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(gray: 0.9, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 400, height: 300))
        let faces = try await FaceFinder.faces(in: try XCTUnwrap(context.makeImage()))
        XCTAssertTrue(faces.isEmpty)
    }

    func testTheNewCommandsAreThere() {
        for action: ActionType in [.focusWindowLeft, .focusWindowRight, .focusWindowUp, .focusWindowDown] {
            XCTAssertNotNil(WindowNeighborFocus.directions[action])
            XCTAssertFalse(action.rawValue.isEmpty)
        }
        XCTAssertEqual(WindowNeighborFocus.directions.count, 4)
        XCTAssertEqual(QuickCommandPalette.windowNeighbors.compactMap { WindowNeighborFocus.directions[$0.type] }, [.left, .right, .up, .down])
    }
}
