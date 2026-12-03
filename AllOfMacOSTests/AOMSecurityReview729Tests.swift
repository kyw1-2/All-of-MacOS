import AppKit
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 7.29 security review (docs/security-review-7.29.md): S1 download mark,
/// S2 links in the chosen folder, S3 room on the volume, S4 meeting links,
/// M1 remembered connections, C1–C3 workflow conventions, B1 photo orientation.
@MainActor
final class AOMSecurityReview729Tests: XCTestCase {
    private func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("aom729sec-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    /// Marks `url` the way a browser marks a download; the mark as macOS
    /// stored it. Skips the test on a volume without extended attributes.
    private func markAsDownloaded(_ url: URL) throws -> Data {
        guard FolderRuleMetadata.setAttribute(AOMQuarantine.attribute, Data("0083;65f0a1b2;Safari;".utf8), at: url.path),
              let mark = AOMQuarantine.mark(of: url) else {
            throw XCTSkip("This volume keeps no extended attributes.")
        }
        return mark
    }

    // MARK: S1 — the download mark

    func testArchiveContentsKeepTheDownloadMark() throws {
        let root = try temporaryFolder()
        let source = root.appendingPathComponent("payload", isDirectory: true)
        try FileManager.default.createDirectory(at: source.appendingPathComponent("sub"), withIntermediateDirectories: true)
        try Data("installer".utf8).write(to: source.appendingPathComponent("sub/setup.pkg"))
        for format in AOMArchive.Format.allCases {
            let archive = root.appendingPathComponent("mark." + format.pathExtension)
            try AOMArchive.create([source], format: format, to: archive)
            let mark = try markAsDownloaded(archive)
            let out = root.appendingPathComponent("out-" + format.rawValue, isDirectory: true)
            let result = try AOMArchive.extract(archive, to: out)
            let file = try XCTUnwrap(result.written.first { $0.lastPathComponent == "setup.pkg" }, format.title)
            XCTAssertEqual(AOMQuarantine.mark(of: file), mark, format.title)
            XCTAssertEqual(AOMQuarantine.mark(of: out.appendingPathComponent("payload")), mark,
                           "\(format.title): folders too (an app bundle is one)")
            XCTAssertEqual(AOMQuarantine.mark(of: out.appendingPathComponent("payload/sub")), mark, format.title)
        }
    }

    func testAnArchiveMadeHereLeavesNoMark() throws {
        let root = try temporaryFolder()
        let source = root.appendingPathComponent("a.txt")
        try Data("local".utf8).write(to: source)
        let archive = root.appendingPathComponent("local.zip")
        try AOMArchive.create([source], format: .zip, to: archive)
        let result = try AOMArchive.extract(archive, to: root.appendingPathComponent("out", isDirectory: true))
        XCTAssertNil(AOMQuarantine.mark(of: try XCTUnwrap(result.written.first)))
        XCTAssertTrue(AOMQuarantine.apply(nil, to: source), "no mark, nothing to do")
    }

    func testApprovingAnArchiveNeverApprovesWhatIsInside() {
        func inherited(_ record: String) -> String { String(decoding: AOMQuarantine.inherited(Data(record.utf8)), as: UTF8.self) }
        XCTAssertEqual(inherited("00c3;65f0a1b2;Safari;"), "0083;65f0a1b2;Safari;", "the user-approved flag is cleared")
        XCTAssertEqual(inherited("01c3;5;Chrome;ABCD"), "0183;5;Chrome;ABCD", "every other flag and field is kept")
        XCTAssertEqual(inherited("0083;65f0a1b2;Safari;"), "0083;65f0a1b2;Safari;")
        XCTAssertEqual(inherited("0040;x;y;"), "0000;x;y;", "the flags keep their width")
        XCTAssertEqual(inherited("not a record"), "not a record")
    }

    func testZipSheetKeepsTheDownloadMarkToo() throws {
        let root = try temporaryFolder()
        let source = root.appendingPathComponent("Bundle", isDirectory: true)
        try FileManager.default.createDirectory(at: source.appendingPathComponent("inner"), withIntermediateDirectories: true)
        try Data("pkg".utf8).write(to: source.appendingPathComponent("inner/setup.pkg"))
        let zip = root.appendingPathComponent("bundle.zip")
        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-c", "-k", "--keepParent", source.path, zip.path]
        try ditto.run(); ditto.waitUntilExit()
        XCTAssertEqual(ditto.terminationStatus, 0)
        let mark = try markAsDownloaded(zip)
        let out = root.appendingPathComponent("out", isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let entries = try ZipArchive.entries(of: zip).filter { !$0.isDirectory }
        let outcome = ZipArchive.extract(entries, from: zip, into: out)
        XCTAssertTrue(outcome.failures.isEmpty, "\(outcome.failures)")
        let file = try XCTUnwrap(outcome.written.first)
        XCTAssertEqual(AOMQuarantine.mark(of: file), mark)
        XCTAssertEqual(AOMQuarantine.mark(of: out.appendingPathComponent("Bundle")), mark, "folders too (an app bundle is one)")
    }

    // MARK: S2 — a link already in the chosen folder

    func testArchiveExtractionNeverFollowsALinkInTheChosenFolder() throws {
        let root = try temporaryFolder()
        let source = root.appendingPathComponent("docs", isDirectory: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: source.appendingPathComponent("note.txt"))
        let archive = root.appendingPathComponent("docs.zip")
        try AOMArchive.create([source], format: .zip, to: archive)

        let elsewhere = root.appendingPathComponent("elsewhere", isDirectory: true)
        let out = root.appendingPathComponent("out", isDirectory: true)
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: out.appendingPathComponent("docs"), withDestinationURL: elsewhere)

        let result = try AOMArchive.extract(archive, to: out)
        XCTAssertTrue(result.written.isEmpty, "\(result.written)")
        XCTAssertFalse(result.skipped.isEmpty)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: elsewhere.path), [], "nothing went through the link")

