import XCTest
import AOMCore
@testable import AllOfMacOS

/// No player, media, user's folders, cursor tracking or desktop image.
final class StudioProjectFileTests: XCTestCase {
    private typealias ProjectFile = AOMStudioProjectFile
    private var source: URL!
    private var sidecar: URL { AOMStudioProject.url(for: source) }

    override func setUpWithError() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        source = folder.appendingPathComponent("fixture.mp4")
        try Data([0, 1, 2]).write(to: source)
    }

    override func tearDownWithError() throws {
        if let source { try FileManager.default.removeItem(at: source.deletingLastPathComponent()) }
    }

    private func draft() -> AOMStudioProject {
        AOMStudioProject(sourceName: source.lastPathComponent, sourceBytes: 3, sourceDuration: 8,
                         clips: [AOMStudioClip(start: 1, end: 4)], settings: AOMStudioSettings())
    }

    func testMissingProjectCanBeCreatedAndEditedWithoutChangingRecording() throws {
        var opened = ProjectFile.open(for: source, duration: 8)
        XCTAssertNil(opened.project)
        XCTAssertNil(opened.file.problem)
        XCTAssertFalse(FileManager.default.fileExists(atPath: sidecar.path))
        var edit = draft()
        try opened.file.save(edit)
        XCTAssertEqual(AOMStudioProject.read(for: source, duration: 8), edit)
        var restored = ProjectFile.open(for: source, duration: 8)
        XCTAssertEqual(restored.project, edit)
        XCTAssertNil(restored.file.problem)
        edit.muteAudio = true
        try restored.file.save(edit)
        edit.clips[0].end = 7
        try restored.file.save(edit)
        XCTAssertEqual(AOMStudioProject.read(for: source, duration: 8), edit)
        XCTAssertEqual(try Data(contentsOf: source), Data([0, 1, 2]))
    }

    func testInvalidIncompatibleAndUnrelatedProjectsCannotBeReplacedByDefaults() throws {
        var mismatch = draft()
        mismatch.sourceName = "other.mp4"
        var wrongSize = draft()
        wrongSize.sourceBytes += 1
        var wrongDuration = draft()
        wrongDuration.sourceDuration += 1
        var invalid = draft()
        invalid.clips.removeAll()
        let encoder = JSONEncoder()
        let cases: [(Data, ProjectFile.Problem)] = [
            (Data(), .invalid),
            (Data("{".utf8), .invalid),
            (Data(#"{"version":9001}"#.utf8), .incompatible),
            (try encoder.encode(mismatch), .differentRecording),
            (try encoder.encode(wrongSize), .differentRecording),
            (try encoder.encode(wrongDuration), .differentRecording),
            (try encoder.encode(invalid), .invalid)
        ]
        for (bytes, problem) in cases {
            try bytes.write(to: sidecar, options: .atomic)
            var opened = ProjectFile.open(for: source, duration: 8)
            XCTAssertNil(opened.project)
            XCTAssertEqual(opened.file.problem, problem)
            XCTAssertThrowsError(try opened.file.save(draft()))
            XCTAssertThrowsError(try draft().write(for: source))
            XCTAssertEqual(try Data(contentsOf: sidecar), bytes)
        }
    }

    func testLinkedOrNonRegularProjectNeverCountsAsMissing() throws {
        let other = source.deletingLastPathComponent().appendingPathComponent("other")
        try Data([1, 2]).write(to: other)
        try FileManager.default.createSymbolicLink(at: sidecar, withDestinationURL: other)
        var file = ProjectFile.open(for: source, duration: 8).file
        XCTAssertEqual(file.problem, .unreadable)
        XCTAssertThrowsError(try file.save(draft()))
        XCTAssertEqual(try Data(contentsOf: other), Data([1, 2]))
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: sidecar.path), other.path)
        try FileManager.default.removeItem(at: sidecar)
        try FileManager.default.createDirectory(at: sidecar, withIntermediateDirectories: false)
        XCTAssertEqual(ProjectFile.open(for: source, duration: 8).file.problem, .unreadable)
    }

    func testOversizedProjectReportsItsOwnLimitAndRemainsIntact() throws {
        try Data().write(to: sidecar)
        let handle = try FileHandle(forWritingTo: sidecar)
        let size = UInt64(AOMStudioProject.maximumBytes + 1)
        try handle.truncate(atOffset: size)
        try handle.close()
        var file = ProjectFile.open(for: source, duration: 8).file
        XCTAssertEqual(file.problem, .tooLarge)
        XCTAssertTrue(file.problem?.localizedDescription.contains("40 MB") == true)
        XCTAssertThrowsError(try file.save(draft()))
        XCTAssertEqual(try sidecar.resourceValues(forKeys: [.fileSizeKey]).fileSize, Int(size))
    }

    func testCopyRequiresFreshNameAndKeepsAutosavesOffOriginal() throws {
        let original = Data("not loadable".utf8)
        try original.write(to: sidecar)
        var file = ProjectFile.open(for: source, duration: 8).file
        let copy = sidecar.appendingPathExtension("copy")
        let occupied = sidecar.appendingPathExtension("occupied")
        try Data([7]).write(to: occupied)
        var edit = draft()
        XCTAssertThrowsError(try file.save(edit, as: occupied))
        XCTAssertEqual(file.problem, .invalid)
        XCTAssertEqual(try Data(contentsOf: occupied), Data([7]))
        XCTAssertThrowsError(try file.save(edit, as: sidecar))
        try file.save(edit, as: copy)
        XCTAssertEqual(file.destination, copy)
        XCTAssertTrue(file.isCopy)
        XCTAssertNil(file.problem)
        edit.muteAudio = true
        try file.save(edit)
        XCTAssertEqual(try JSONDecoder().decode(AOMStudioProject.self, from: Data(contentsOf: copy)), edit)
        XCTAssertEqual(try Data(contentsOf: sidecar), original)
        let remaining = try FileManager.default.contentsOfDirectory(atPath: source.deletingLastPathComponent().path)
        XCTAssertFalse(remaining.contains { $0.hasPrefix(".aom-project-") })
    }

    func testSeparateEditorsCannotClobberLateOrReplacedProject() throws {
        var first = ProjectFile.open(for: source, duration: 8).file
        let edit = draft()
        try edit.write(for: source)
        XCTAssertThrowsError(try first.save(draft()))
        XCTAssertEqual(first.problem, .changed)
        XCTAssertEqual(AOMStudioProject.read(for: source, duration: 8), edit)
        var second = ProjectFile.open(for: source, duration: 8).file
        let otherBytes = Data("externally changed".utf8)
        try otherBytes.write(to: sidecar, options: .atomic)
        XCTAssertThrowsError(try second.save(draft()))
        XCTAssertEqual(second.problem, .changed)
        XCTAssertEqual(try Data(contentsOf: sidecar), otherBytes)
    }

    func testSameSizeRecordingReplacementBlocksExistingEditor() throws {
        try draft().write(for: source)
        var file = ProjectFile.open(for: source, duration: 8).file
        let bytes = try Data(contentsOf: sidecar)
        try Data([4, 5, 6]).write(to: source, options: .atomic)
        XCTAssertThrowsError(try file.save(draft()))
        XCTAssertEqual(file.problem, .sourceChanged)
        XCTAssertEqual(try Data(contentsOf: sidecar), bytes)
    }

    func testExportPreflightChecksTheRecordingEvenWhenSidecarIsProtected() throws {
        let original = Data("invalid".utf8)
        try original.write(to: sidecar)
        var file = ProjectFile.open(for: source, duration: 8).file
        XCTAssertNoThrow(try file.checkRecording())
        XCTAssertEqual(file.problem, .invalid)
        try Data([1, 2, 3]).write(to: source, options: .atomic)
        XCTAssertThrowsError(try file.checkRecording()) { error in
            XCTAssertEqual(error as? ProjectFile.Problem, .sourceChanged)
        }
        XCTAssertEqual(file.problem, .sourceChanged)
        XCTAssertEqual(try Data(contentsOf: sidecar), original)
    }

    func testMissingSavedPictureAndRawTrackKeepEmbeddedAssets() {
        let picture = AOMVideoBackground(kind: .wallpaper, imagePath: "/fixture/absent")
        let settings = AOMStudioSettings(cursorPoints: [AOMCursorPoint(time: 1, x: 0.2, y: 0.5)],
                                         clicks: [AOMClickEvent(time: 2, x: 0.4, y: 0.1)], background: picture)
        let assets = RecordingProjectAssets(settings: settings, hasRawTrack: false, readable: { _ in false })
        XCTAssertEqual(assets.background, picture)
        XCTAssertTrue(assets.missingPicture)
        XCTAssertEqual(assets.embeddedTrack?.points, settings.cursorPoints)
        XCTAssertEqual(assets.embeddedTrack?.clicks, settings.clicks)
        let withRaw = RecordingProjectAssets(settings: settings, hasRawTrack: true, readable: { _ in true })
        XCTAssertNil(withRaw.embeddedTrack)
        XCTAssertFalse(withRaw.missingPicture)
        let noPath = RecordingProjectAssets(settings: AOMStudioSettings(background: .init(kind: .wallpaper)),
                                            hasRawTrack: false, readable: { _ in XCTFail("No picture selected"); return false })
        XCTAssertTrue(noPath.missingPicture)
        XCTAssertNil(noPath.background.imagePath)
    }
}
