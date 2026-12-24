import AppKit
import AVFoundation
import XCTest
@testable import AllOfMacOS
@testable import AOMCore

/// 9.3.1: what the full read of the app's core (its second part) put right.
final class AOM931Read06Tests: XCTestCase {
    // MARK: Pauses in a recording

    /// One second in AAC: a tone, or nothing with `loudness` 0.
    private func sound(loudness: Float, in folder: URL) throws -> URL {
        let url = folder.appendingPathComponent("\(loudness).m4a")
        let file = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 1])
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 48_000))
        buffer.frameLength = 48_000
        let samples = try XCTUnwrap(buffer.floatChannelData)[0]
        for frame in 0..<48_000 { samples[frame] = Float(sin(2 * .pi * 440 * Double(frame) / 48_000)) * loudness }
        try file.write(from: buffer)
        return url
    }

    func testTheSecondTrackOfARecordingIsHeardToo() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("AOM931Read06-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let composition = AVMutableComposition(), second = CMTimeRange(start: .zero, duration: CMTime(value: 1, timescale: 1))
        // The computer's sound, silent, then the microphone's.
        for loudness: Float in [0, 0.3] {
            let asset = AVURLAsset(url: try sound(loudness: loudness, in: folder))
            let original = try await asset.loadTracks(withMediaType: .audio).first
            let track = try XCTUnwrap(composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid))
            try track.insertTimeRange(second, of: try XCTUnwrap(original), at: .zero)
            withExtendedLifetime(asset) {}
        }
        let levels = try await AOMSilenceCutter.levels(of: composition)
        XCTAssertEqual(Double(levels.count), 100, accuracy: 5)
        XCTAssertGreaterThan(levels[levels.count / 2], -30, "somebody speaks")
    }

    func testTimeWithoutSoundIsSilence() {
        XCTAssertEqual(AOMSilenceCutter.missingFrames(before: 0.5, read: 0), 50, "the sound starts after the picture")
        XCTAssertEqual(AOMSilenceCutter.missingFrames(before: 1.02, read: 1), 0, "rounding is no gap")
        XCTAssertEqual(AOMSilenceCutter.missingFrames(before: 0.9, read: 1), 0)
        XCTAssertEqual(AOMSilenceCutter.missingFrames(before: .nan, read: 0), 0)
    }
}
