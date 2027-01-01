import AVFoundation
import AppKit
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.17: what the review of the service fixes changed or wanted to see on a real file.
@MainActor
final class AOM917ServicesTests: XCTestCase {
    private func folder() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }

    private func picture(_ width: Int, _ height: Int) throws -> CVPixelBuffer {
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &made)
        return try XCTUnwrap(made)
    }

    /// As `ScreenRecordingService` makes it.
    private func movie(at url: URL) throws -> (writer: AVAssetWriter, video: AVAssetWriterInput, pictures: AVAssetWriterInputPixelBufferAdaptor) {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        writer.movieFragmentInterval = CMTime(seconds: 2, preferredTimescale: 600)
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 320, AVVideoHeightKey: 200])
        video.expectsMediaDataInRealTime = true
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 320, kCVPixelBufferHeightKey as String: 200])
        writer.add(video)
        XCTAssertTrue(writer.startWriting())
        return (writer, video, adaptor)
    }

    /// Delete Recording moves to the Trash only the file that was opened as the
    /// take began: a finished movie has to be that one still.
    func testAFinishedMovieIsTheFileThatWasOpenedAsItBegan() async throws {
        let url = try folder().appendingPathComponent("take.mp4")
        let (writer, video, pictures) = try movie(at: url)
        let output = try XCTUnwrap(RecordingOutput(url), "the file is there once writing began")
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<150 {
            while !video.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 2_000_000) }
            XCTAssertTrue(pictures.append(try picture(320, 200), withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 30)))
        }
        video.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed)
        XCTAssertTrue(output.isCurrent)
        let seconds = CMTimeGetSeconds(try await AVURLAsset(url: url).load(.duration))
        XCTAssertGreaterThan(seconds, 4, "two fragments and more")
        output.discard()
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testADiscardedTakeLeavesNothing() throws {
        let url = try folder().appendingPathComponent("take.mp4")
        let (writer, _, _) = try movie(at: url)
        let output = try XCTUnwrap(RecordingOutput(url))
        writer.cancelWriting()
        output.discard()
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testASavedVideoLeavesAFileThatCameMeanwhile() throws {
        let root = try folder(), source = root.appendingPathComponent("source.mp4"), target = root.appendingPathComponent("saved.mp4")
        try Data("movie".utf8).write(to: source)
        let free = AOMFileSlot(target)
        try Data("somebody else's".utf8).write(to: target)
        XCTAssertThrowsError(try CapturePreviewActions.copy(source, to: free))
        XCTAssertEqual(try Data(contentsOf: target), Data("somebody else's".utf8))
        // The one the panel asked about is replaced.
        try CapturePreviewActions.copy(source, to: AOMFileSlot(target))
        XCTAssertEqual(try Data(contentsOf: target), Data("movie".utf8))
        try CapturePreviewActions.copy(source, to: AOMFileSlot(source))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path).sorted(), ["saved.mp4", "source.mp4"])
    }

    func testADamagedPinJournalIsKeptAndDoesNotStopParking() throws {
        let name = "pin-journal-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let damaged = Data("[{".utf8)
        defaults.set(damaged, forKey: WindowPinRestoration.key)
        XCTAssertNil(WindowPinRestoration.entries(in: defaults))
        XCTAssertEqual(WindowPinRestoration.setAside(in: defaults).count, 0)
        XCTAssertEqual(defaults.data(forKey: WindowPinRestoration.key + ".unreadable"), damaged)
    }
}
