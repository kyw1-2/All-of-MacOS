import AVFoundation
import Foundation

/// 7.22 (DeepSeek 7.21 report §3.1/§4.3): Screen Studio's "remove silences".
/// The recording's audio is read once as 16 kHz mono, measured in 10 ms
/// frames, and the quiet stretches become cuts in the Studio sequence — the
/// movie itself is never changed, and every cut can be undone.
///
/// Defaults are Screen Studio's "podcast" preset as found in its bundle
/// (`shortestSilenceMs` 400, `keptAroundSpeechMs` 300, `fadeMs` 10,
/// `pauseBelowSpeechDb` 30); the code is AOM's own.
public enum AOMSilenceCutter {
    public struct Options: Equatable {
        public var shortestSilence: Double = 0.4
        public var keptAroundSpeech: Double = 0.3
        /// Quieter than the speech level by this much counts as a pause.
        public var belowSpeechDb: Float = 30
        /// Never call anything louder than this silence, whatever the speech level.
        public var ceilingDb: Float = -30
        /// And always call anything quieter than this silence.
        public var floorDb: Float = -60

        public static let gentle = Options(shortestSilence: 0.8, keptAroundSpeech: 0.4, belowSpeechDb: 34)
        public static let standard = Options()
        public static let tight = Options(shortestSilence: 0.25, keptAroundSpeech: 0.18, belowSpeechDb: 26)
    }

    public static let frameSeconds = 0.01
    /// Fade at each cut so a cut never clicks.
    public static let fadeSeconds = 0.01

    // MARK: Pure

    /// The speech level: the 95th percentile of the frames above −70 dB.
    public static func speechLevel(_ levels: [Float]) -> Float? {
        let voiced = levels.filter { $0 > -70 }.sorted()
        guard voiced.count >= 10 else { return nil }
        return voiced[min(voiced.count - 1, Int(Double(voiced.count) * 0.95))]
    }

    /// Silent stretches in seconds, already shrunk by `keptAroundSpeech` on
    /// both sides (the start and end of the recording keep nothing extra).
    public static func silentRanges(levels: [Float], frame: Double = frameSeconds, options: Options = .standard) -> [ClosedRange<Double>] {
        guard let speech = speechLevel(levels) else { return [] }
        let threshold = min(options.ceilingDb, max(options.floorDb, speech - options.belowSpeechDb))
        var ranges: [ClosedRange<Double>] = []
        var runStart: Int?
        let total = Double(levels.count) * frame
        func close(_ end: Int) {
            guard let begin = runStart else { return }
            runStart = nil
            let start = Double(begin) * frame, finish = Double(end) * frame
            guard finish - start >= options.shortestSilence else { return }
            let keptStart = begin == 0 ? 0 : start + options.keptAroundSpeech
            let keptEnd = end >= levels.count ? total : finish - options.keptAroundSpeech
            if keptEnd - keptStart >= 0.05 { ranges.append(keptStart...keptEnd) }
        }
        for (index, level) in levels.enumerated() {
            if level < threshold { if runStart == nil { runStart = index } } else { close(index) }
        }
        close(levels.count)
        return ranges
    }

    /// `clips` without the `silences` (source seconds), in the same order.
    /// Pieces shorter than 50 ms are dropped.
    public static func removing(_ silences: [ClosedRange<Double>], from clips: [AOMStudioClip]) -> [AOMStudioClip] {
        let cuts = silences.sorted { $0.lowerBound < $1.lowerBound }
        var out: [AOMStudioClip] = []
        for clip in clips {
            var cursor = clip.start
            for cut in cuts where cut.upperBound > clip.start && cut.lowerBound < clip.end {
                if cut.lowerBound - cursor >= 0.05 { out.append(AOMStudioClip(start: cursor, end: min(clip.end, cut.lowerBound))) }
                cursor = max(cursor, cut.upperBound)
            }
            if clip.end - cursor >= 0.05 { out.append(AOMStudioClip(start: cursor, end: clip.end)) }
        }
        return out
    }

