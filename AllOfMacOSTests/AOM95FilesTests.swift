import ImageIO
import PDFKit
import UniformTypeIdentifiers
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.5: files by name, similar photos, updates of apps, words on scans,
/// photos without their place, finished downloads.
final class AOM95FilesTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        // The real path: /var is a link, and the index goes by what it reads.
        folder = URL(fileURLWithPath: FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path + "/AOM95-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func make(_ path: String) throws {
        let url = folder.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: url)
    }

    private func index() throws -> FileNameIndex { try XCTUnwrap(FileNameIndex.build(root: folder.path, sparing: [], event: 7)) }

    private func found(_ text: String, _ index: FileNameIndex, _ changes: FileNameChanges = .init()) throws -> [String] {
        let term = try XCTUnwrap(FileNameTerm(text))
        return changes.merged(into: index.search(term), for: term).hits.map { String($0.path.dropFirst(folder.path.count + 1)) }
    }

    // MARK: Files by name

    func testNamesAreFoundHiddenOnesToo() throws {
        for path in ["docs/Plan.md", "docs/plan b.txt", "docs/old/airplane.txt", ".config/plan", "My.app/Contents/plan.json", "docs/other.md"] { try make(path) }
        let index = try index()
        XCTAssertEqual(try found("plan", index), ["docs/Plan.md", "docs/plan b.txt", "docs/old/airplane.txt", ".config/plan", "My.app/Contents/plan.json"])
        XCTAssertEqual(try found("PLAN txt", index), ["docs/plan b.txt", "docs/old/airplane.txt"], "every word, in any order")
        XCTAssertEqual(try found("old/plan", index), ["docs/old/airplane.txt"], "a folder and a part of the name")
        XCTAssertEqual(try found("docs/plan", index), ["docs/Plan.md", "docs/plan b.txt", "docs/old/airplane.txt"])
        XCTAssertEqual(try found("old/", index), ["docs/old"], "a folder as it is typed on the way")
        XCTAssertTrue(try found("ocs/old/other", index).isEmpty)
        XCTAssertEqual(try found("contents", index), ["My.app/Contents"])
        XCTAssertTrue(try found("nothing", index).isEmpty)
        XCTAssertNil(FileNameTerm("p"), "one letter names half of the disk")
        XCTAssertNil(FileNameTerm("  "))
        XCTAssertNotNil(FileNameTerm("한"))
        XCTAssertEqual(index.count, 11, "six files and five folders")
    }

    func testKoreanNamesAreFoundInBothSpellings() throws {
        try make("보고서.hwp".precomposedStringWithCanonicalMapping)
        try make("sub/" + "보고서 2.hwp".decomposedStringWithCanonicalMapping)
        for text in ["보고서", "보고서".decomposedStringWithCanonicalMapping] { XCTAssertEqual(try found(text, index()).count, 2) }
    }

    func testTheIndexIsTheSameFromTheDisk() throws {
        for number in 0..<300 { try make("f\(number % 40)/g\(number % 7)/file \(number).txt") }
        let made = try index(), file = folder.appendingPathComponent("names.index")
        try made.write(to: file)
        let read = try XCTUnwrap(FileNameIndex(contentsOf: file))
        XCTAssertEqual(read.folders, made.folders)
        XCTAssertEqual(Data(read.names), made.names)
        XCTAssertEqual([read.count, Int(read.event)], [made.count, 7])
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int, 0o600)
        XCTAssertEqual(made.search(try XCTUnwrap(FileNameTerm("file 299"))).hits.first?.path, folder.path + "/f19/g5/file 299.txt")
        // Cut short, or something else: no index, and no crash.
        try Data(contentsOf: file).dropLast(9).write(to: file)
        XCTAssertNil(FileNameIndex(contentsOf: file))
        try Data(repeating: 1, count: 500).write(to: file)
        XCTAssertNil(FileNameIndex(contentsOf: file))
    }

    func testWhatChangedSinceIsKnown() throws {
        for path in ["a/one.txt", "a/two.txt", "b/one more.txt"] { try make(path) }
        let index = try index()
        try FileManager.default.removeItem(at: folder.appendingPathComponent("a/one.txt"))
        try make("a/new/deep/one again.txt")
        var changes = FileNameChanges()
        // The folder that changed is told of; what is new in it is found from there.
        XCTAssertTrue(changes.read([folder.path + "/a"], in: index, sparing: []))
        XCTAssertEqual(Set(try found("one", index, changes)), ["b/one more.txt", "a/new/deep/one again.txt"])
        XCTAssertEqual(try found("two", index, changes), ["a/two.txt"])
        var few = FileNameChanges()
        XCTAssertFalse(few.read([folder.path + "/a", folder.path + "/b", folder.path], in: index, limit: 1, sparing: []))
        XCTAssertTrue(FileNameChanges.isSpared("/Users/me/Library/Caches/x", []))
        XCTAssertTrue(FileNameChanges.isSpared("/System/Volumes/Data", FileNameIndex.spared))
        XCTAssertFalse(FileNameChanges.isSpared("/Users/me/Cachesnot", FileNameIndex.spared))
    }

    /// Deterministic small corpus on every runner. The actual applications
    /// tree, whose size depends on the image, is timed by the opt-in live job.
    func testItIsQuick() throws {
        let live = ProcessInfo.processInfo.environment["AOM_LIVE_FILE_INDEX"] == "1"
        if !live {
            for i in 0..<1024 { try make("Fixture-\(i % 32)/file-\(i).txt") }
            try make("Xcode.app/Contents/Info.plist")
        }
        var clock = Date()
        let index = try XCTUnwrap(FileNameIndex.build(root: live ? "/Applications" : folder.path, sparing: [], event: 0))
        if !live { XCTAssertEqual(try found("info.plist", index), ["Xcode.app/Contents/Info.plist"]) }
        let built = Date().timeIntervalSince(clock)
        clock = Date()
        for text in ["info.plist", "xcode", "zzqqxx", "co"] { _ = index.search(try XCTUnwrap(FileNameTerm(text))) }
        let searched = Date().timeIntervalSince(clock) / 4
        print("AOM95 names: \(index.count) in \(built) s, \(index.names.count + index.folders.count * 12) bytes, a search \(searched) s")
        XCTAssertLessThan(searched, 0.5)
    }

    // MARK: Similar photos

    private func picture(_ seed: Int, size: CGSize, shift: CGFloat = 0) -> CGImage {
        let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(gray: 0.8, alpha: 1)
        context.fill(CGRect(origin: .zero, size: size))
        var random = UInt64(seed) &* 0x9E37_79B9_7F4A_7C15
        for _ in 0..<14 {
            func next() -> CGFloat { random = random &* 6364136223846793005 &+ 1442695040888963407; return CGFloat(random >> 40) / CGFloat(1 << 24) }
            context.setFillColor(gray: next(), alpha: 1)
            context.fill(CGRect(x: (next() + shift) * size.width, y: next() * size.height, width: (0.1 + next() * 0.3) * size.width, height: (0.1 + next() * 0.3) * size.height))
        }
        return context.makeImage()!
    }

    private func write(_ image: CGImage, _ name: String, _ facts: [CFString: Any] = [:], type: UTType = .jpeg) throws -> URL {
        let url = folder.appendingPathComponent(name)
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, facts as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return url
    }

    func testOnePictureInTwoSizesAndABurst() throws {
        func taken(_ time: String) -> [CFString: Any] { [kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2026:05:01 " + time]] }
        let large = CGSize(width: 1200, height: 900)
        let files = [try write(picture(1, size: large), "a.jpg", taken("10:00:00")),
                     try write(picture(1, size: CGSize(width: 400, height: 300)), "a small.jpg"),
                     try write(picture(2, size: large), "b1.jpg", taken("11:00:00")),
                     try write(picture(2, size: large, shift: 0.01), "b2.jpg", taken("11:00:02")),
                     try write(picture(3, size: large), "c.jpg", taken("11:00:03"))]
        let sets = SimilarPhotos.find(files.map { .init(url: $0, size: 1000, created: Date(timeIntervalSince1970: 0)) })
        XCTAssertEqual(Set(sets.map { Set($0.map(\.url.lastPathComponent)) }), [["a.jpg", "a small.jpg"], ["b1.jpg", "b2.jpg"]])
        XCTAssertEqual(sets.first { $0.count == 2 && $0[0].width == 1200 && $0[1].width == 400 }?.first?.url.lastPathComponent, "a.jpg", "the largest first")
    }

    @MainActor func testNothingIsCheckedForThem() throws {
        let one = SimilarPhotos.Print(url: folder.appendingPathComponent("a.jpg"), bytes: 10, width: 4, height: 3, taken: nil, steps: 0, greys: [])
        let review = SystemToolsModel.review(of: [[one, one]], in: "Pictures")
        XCTAssertTrue(review.selected.isEmpty)
        XCTAssertEqual(review.title, "1 Set of Similar Pictures in Pictures")
    }

    // MARK: Updates

    func testVersionsInOrder() {
        for (new, old) in [("1.10", "1.9"), ("2.0.1", "2.0"), ("2.0", "2.0-beta.3"), ("2.0b2", "2.0b1"), ("v3", "2.9"), ("26.11.0", "26.9.4"), ("1.0.0.1", "1")] {
            XCTAssertTrue(AppUpdates.isNewer(new, than: old), "\(new) \(old)")
            XCTAssertFalse(AppUpdates.isNewer(old, than: new), "\(old) \(new)")
        }
        for (a, b) in [("2.0", "2"), ("1.2.3", "1.2.3"), ("1.2+45", "1.2"), ("4.1 (4100)", "4.1")] { XCTAssertFalse(AppUpdates.isNewer(a, than: b)); XCTAssertFalse(AppUpdates.isNewer(b, than: a)) }
    }

    func testAFeedTellsTheNewestForThisMac() {
        let feed = """
        <?xml version="1.0"?><rss xmlns:sparkle="x"><channel>
        <item><enclosure url="a" sparkle:version="8" sparkle:shortVersionString="1.3"/></item>
        <item><sparkle:version>12</sparkle:version><sparkle:shortVersionString>1.5</sparkle:shortVersionString><sparkle:minimumSystemVersion>14.0</sparkle:minimumSystemVersion><enclosure url="b"/></item>
        <item><sparkle:version>20</sparkle:version><sparkle:shortVersionString>2.0</sparkle:shortVersionString><sparkle:minimumSystemVersion>99.0</sparkle:minimumSystemVersion></item>
        <item><sparkle:version>21</sparkle:version><sparkle:shortVersionString>2.1</sparkle:shortVersionString><sparkle:channel>beta</sparkle:channel></item>
        </channel></rss>
        """
        let system = OperatingSystemVersion(majorVersion: 27, minorVersion: 3, patchVersion: 0)
        XCTAssertEqual(AppUpdates.sparkle(Data(feed.utf8), system: system), .init(version: "1.5", build: "12"))
        XCTAssertNil(AppUpdates.sparkle(Data("<html>Not found".utf8), system: system))
        let app = AppUpdates.App(url: folder, bundleID: "a.b", name: "A", version: "1.5", build: "11", source: .sparkle(folder))
        XCTAssertTrue(AppUpdates.isUpdate(.init(version: "1.5", build: "12"), for: app), "the build decides")
    }

    func testElectronAndTheStore() throws {
        XCTAssertEqual(AppUpdates.electronFile("provider: generic\nurl: 'https://example.com/feed/'\nchannel: stable\n")?.absoluteString, "https://example.com/feed/stable-mac.yml")
        XCTAssertEqual(AppUpdates.electronFile("owner: me\nrepo: it\nprovider: github\n")?.absoluteString, "https://github.com/me/it/releases/latest/download/latest-mac.yml")
        XCTAssertNil(AppUpdates.electronFile("provider: generic\nurl: http://example.com\n"), "never in the open")
        XCTAssertNil(AppUpdates.electronFile("provider: s3\n"))
        XCTAssertEqual(AppUpdates.electron(Data("version: 1.7.2\nfiles:\n  - url: a.zip\n    version: 9\n".utf8)), .init(version: "1.7.2"))
        let answer = #"{"resultCount":2,"results":[{"bundleId":"a.b","version":"26.11.0","trackId":5,"kind":"mac-software"},{"bundleId":"a.c","version":"1","trackId":6,"kind":"software"}]}"#
        XCTAssertEqual(AppUpdates.store(Data(answer.utf8)), ["a.b": .init(version: "26.11.0", page: URL(string: "macappstore://apps.apple.com/app/id5"))])
        XCTAssertEqual(AppUpdates.storeQuestion(["a.b", "c.d"], region: "KR")?.absoluteString, "https://itunes.apple.com/lookup?bundleId=a.b,c.d&country=kr&entity=macSoftware&limit=200")
    }

    // MARK: Words on a scan

    func testStoppingDuringLastPageRecognitionLeavesNoCopy() async throws {
        let size = CGSize(width: 160, height: 200)
        let scan = PDFDocument(), file = folder.appendingPathComponent("scan.pdf")
        let image = NSImage(cgImage: picture(1, size: size), size: size)
        scan.insert(try XCTUnwrap(PDFPage(image: image)), at: 0)
        XCTAssertTrue(scan.write(to: file))
        let line = AOMJobLine()
        do {
            _ = try await SearchablePDF.write(file, line) { _ in
                line.stop()
                return [PDFTools.Line(text: "Fixture", box: CGRect(x: 0.2, y: 0.5, width: 0.3, height: 0.1))]
            }
            XCTFail("A stopped scan must not publish a PDF")
        } catch is CancellationError {}
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["scan.pdf"])
    }

    func testAScanCanBeSearched() async throws {
        let size = CGSize(width: 1000, height: 1400)
        let context = CGContext(data: nil, width: 1000, height: 1400, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(origin: .zero, size: size))
        let page = try XCTUnwrap(PDFPage(image: NSImage(cgImage: context.makeImage()!, size: NSSize(width: 500, height: 700))))
        let scan = PDFDocument(), file = folder.appendingPathComponent("scan.pdf")
        scan.insert(page, at: 0)
        XCTAssertTrue(scan.write(to: file))
        XCTAssertFalse(PDFTools.hasWords(try XCTUnwrap(PDFDocument(url: file)?.page(at: 0))))
        let words = PDFTools.Line(text: "Invoice 2026 영수증", box: CGRect(x: 0.1, y: 0.8, width: 0.5, height: 0.03))
        let made = try await SearchablePDF.write(file, read: { _ in [words] })
        XCTAssertEqual(made.place.lastPathComponent, "scan searchable.pdf")
        XCTAssertEqual(made.read, 1)
        let result = try XCTUnwrap(PDFDocument(url: made.place)), only = try XCTUnwrap(result.page(at: 0))
        XCTAssertEqual(only.bounds(for: .cropBox).size, NSSize(width: 500, height: 700))
        let text = try XCTUnwrap(result.string)
        XCTAssertTrue(text.contains("Invoice 2026"), text)
        XCTAssertTrue(text.precomposedStringWithCanonicalMapping.contains("영수증"), text)
        // Found where it stands on the page.
        let box = try XCTUnwrap(result.findString("Invoice", withOptions: []).first).bounds(for: only)
        XCTAssertEqual(box.minX, 50, accuracy: 8)
        XCTAssertEqual(box.midY, 570, accuracy: 15)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path), "the scan stays")
        // Again: there is nothing left to read.
        do { _ = try await SearchablePDF.write(made.place, read: { _ in [words] }); XCTFail("read twice") } catch { XCTAssertEqual(error as? SearchablePDF.Failure, .hasWords) }
    }

    // MARK: Without the place

    func testAPhotoLosesItsPlaceAndNothingElse() async throws {
        let facts: [CFString: Any] = [kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 37.5, kCGImagePropertyGPSLatitudeRef: "N", kCGImagePropertyGPSLongitude: 127.0, kCGImagePropertyGPSLongitudeRef: "E"],
                                      kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2026:05:01 10:00:00"],
                                      kCGImagePropertyOrientation: 6]
        for (name, type) in [("photo.jpg", UTType.jpeg), ("photo.heic", .heic), ("photo.png", .png)] {
            let file = try write(picture(1, size: CGSize(width: 320, height: 240)), name, facts, type: type)
            guard try await LocationRemover.hasLocation(file) else { XCTAssertNotEqual(type, .jpeg); continue }
            let made = await PhotoLocation.copies(of: [file])
            XCTAssertEqual(made.cleaned, 1, name)
            let copy = try XCTUnwrap(made.files.first)
            XCTAssertEqual(copy.lastPathComponent, name)
            let stays = try await LocationRemover.hasLocation(copy)
            XCTAssertFalse(stays, name)
            let original = try await LocationRemover.hasLocation(file)
            XCTAssertTrue(original, "the original keeps its own")
            let source = try XCTUnwrap(CGImageSourceCreateWithURL(copy as CFURL, nil))
            let kept = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any], exif = kept?[kCGImagePropertyExifDictionary] as? [CFString: Any]
            XCTAssertEqual(kept?[kCGImagePropertyOrientation] as? Int, 6, "\(name) is still the right way up")
            XCTAssertEqual(exif?[kCGImagePropertyExifDateTimeOriginal] as? String, "2026:05:01 10:00:00", name)
        }
        let plain = folder.appendingPathComponent("notes.txt")
        try Data("a".utf8).write(to: plain)
        let made = await PhotoLocation.copies(of: [plain])
        XCTAssertEqual(made.files, [plain], "what tells no place goes as it is")
    }

    // MARK: Downloads

    @MainActor
    func testOldIslandTransferCannotShelveANewerFile() throws {
        let notice = DownloadNotice.shared
        defer { notice.dismiss() }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        notice.tell([folder.appendingPathComponent("a.zip")], "Downloaded")
        let previous = try XCTUnwrap(notice.activity)
        notice.tell([folder.appendingPathComponent("b.m4a")], "Recorded")
        let current = try XCTUnwrap(notice.activity)
        AOMIslandController.shared.activate(previous, action: "shelf")
        XCTAssertEqual(notice.activity, current)
        AOMIslandController.shared.activate(current, action: "shelf")
        XCTAssertNil(notice.activity, "the current row can still be handled even when the file has gone")
    }

    func testWhatCountsAsADownload() {
        let now = Date(), folder = "/Users/me/Downloads"
        func isOne(_ name: String, from: Bool = true, age: TimeInterval = 2) -> Bool {
            DownloadNotice.isDownload(folder + "/" + name, in: folder, cameFrom: from, changed: now - age, now: now)
        }
        XCTAssertTrue(isOne("a.zip"))
        XCTAssertFalse(isOne("a.zip.crdownload"))
        XCTAssertFalse(isOne("a.zip", from: false), "made here")
        XCTAssertFalse(isOne("a.zip", age: 4000), "moved here")
        XCTAssertFalse(isOne("sub/a.zip"))
        XCTAssertFalse(isOne(".hidden"))
        XCTAssertEqual(DownloadNotice.name([URL(fileURLWithPath: "/a"), URL(fileURLWithPath: "/b")]), "2 files")
    }
}
