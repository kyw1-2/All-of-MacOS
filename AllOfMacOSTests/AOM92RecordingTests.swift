import AVFoundation
import XCTest
@testable import AOMCore
@testable import AllOfMacOS

/// 9.2 (re-review 02): what a recording keeps and how it is written.
final class AOM92RecordingTests: XCTestCase {
    private func movie() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("aom-journal-\(UUID().uuidString).mp4")
        addTeardownBlock { AOMCursorJournal.remove(for: url) }
        return url
    }

    func testDamagedRecordingLogIsKeptBeforeTheNextEvent() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let log = folder.appendingPathComponent(RecordingEventLog.fileName)
        let broken = Data([255, 254, 128])
        try broken.write(to: log)
        RecordingEventLog.append("{}", to: log)
        XCTAssertEqual(try Data(contentsOf: log), Data("{}\n".utf8))
        let siblings = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        let kept = try XCTUnwrap(siblings.first { $0.lastPathComponent.contains(".unreadable-") })
        XCTAssertEqual(try Data(contentsOf: kept), broken)
    }

    func testRecordingCleanupFollowsTheOpenMovieNotItsName() throws {
        let url = movie(), manager = FileManager.default
        defer { try? manager.removeItem(at: url) }
        try Data().write(to: url)
        let original = try XCTUnwrap(RecordingOutput(url))
        let writer = try FileHandle(forWritingTo: url)
        try writer.write(contentsOf: Data([1, 2]))
        try writer.close()
        XCTAssertTrue(original.isCurrent)
        try Data([3]).write(to: url, options: .atomic)
        XCTAssertFalse(original.isCurrent)
        original.discard()
        XCTAssertEqual(try Data(contentsOf: url), Data([3]))
        let replacement = try XCTUnwrap(RecordingOutput(url))
        replacement.discard()
        XCTAssertFalse(manager.fileExists(atPath: url.path))
        try manager.createDirectory(at: url, withIntermediateDirectories: false)
        XCTAssertNil(RecordingOutput(url))
        replacement.discard()
        XCTAssertTrue(manager.fileExists(atPath: url.path))
    }

    func testLateCursorFilesAreNeitherOverwrittenNorRemoved() throws {
        let movie = movie(), journal = AOMCursorJournal(movie: movie)
        let log = AOMCursorJournal.url(for: movie), final = AOMCursorTrack.sidecarURL(for: movie)
        defer { try? FileManager.default.removeItem(at: final) }
        let external = Data("other file".utf8), track = AOMCursorTrack(points: [])
        try external.write(to: log)
        XCTAssertThrowsError(try journal.add(track))
        journal.removeOwnedFile()
        XCTAssertEqual(try Data(contentsOf: log), external)
        try FileManager.default.removeItem(at: log)
        try journal.add(track)
        try external.write(to: log, options: .atomic)
        journal.removeOwnedFile()
        XCTAssertEqual(try Data(contentsOf: log), external)
        try external.write(to: final)
        XCTAssertThrowsError(try track.write(for: movie, replacingExisting: false))
        XCTAssertEqual(try Data(contentsOf: final), external)
    }

    func testAJournalIsReadBackAsOneTrack() throws {
        let movie = movie(), journal = AOMCursorJournal(movie: movie)
        XCTAssertNil(AOMCursorJournal.read(for: movie))
        for second in 0..<3 {
            let base = Double(second)
            try journal.add(AOMCursorTrack(points: (0..<60).map { AOMCursorPoint(time: base + Double($0) / 60, x: 0.5, y: 0.25, visible: true) },
                                           clicks: [AOMClickEvent(time: base, x: 0.1, y: 0.2, button: 0)],
                                           keystrokes: [AOMKeystrokeEvent(time: base, label: "⌘C")], activity: [], pointerInVideo: false))
        }
        let track = try XCTUnwrap(AOMCursorJournal.read(for: movie))
        XCTAssertEqual(track.points.count, 180)
        XCTAssertEqual(track.clicks?.map(\.time), [0, 1, 2])
        XCTAssertEqual(track.keystrokes?.count, 3)
        XCTAssertEqual(track.pointerInVideo, false)
    }

    func testConcurrentJournalWritersKeepEveryCompleteLine() throws {
        let movie = movie(), journal = AOMCursorJournal(movie: movie)
        let errors = AOMLocked<[String]>([])
        DispatchQueue.concurrentPerform(iterations: 32) { sample in
            do {
                try journal.add(AOMCursorTrack(points: [AOMCursorPoint(time: Double(sample), x: 0, y: 0)]))
            } catch { errors.withValue { $0.append(error.localizedDescription) } }
        }
        XCTAssertEqual(errors.value, [])
        // Concurrent callers need not acquire the handle in sample order.
        let written = try Data(contentsOf: AOMCursorJournal.url(for: movie))
        let tracks = try written.split(separator: UInt8(ascii: "\n")).map { try JSONDecoder().decode(AOMCursorTrack.self, from: $0) }
        XCTAssertEqual(tracks.count, 32)
        XCTAssertEqual(tracks.compactMap { $0.points.first?.time }.sorted(), (0..<32).map { Double($0) })
    }

    func testALineCutShortIsLeftOut() throws {
        let movie = movie(), journal = AOMCursorJournal(movie: movie)
        try journal.add(AOMCursorTrack(points: [AOMCursorPoint(time: 1, x: 0, y: 0)]))
        let file = try FileHandle(forWritingTo: AOMCursorJournal.url(for: movie))
        try file.seekToEnd()
        try file.write(contentsOf: Data(#"{"points":[{"time":2,"x"#.utf8))
        try file.close()
        XCTAssertEqual(AOMCursorJournal.read(for: movie)?.points.map(\.time), [1])
    }

    // MARK: The way into the movie

    private func picture(_ width: Int, _ height: Int, shade: Int32 = 90) throws -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
        let picture = try XCTUnwrap(buffer)
        CVPixelBufferLockBaseAddress(picture, [])
        memset(CVPixelBufferGetBaseAddress(picture), shade, CVPixelBufferGetDataSize(picture))
        CVPixelBufferUnlockBaseAddress(picture, [])
        return picture
    }

    /// 1,024 silent frames of stereo.
    private func sound(at time: CMTime) throws -> CMSampleBuffer {
        var description = AudioStreamBasicDescription(mSampleRate: 48_000, mFormatID: kAudioFormatLinearPCM,
                                                      mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked, mBytesPerPacket: 8,
                                                      mFramesPerPacket: 1, mBytesPerFrame: 8, mChannelsPerFrame: 2, mBitsPerChannel: 32, mReserved: 0)
        var format: CMAudioFormatDescription?, block: CMBlockBuffer?, sample: CMSampleBuffer?
        CMAudioFormatDescriptionCreate(allocator: nil, asbd: &description, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil,
                                       extensions: nil, formatDescriptionOut: &format)
        CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: 8_192, blockAllocator: nil, customBlockSource: nil,
                                           offsetToData: 0, dataLength: 8_192, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block)
        let data = try XCTUnwrap(block)
        CMBlockBufferFillDataBytes(with: 0, blockBuffer: data, offsetIntoDestination: 0, dataLength: 8_192)
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: data, formatDescription: try XCTUnwrap(format), sampleCount: 1_024,
                                                             presentationTimeStamp: time, packetDescriptions: nil, sampleBufferOut: &sample)
        return try XCTUnwrap(sample)
    }

    func testAPauseIsLeftOutOfTheMovie() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("aom-pipeline-\(UUID().uuidString).mp4")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 320, AVVideoHeightKey: 200])
        let audio = AVAssetWriterInput(mediaType: .audio, outputSettings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000,
                                                                           AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 128_000])
        video.expectsMediaDataInRealTime = true; audio.expectsMediaDataInRealTime = true
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 320, kCVPixelBufferHeightKey as String: 200])
        writer.add(video); writer.add(audio)
        XCTAssertTrue(writer.startWriting())
        let pipeline = RecordingPipeline(movie: .init(writer: writer, video: video, pictures: adaptor, sound: audio), camera: nil,
                                         size: CGSize(width: 320, height: 200)) { _ in }
        let display = NSObject()
        pipeline.expect(display, at: CGRect(x: 0, y: 0, width: 320, height: 200))
        XCTAssertNil(pipeline.time(), "no picture yet")
        pipeline.start(framesPerSecond: 30)
        func record(_ pieces: Int) async throws {
            for index in 0..<pieces {
                // A display that stands still gives one picture; the movie goes on.
                if index == 0 { pipeline.take(try picture(320, 200), from: display) }
                let piece = try sound(at: CMClockGetTime(CMClockGetHostTimeClock()))
                pipeline.soundQueue.async { pipeline.take(piece, fromMicrophone: false) }
                try await Task.sleep(nanoseconds: 21_000_000)
            }
        }
        try await record(30)
        let before = try XCTUnwrap(pipeline.time())
        pipeline.pause()
        XCTAssertEqual(pipeline.tickInterval, 1, "only check for writer failure")
        XCTAssertNil(pipeline.time())
        try await Task.sleep(nanoseconds: 700_000_000)
        pipeline.resume()
        XCTAssertEqual(pipeline.tickInterval, 1.0 / 30)
        try await record(20)
        let length = try XCTUnwrap(pipeline.time())
        XCTAssertGreaterThan(length, before)
        await pipeline.finish()
        XCTAssertNil(pipeline.tickInterval)
        XCTAssertTrue(pipeline.hasPictures)
        XCTAssertEqual(pipeline.thumbnail?.width, 320)
        video.markAsFinished(); audio.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed)
        let asset = AVURLAsset(url: url)
        let seconds = CMTimeGetSeconds(try await asset.load(.duration))
        XCTAssertEqual(seconds, length, accuracy: 0.3, "0.7 s of pause are not in it")
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let track = try XCTUnwrap(tracks.first)
        let reader = try AVAssetReader(asset: asset), output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        reader.add(output)
        XCTAssertTrue(reader.startReading())
        var pictures = 0
        while let sample = output.copyNextSampleBuffer() { pictures += CMSampleBufferGetNumSamples(sample) }
        XCTAssertGreaterThan(pictures, 10, "one picture of a still display, shown on")
        let sounds = try await asset.loadTracks(withMediaType: .audio)
        XCTAssertEqual(sounds.count, 1)
    }

    func testOneDisplayThatFillsTheMovieIsTheMovie() throws {
        let size = CGSize(width: 320, height: 200), one = NSObject(), two = NSObject()
        let full = CGRect(origin: .zero, size: size), a = ObjectIdentifier(one), b = ObjectIdentifier(two)
        let picture = try picture(320, 200)
        XCTAssertTrue(RecordingPipeline.whole(of: [a: picture], places: [a: full], size: size) === picture)
        XCTAssertNil(RecordingPipeline.whole(of: [a: try self.picture(322, 200)], places: [a: full], size: size), "another size is drawn")
        XCTAssertNil(RecordingPipeline.whole(of: [a: picture], places: [a: full.offsetBy(dx: 4, dy: 0)], size: size))
        XCTAssertNil(RecordingPipeline.whole(of: [a: picture, b: picture], places: [a: full, b: full], size: size))
    }
}
