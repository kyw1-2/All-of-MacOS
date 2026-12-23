import AppKit
import AVFoundation
import CoreImage
import XCTest
@testable import AOMCore

/// 9.2 (re-review 01-6, 02-9, 02-10): what a recording's preview and export
/// drew and encoded over again.
final class AOM92StudioTests: XCTestCase {
    private let context = CIContext(options: [.cacheIntermediates: false])

    private func color(_ image: CIImage, at point: CGPoint) -> [Int] {
        var pixel = [UInt8](repeating: 0, count: 4)
        context.render(image, toBitmap: &pixel, rowBytes: 4, bounds: CGRect(origin: point, size: CGSize(width: 1, height: 1)),
                       format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        return pixel.map(Int.init)
    }

    func testTheBackdropIsDrawnOnceAndLooksTheSame() throws {
        AOMStudioRenderer.forgetPlates()
        defer { AOMStudioRenderer.forgetPlates() }
        let video = CIImage(color: CIColor(red: 1, green: 0, blue: 0)).cropped(to: CGRect(x: 0, y: 0, width: 320, height: 180))
        var background = AOMVideoBackground(kind: .solid, color: AOMRGBAColor(red: 0.2, green: 0.4, blue: 0.6), padding: 0.1)
        let size = CGSize(width: 640, height: 360)
        let first = AOMStudioRenderer.onCanvas(video, size: size, background: background)
        XCTAssertEqual(AOMStudioRenderer.plates.value.count, 1)
        let plate = try XCTUnwrap(AOMStudioRenderer.plates.value.first).image
        let second = AOMStudioRenderer.onCanvas(video, size: size, background: background)
        XCTAssertTrue(try XCTUnwrap(AOMStudioRenderer.plates.value.first).image === plate, "the next frame takes the same picture")
        for image in [first, second] {
            XCTAssertEqual(image.extent, CGRect(origin: .zero, size: size))
            let corner = color(image, at: CGPoint(x: 1, y: 358)), middle = color(image, at: CGPoint(x: 320, y: 180))
            for (value, wanted) in zip(corner, [51, 102, 153, 255]) { XCTAssertEqual(Double(value), Double(wanted), accuracy: 3) }
            for (value, wanted) in zip(middle, [255, 0, 0, 255]) { XCTAssertEqual(Double(value), Double(wanted), accuracy: 3) }
        }
        background.shadow = 0
        _ = AOMStudioRenderer.onCanvas(video, size: size, background: background)
        XCTAssertEqual(AOMStudioRenderer.plates.value.count, 1, "a plain colour needs no picture")
        AOMStudioRenderer.forgetPlates()
        XCTAssertTrue(AOMStudioRenderer.plates.value.isEmpty)
    }

    // MARK: Mixing the sound

    private func makeFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("AOM92Studio-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    /// One second of a tone in AAC.
    private func tone(_ frequency: Double, in folder: URL) throws -> URL {
        let url = folder.appendingPathComponent("\(Int(frequency)).m4a")
        let file = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 1])
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 48_000))
        buffer.frameLength = 48_000
        let samples = try XCTUnwrap(buffer.floatChannelData)[0]
        for frame in 0..<48_000 { samples[frame] = Float(sin(2 * .pi * frequency * Double(frame) / 48_000)) * 0.3 }
        try file.write(from: buffer)
        return url
    }

    /// Ten frames, each a different grey.
    private func picture(in folder: URL) async throws -> URL {
        let url = folder.appendingPathComponent("picture.mp4")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 128, AVVideoHeightKey: 72])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 128, kCVPixelBufferHeightKey as String: 72])
        writer.add(input)
        XCTAssertTrue(writer.startWriting(), "\(String(describing: writer.error))")
        writer.startSession(atSourceTime: .zero)
        let pool = try XCTUnwrap(adaptor.pixelBufferPool)
        for frame in 0..<10 {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
            let pixels = try XCTUnwrap(buffer)
            CVPixelBufferLockBaseAddress(pixels, [])
            memset(CVPixelBufferGetBaseAddress(pixels), Int32(frame * 20), CVPixelBufferGetDataSize(pixels))
            CVPixelBufferUnlockBaseAddress(pixels, [])
            XCTAssertTrue(adaptor.append(pixels, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 10)))
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: 10, timescale: 10))
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed, "\(String(describing: writer.error))")
        return url
    }

    /// The compressed bytes of the video, sample by sample.
    private func samples(of url: URL) async throws -> [Data] {
        let asset = AVURLAsset(url: url)
        let track = try await asset.loadTracks(withMediaType: .video).first
        let reader = try AVAssetReader(asset: asset), output = AVAssetReaderTrackOutput(track: try XCTUnwrap(track), outputSettings: nil)
        reader.add(output)
        XCTAssertTrue(reader.startReading())
        var samples: [Data] = []
        while let sample = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(sample) else { continue }
            var data = Data(count: CMBlockBufferGetDataLength(block))
            data.withUnsafeMutableBytes { _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!) }
            samples.append(data)
        }
        return samples
    }

    func testMixingTheSoundCopiesThePicture() async throws {
        let folder = try makeFolder()
        let composition = AVMutableComposition(), second = CMTimeRange(start: .zero, duration: CMTime(value: 1, timescale: 1))
        for (url, type) in [(try await picture(in: folder), AVMediaType.video), (try tone(440, in: folder), .audio), (try tone(880, in: folder), .audio)] {
            // A track doesn't keep its movie; without it nothing is inserted.
            let asset = AVURLAsset(url: url), original = try await asset.loadTracks(withMediaType: type).first
            let track = try XCTUnwrap(composition.addMutableTrack(withMediaType: type, preferredTrackID: kCMPersistentTrackID_Invalid))
            try track.insertTimeRange(second, of: try XCTUnwrap(original), at: .zero)
            withExtendedLifetime(asset) {}
        }
        let recording = folder.appendingPathComponent("recording.mp4")
        let exporter = try XCTUnwrap(AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough))
        exporter.outputURL = recording; exporter.outputFileType = .mp4
        await exporter.export()
        XCTAssertEqual(exporter.status, .completed, "\(String(describing: exporter.error))")
        let before = try await samples(of: recording)
        XCTAssertEqual(before.count, 10)

        try await RecordingExportService.mixRecordedAudio(in: recording)
        let after = AVURLAsset(url: recording)
        let sounds = try await after.loadTracks(withMediaType: .audio), length = try await after.load(.duration)
        XCTAssertEqual(sounds.count, 1)
        XCTAssertEqual(length.seconds, 1, accuracy: 0.1)
        let kept = try await samples(of: recording)
        XCTAssertEqual(kept, before, "the same compressed frames, not new ones")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasPrefix(".mixed") }, [])
    }
}
