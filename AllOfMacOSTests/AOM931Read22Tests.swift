import AppKit
import ImageIO
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.3.1, reader 22: archives, the Drop Shelf, the file panels and the capture strip.
@MainActor
final class AOM931Read22Tests: XCTestCase {
    private func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("aom-read22-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    private func wait(_ what: String, _ done: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(20)
        while !done(), Date() < deadline { try await Task.sleep(nanoseconds: 5_000_000) }
        XCTAssertTrue(done(), what)
    }

    // MARK: Archives

    /// A ZIP with one empty file, its name in the bytes given.
    private func zip(named name: [UInt8]) -> Data {
        func little(_ value: UInt32, _ count: Int) -> [UInt8] { (0..<count).map { UInt8(value >> (8 * UInt32($0)) & 0xff) } }
        let length = UInt32(name.count), date: UInt32 = 0x5a21
        // As the parts come: signature, version, flag to time, date, checksum and sizes, name's length, the rest.
        let file: [[UInt8]] = [little(0x0403_4b50, 4), little(20, 2), little(0, 6), little(date, 2), little(0, 12), little(length, 2), little(0, 2), name]
        let entry: [[UInt8]] = [little(0x0201_4b50, 4), little(20, 2), little(20, 2), little(0, 6), little(date, 2), little(0, 12),
                                little(length, 2), little(0, 16), name]
        let entryLength = UInt32(entry.joined().count), fileLength = UInt32(file.joined().count)
        let end: [[UInt8]] = [little(0x0605_4b50, 4), little(0, 4), little(1, 2), little(1, 2), little(entryLength, 4), little(fileLength, 4), little(0, 2)]
        return Data((file + entry + end).joined())
    }