    /// Total seconds the cuts remove from `clips`.
    public static func removedSeconds(_ silences: [ClosedRange<Double>], from clips: [AOMStudioClip]) -> Double {
        clips.reduce(0) { $0 + $1.duration } - removing(silences, from: clips).reduce(0) { $0 + $1.duration }
    }

    /// Output times where one clip ends and the next begins.
    public static func boundaries(_ clips: [AOMStudioClip]) -> [Double] {
        var time = 0.0
        var out: [Double] = []
        for clip in clips.dropLast() { time += clip.duration; out.append(time) }
        return out
    }

    /// 9.3.1: the silent frames that stand for time no sample covers. A track
    /// that starts after the picture had all its pauses cut that much too early.
    static func missingFrames(before time: Double, read: Double) -> Int {
        guard time.isFinite, time - read >= 0.05 else { return 0 }
        return Int((min(time - read, 86_400) / frameSeconds).rounded())
    }

    // MARK: Reading the movie

    public enum Failure: LocalizedError {
        case noAudio, unreadable
        public var errorDescription: String? {
            switch self {
            case .noAudio: return "This recording has no sound to look for pauses in."
            case .unreadable: return "The recording's sound could not be read."
            }
        }
    }

    /// Reads the movie's sound as 16 kHz mono and returns its frame levels.
    public static func levels(of url: URL) async throws -> [Float] { try await levels(of: AVURLAsset(url: url)) }

    /// 9.3.1: every audio track, heard together. A recording whose two could
    /// not be mixed keeps the computer's sound and then the microphone's. Only
    /// the first was looked at, so whoever spoke while the computer was silent
    /// was cut out, or no pause was found at all.
    static func levels(of asset: AVAsset) async throws -> [Float] {
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        guard let first = tracks.first else { throw Failure.noAudio }
        let work = Task.detached(priority: .userInitiated) { () throws -> [Float] in
            let reader = try AVAssetReader(asset: asset)
            let settings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16_000, AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false,
                AVLinearPCMIsBigEndianKey: false,
            ]
            let output: AVAssetReaderOutput = tracks.count == 1
                ? AVAssetReaderTrackOutput(track: first, outputSettings: settings)
                : AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: settings)
            guard reader.canAdd(output) else { throw Failure.unreadable }
            reader.add(output)
            guard reader.startReading() else { throw Failure.unreadable }
            var levels: [Float] = []
            let frameLength = 160
            // 7.27: whole floats only (a length not divisible by 4 copied past
            // the buffer's end; an empty block force-unwrapped a nil address),
            // one reused buffer, and a running sum instead of a carry array.
            var scratch = [Float](repeating: 0, count: 4_096)
            var sum: Float = 0
            var counted = 0
            while let buffer = output.copyNextSampleBuffer() {
                try Task.checkCancellation()
                guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
                let count = CMBlockBufferGetDataLength(block) / MemoryLayout<Float>.size
                guard count > 0 else { continue }
                if scratch.count < count { scratch = [Float](repeating: 0, count: count) }
                let status = scratch.withUnsafeMutableBytes { raw -> OSStatus in
                    guard let base = raw.baseAddress else { return kCMBlockBufferBadLengthParameterErr }
                    return CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: count * MemoryLayout<Float>.size,
                                                      destination: base)
                }
                guard status == kCMBlockBufferNoErr else { throw Failure.unreadable }
                let missing = missingFrames(before: CMSampleBufferGetPresentationTimeStamp(buffer).seconds,
                                            read: Double(levels.count) * frameSeconds + Double(counted) / 16_000)
                levels.append(contentsOf: repeatElement(-120, count: missing))
                for index in 0..<count {
                    let sample = scratch[index]
                    sum += sample * sample
                    counted += 1
                    if counted == frameLength {
                        let rms = (sum / Float(frameLength)).squareRoot()
                        levels.append(rms > 1e-6 ? 20 * log10(rms) : -120)
                        sum = 0; counted = 0
                    }
                }
            }
            if counted > 0 {
                let rms = (sum / Float(counted)).squareRoot()
                levels.append(rms > 1e-6 ? 20 * log10(rms) : -120)
            }
            guard reader.status != .failed else { throw Failure.unreadable }
            return levels
        }
        return try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
    }
}