        // The same archive into a clean folder still unpacks.
        let clean = root.appendingPathComponent("clean", isDirectory: true)
        XCTAssertEqual(try AOMArchive.extract(archive, to: clean).written.map(\.lastPathComponent), ["note.txt"])
    }

    func testAnArchiveSavedInsideItsOwnFolderLeavesItselfOut() throws {
        let root = try temporaryFolder()
        let source = root.appendingPathComponent("project", isDirectory: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: source.appendingPathComponent("a.txt"))
        let archive = source.appendingPathComponent("project.zip")
        try AOMArchive.create([source], format: .zip, to: archive)
        XCTAssertEqual(try AOMArchive.list(archive).filter { !$0.isDirectory }.map(\.path), ["project/a.txt"])
    }

    // MARK: O7 — compression alone isn't offered as an archive

    func testOnlyTarballsAreOfferedForCompressedNames() {
        XCTAssertTrue(AOMArchive.isArchive(URL(fileURLWithPath: "/tmp/src.tar.gz")))
        XCTAssertTrue(AOMArchive.isArchive(URL(fileURLWithPath: "/tmp/src.TAR.XZ")))
        XCTAssertTrue(AOMArchive.isArchive(URL(fileURLWithPath: "/tmp/src.tgz")))
        XCTAssertFalse(AOMArchive.isArchive(URL(fileURLWithPath: "/tmp/log.txt.gz")), "a lone compressed file fails in libarchive")
        XCTAssertFalse(AOMArchive.isArchive(URL(fileURLWithPath: "/tmp/notes.txt")))
    }

    // MARK: S3 — room on the volume

    func testArchiveExtractionStopsBeforeItFillsTheDisk() throws {
        XCTAssertNil(AOMArchive.writeAllowance(free: nil), "unknown free space: no limit, as before")
        XCTAssertEqual(AOMArchive.writeAllowance(free: 1_000), 950)
        XCTAssertEqual(AOMArchive.writeAllowance(free: 100_000_000_000), 99_000_000_000, "the reserve is at most 1 GB")
        XCTAssertEqual(AOMArchive.writeAllowance(free: -5), 0)

        let root = try temporaryFolder()
        let zeros = root.appendingPathComponent("zeros.bin")
        try Data(count: 600_000).write(to: zeros)
        let archive = root.appendingPathComponent("small-on-disk.zip")
        try AOMArchive.create([zeros], format: .zip, to: archive)
        let out = root.appendingPathComponent("out", isDirectory: true)
        XCTAssertThrowsError(try AOMArchive.extract(archive, to: out, freeSpace: { _ in 100_000 })) {
            XCTAssertEqual($0 as? AOMArchive.Failure, .noRoom("out"))
        }
        XCTAssertEqual((try? FileManager.default.contentsOfDirectory(atPath: out.path)) ?? [], [], "the cut-off file is removed")
        XCTAssertEqual(try AOMArchive.extract(archive, to: out, freeSpace: { _ in 10_000_000 }).written.count, 1)
    }

    // MARK: S4 — meeting links

    func testMeetingLinksAreWebOrMeetingAppLinksOnly() {
        XCTAssertNil(PaletteSchedule.meetingLink(in: ["file://zoom.us/System/Applications/Calculator.app"]))
        XCTAssertNil(PaletteSchedule.meetingLink(in: ["ssh://zoom.us", "smb://teams.microsoft.com/share", "vnc://meet.google.com"]))
        XCTAssertEqual(PaletteSchedule.meetingLink(in: ["file://zoom.us/tmp/x", "https://us02web.zoom.us/j/1"])?.scheme, "https",
                       "the web link after a refused one is still found")
    }

    // MARK: M1 — remembered connections

    func testRememberedConnectionsStayBounded() {
        let old: Set<String> = ["a|1.1.1.1:443", "b|2.2.2.2:443"]
        let now: Set<String> = ["c|3.3.3.3:80"]
        XCTAssertEqual(ConnectionMap.remembered(old, adding: now), old.union(now))
        XCTAssertEqual(ConnectionMap.remembered(old, adding: now, limit: 2), now, "past the limit: start again from what is open")
        let many = Set((0..<5).map { "p|h:\($0)" })
        XCTAssertEqual(ConnectionMap.remembered(many, adding: many, limit: 2), many, "what is open now is always kept")
    }

    // MARK: C1–C3 — workflow conventions

    /// Pure: which of the reviewed workflow rules `text` breaks. A source
    /// convention checked line by line (as DesignTokenHygieneTests does for
    /// views), not a YAML parser.
    /// - C1: a workflow that reads `secrets.` has no workflow-wide write token.
    /// - C2: an action outside GitHub's own `actions/` is named by commit.
    /// - C3: no workflow input or event text inside a `run:` script.
    static func workflowProblems(_ text: String) -> [String] {
        func injects(_ line: String) -> Bool {
            line.contains("${{ inputs.") || line.contains("${{ github.event.") || line.contains("${{ github.head_ref")
        }
        var problems: [String] = []
        var inTopPermissions = false
        var topLevelWrites = false
        var readsSecrets = false
        var runIndent: Int?
        for (index, raw) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            let line = String(raw)
            let body = String(line.drop(while: { $0 == " " }))
            let indent = line.count - body.count
            if body.isEmpty || body.hasPrefix("#") { continue }
            if body.contains("${{ secrets.") { readsSecrets = true }
            if indent == 0 {
                inTopPermissions = body.hasPrefix("permissions:")
                if inTopPermissions, body.contains("write") { topLevelWrites = true }
            } else if inTopPermissions, body.hasSuffix(": write") {
                topLevelWrites = true
            }
            var step = body
            if step.hasPrefix("- ") { step = String(step.dropFirst(2)) }
            if step.hasPrefix("uses:") {
                let named = String(step.dropFirst(5).prefix(while: { $0 != "#" })).filter { $0 != " " && $0 != "\"" && $0 != "'" }
                let version = named.split(separator: "@", maxSplits: 1).dropFirst().first.map(String.init) ?? ""
                let pinned = version.count == 40 && version.allSatisfy(\.isHexDigit)
                if !named.hasPrefix("actions/") && !named.hasPrefix("./") && !pinned {
                    problems.append("line \(index + 1): \(named) is not pinned to a commit")
                }
            }
            if let current = runIndent, indent <= current { runIndent = nil }
            if step.hasPrefix("run:") {
                if injects(step) { problems.append("line \(index + 1): workflow text inside a script; pass it through env") }
                runIndent = indent
            } else if runIndent != nil, injects(body) {
                problems.append("line \(index + 1): workflow text inside a script; pass it through env")
            }
        }
        if readsSecrets, topLevelWrites {
            problems.append("a workflow that reads secrets has a workflow-wide write token; give write to the publishing job only")
        }
        return problems
    }

    func testWorkflowsKeepTheReviewedConventions() throws {
        // The rules themselves, on samples.
        let writeTokenWithSecrets = """
        permissions:
          contents: write
        jobs:
          build:
            steps:
              - uses: actions/checkout@v4
                with:
                  key: ${{ secrets.KEY }}
        """
        XCTAssertEqual(Self.workflowProblems(writeTokenWithSecrets).count, 1, "C1")
        let tagPinned = """
        permissions:
          contents: read
        jobs:
          build:
            steps:
              - uses: someone/tool@v3
        """
        XCTAssertEqual(Self.workflowProblems(tagPinned).count, 1, "C2")
        let inputInScript = """
        permissions:
          contents: read
        jobs:
          build:
            steps:
              - run: |
                  echo "${{ inputs.name }}"
              - run: echo "${{ github.event.pull_request.title }}"
        """
        XCTAssertEqual(Self.workflowProblems(inputInScript).count, 2, "C3: a block and a one-line script")
        let reviewedShape = """
        permissions:
          contents: read
        jobs:
          publish:
            permissions:
              contents: write
            steps:
              - uses: someone/tool@0123456789abcdef0123456789abcdef01234567 # v3
                env:
                  NAME: ${{ inputs.name }}
                  KEY: ${{ secrets.KEY }}
                run: echo "$NAME"
        """
        XCTAssertEqual(Self.workflowProblems(reviewedShape), [], "write on one job, a commit pin, inputs through env")

        // Every workflow in the repository.
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent(".github/workflows")
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "yml" }
        XCTAssertFalse(files.isEmpty, "the workflows are next to the tests' parent folder")
        for file in files {
            XCTAssertEqual(Self.workflowProblems(try String(contentsOf: file, encoding: .utf8)), [], file.lastPathComponent)
        }
    }

    // MARK: B1 — photo orientation

    func testConvertedPhotosComeOutUpright() async throws {
        XCTAssertFalse(MediaConverter.needsUprighting(orientation: 1))
        XCTAssertFalse(MediaConverter.needsUprighting(orientation: 0))
        XCTAssertTrue(MediaConverter.needsUprighting(orientation: 6))
        XCTAssertFalse(MediaConverter.needsUprighting(orientation: 9))

        // 40 × 20 pixels stored on their side (EXIF orientation 6), the way
        // a phone held upright stores a photo.
        let root = try temporaryFolder()
        let source = root.appendingPathComponent("photo.jpg")
        let context = try XCTUnwrap(CGContext(data: nil, width: 40, height: 20, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 40, height: 20))
        let pixels = try XCTUnwrap(context.makeImage())
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(source as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, pixels, [kCGImagePropertyOrientation: 6] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))

        let preset = try XCTUnwrap(MediaConverter.imagePresets.first { $0.fileExtension == "png" })
        let output = try await MediaConverter.convert(source, preset: preset)
        let converted = try XCTUnwrap(CGImageSourceCreateWithURL(output as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
        XCTAssertEqual([converted.width, converted.height], [20, 40], "upright, not left on its side")
    }
}