    func testAKoreanWindowsArchiveKeepsItsNames() throws {
        let root = try folder(), archive = root.appendingPathComponent("windows.zip"), out = root.appendingPathComponent("out", isDirectory: true)
        // "한글.txt" as Korean Windows writes it.
        try zip(named: [0xC7, 0xD1, 0xB1, 0xDB] + Array(".txt".utf8)).write(to: archive)
        XCTAssertEqual(try AOMArchive.list(archive).map(\.path), ["한글.txt"])
        let result = try AOMArchive.extract(archive, to: out)
        XCTAssertEqual(result.skipped, [])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: out.path), ["한글.txt"])
    }

    func testKoreanNamesGoInAndComeOutWhole() throws {
        let root = try folder(), whole = "한글 파일.txt", apart = whole.decomposedStringWithCanonicalMapping
        XCTAssertNotEqual(Array(whole.utf8), Array(apart.utf8))
        let source = root.appendingPathComponent(apart)
        try Data("x".utf8).write(to: source)
        for format in AOMArchive.Format.allCases {
            let archive = root.appendingPathComponent("korean." + format.pathExtension)
            try AOMArchive.create([source], format: format, to: archive)
            XCTAssertEqual(try AOMArchive.list(archive).map { Array($0.path.utf8) }, [Array(whole.utf8)], format.title)
            if format == .zip {
                XCTAssertNotNil(try Data(contentsOf: archive).range(of: Data(whole.utf8)), "Windows shows the letters as they are stored")
            }
            let out = root.appendingPathComponent("out-" + format.rawValue, isDirectory: true)
            let result = try AOMArchive.extract(archive, to: out)
            XCTAssertEqual(result.written.count, 1, format.title)
            XCTAssertEqual(try Data(contentsOf: out.appendingPathComponent(whole)), Data("x".utf8), format.title)
        }
    }

    func testAnUnpackedFileKeepsItsDate() throws {
        let root = try folder(), source = root.appendingPathComponent("old.txt"), date = Date(timeIntervalSince1970: 1_600_000_000)
        try Data("old".utf8).write(to: source)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: source.path)
        for format in AOMArchive.Format.allCases {
            let archive = root.appendingPathComponent("old." + format.pathExtension)
            let out = root.appendingPathComponent("out-" + format.rawValue, isDirectory: true)
            try AOMArchive.create([source], format: format, to: archive)
            _ = try AOMArchive.extract(archive, to: out)
            let kept = try FileManager.default.attributesOfItem(atPath: out.appendingPathComponent("old.txt").path)[.modificationDate] as? Date
            XCTAssertEqual(kept, date, format.title)
        }
    }

    func testAChosenFolderComesWithWhatIsInIt() {
        func entry(_ path: String, folder: Bool = false) -> AOMArchive.Entry { .init(path: path, size: 1, isDirectory: folder, encrypted: false) }
        let entries = [entry("a/", folder: true), entry("a/1.txt"), entry("a/b", folder: true), entry("a/b/2.txt"), entry("ab.txt"), entry("c/3.txt")]
        XCTAssertEqual(ArchiveToolModel.picked(["a/"], in: entries), ["a/", "a/1.txt", "a/b", "a/b/2.txt"])
        XCTAssertEqual(ArchiveToolModel.picked(["a/b", "ab.txt"], in: entries), ["a/b", "a/b/2.txt", "ab.txt"])
        XCTAssertEqual(ArchiveToolModel.picked(["c/3.txt"], in: entries), ["c/3.txt"])
    }

    // MARK: The Drop Shelf

    func testAStoppedTransferLeavesTheRestWhereItIs() async throws {
        let root = try folder(), source = root.appendingPathComponent("a.txt"), out = root.appendingPathComponent("Out", isDirectory: true)
        try Data("a".utf8).write(to: source)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        for move in [true, false] {
            let result = await FilesFileActions.transfer([source], to: out, move: move, isCancelled: { true })
            XCTAssertTrue(result.isStopped)
            XCTAssertTrue(result.done.isEmpty && result.failures.isEmpty)
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: out.path), [], "nothing half-way")
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))

        var stopped = FilesTransfer()
        stopped.isStopped = true
        XCTAssertEqual(FilesShelfPanelController.transferMessage(stopped, move: true, total: 3, folderName: "Out").text, "Stopped. Nothing was moved.")
        stopped.done = [.init(from: source, to: out.appendingPathComponent("a.txt"))]
        XCTAssertEqual(FilesShelfPanelController.transferMessage(stopped, move: false, total: 3, folderName: "Out").text, "Stopped. Copied 1 of 3 items to Out.")
    }

    func testAFolderIsNotCopiedIntoItself() async throws {
        let root = try folder(), album = root.appendingPathComponent("Album", isDirectory: true), inner = album.appendingPathComponent("Inner", isDirectory: true)
        try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: true)
        for move in [true, false] {
            let result = await FilesFileActions.transfer([album], to: inner, move: move)
            XCTAssertEqual(result.failures.map(\.reason), ["“Inner” is inside it"])
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: inner.path), [])
        // Beside itself it is a second one, as in Finder.
        let beside = await FilesFileActions.transfer([album], to: root, move: false)
        XCTAssertEqual(beside.done.map(\.to.lastPathComponent), ["Album 2"])
    }

    func testTheZipOfAReceivedFileIsAOMsToo() async throws {
        let received = FilesStorage.receivedFolder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: received, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: received) }
        let file = received.appendingPathComponent("from Safari.png")
        try Data("png".utf8).write(to: file)
        let store = FilesShelfStore(directory: try folder()), controller = FilesShelfPanelController(store: store)
        store.add([file], received: true)
        controller.compress()
        XCTAssertNotNil(controller.model.cancelProgress)
        try await wait("the ZIP") { controller.model.progress == nil && controller.model.message != nil }
        XCTAssertNil(controller.model.cancelProgress)
        XCTAssertEqual(store.items.map(\.received), [true, true], controller.model.message?.text ?? "")
        XCTAssertEqual(store.items.first.map { ($0.path as NSString).lastPathComponent }, "from Safari.png.zip")
    }

    func testTheShelfHasRoomForWhatGoesOnAndWhatWasSaid() {
        let plain = FilesShelfPanelController.height(count: 3, showsProgress: false, showsMessage: false)
        XCTAssertEqual(FilesShelfPanelController.height(count: 3, showsProgress: true, showsMessage: false), plain + 40)
        XCTAssertEqual(FilesShelfPanelController.height(count: 3, showsProgress: true, showsMessage: true), plain + 80)
    }

    // MARK: Compressing, saving

    func testAnAnimationSaysWhyItIsNotCompressed() async throws {
        let file = try folder().appendingPathComponent("moving.gif")
        let context = try XCTUnwrap(CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let picture = try XCTUnwrap(context.makeImage())
        let gif = try XCTUnwrap(CGImageDestinationCreateWithURL(file as CFURL, "com.compuserve.gif" as CFString, 2, nil))
        for _ in 0..<2 { CGImageDestinationAddImage(gif, picture, nil) }
        XCTAssertTrue(CGImageDestinationFinalize(gif))
        do {
            _ = try await CompressionEngine.compressedCopy(of: file, format: .jpeg)
            XCTFail("two pictures in one")
        } catch { XCTAssertEqual(error as? CompressionEngine.Failure, .severalPictures) }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: file.deletingLastPathComponent().path), ["moving.gif"], "nothing left beside it")
    }

    /// The file writer listens for it by its name, from a part that knows no AppKit.
    func testTheNameOfQuitting() {
        XCTAssertEqual(NSApplication.willTerminateNotification.rawValue, "NSApplicationWillTerminateNotification")
    }

    func testAMarkdownLinkEndsWhereItShould() {
        XCTAssertEqual(FileReferenceFormatter.string(for: URL(fileURLWithPath: "/Users/me/Report (1).pdf"), format: .markdownLink),
                       "[Report (1).pdf](file:///Users/me/Report%20%281%29.pdf)")
    }
}
