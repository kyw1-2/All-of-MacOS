import Foundation
import CoreImage
import AVFoundation

/// Camera remains a separate movie so disabling/moving it never damages screen pixels.
///
/// 9.2: read in order. For each frame of a preview or an export a picture was
/// looked up in the movie by itself: from the last key frame on, at the
/// camera's full size, copied, and 60 times a second for a camera of 30.
public final class AOMStudioCameraFrames: @unchecked Sendable {
    public static func url(for source: URL) -> URL { source.appendingPathExtension("aom-camera.mp4") }

    private typealias Picture = (time: Double, image: CIImage)
    /// How far a picture may lie from the time it is asked for.
    private static let before = 0.1, after = 0.5
    /// Reading on for this long is quicker than starting anew.
    private static let readsOn = 2.0

    private let asset: AVURLAsset
    private let track: AVAssetTrack
    /// When the camera's first picture was taken. Its movie begins with the
    /// screen's, and AVAssetReader makes up a picture for the time before.
    private let first: Double
    private let lock = NSLock()
    private var reading: (reader: AVAssetReader, output: AVAssetReaderTrackOutput)?
    private var began = 0.0
    private var shown: Picture?
    private var next: Picture?

    public init?(source: URL) {
        let url = Self.url(for: source)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        asset = AVURLAsset(url: url)
        guard let video = asset.tracks(withMediaType: .video).first else { return nil }
        track = video
        first = video.segments.first { !$0.isEmpty }?.timeMapping.target.start.seconds ?? 0
    }

    deinit { reading?.reader.cancelReading() }

    /// The camera's picture at `time`: the last one until then.
    public func frame(at time: Double) -> CIImage? {
        lock.lock(); defer { lock.unlock() }
        guard time.isFinite else { return nil }
        let goesBack = shown.map { time < $0.time } ?? (time < began)
        if reading == nil || goesBack || time > (next?.time ?? .infinity) + Self.readsOn { start(at: time) }
        while let picture = next, picture.time <= time {
            shown = picture
            next = read()
        }
        if let shown { return time - shown.time <= Self.after ? shown.image : nil }
        guard let next, next.time - time <= Self.before else { return nil }
        return next.image
    }

    private func start(at time: Double) {
        reading?.reader.cancelReading()
        reading = nil; shown = nil; next = nil; began = time
        guard let reader = try? AVAssetReader(asset: asset) else { return }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { return }
        reader.add(output)
        reader.timeRange = CMTimeRange(start: CMTime(seconds: max(first, time - Self.before), preferredTimescale: 600), duration: .positiveInfinity)
        guard reader.startReading() else { return }
        reading = (reader, output)
        next = read()
    }

    private func read() -> Picture? {
        while let sample = reading?.output.copyNextSampleBuffer() {
            guard let pixels = CMSampleBufferGetImageBuffer(sample) else { continue }
            return (CMSampleBufferGetPresentationTimeStamp(sample).seconds, CIImage(cvPixelBuffer: pixels))
        }
        return nil
    }
}
