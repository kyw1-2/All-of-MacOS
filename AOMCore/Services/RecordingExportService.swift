import AppKit
import AVFoundation
import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Non-destructive, local video export. Never writes to or deletes the source MP4.
public enum RecordingExportService {
    public enum ExportError: LocalizedError {
        case invalidRange
        case unsupportedFile
        case failed(String)

        public var errorDescription: String? {
            switch self {
            case .invalidRange: "Choose an end time after the start time, inside the recording."
            case .unsupportedFile: "A readable MP4 recording is required."
            case .failed(let message): "Could not export recording: \(message)"
            }
        }
    }

    /// The original is never selected for output; collision suffixes preserve
    /// previous edits even if two exports occur within the same second.
    public static func outputURL(for source: URL, suffix: String, extension ext: String) -> URL {
        let stem = source.deletingPathExtension().lastPathComponent + " " + suffix
        let folder = source.deletingLastPathComponent()
        return AOMPathPolicy.uniqueURL(folder.appendingPathComponent(stem).appendingPathExtension(ext)) { candidate in
            if candidate == source { return true }
            let files = ext.lowercased() == "mp4" ? [candidate, AOMStudioSourceLink.url(for: candidate),
                AOMStudioCameraFrames.url(for: candidate), AOMCursorTrack.sidecarURL(for: candidate), AOMCursorJournal.url(for: candidate)] : [candidate]
            return files.contains { FileManager.default.fileExists(atPath: $0.path) || AOMPathPolicy.isSymlink($0) }
        }
    }

    /// 9.6.2: where a movie is written until it is whole. Only this file is
    /// thrown away after a failure, never one that got the name meanwhile.
    static func staged(beside url: URL) -> URL {
        url.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString.prefix(8)).partial.mp4")
    }

    /// Gives the finished movie the first name that is free.
    static func publish(_ staged: URL, for source: URL, suffix: String) throws -> URL {
        for _ in 0..<20 {
            let url = outputURL(for: source, suffix: suffix, extension: "mp4")
            do { try AOMFileSlot.nameNew(staged.path, url.path) } catch let error as POSIXError where error.code == .EEXIST { continue }
            return url
        }
        throw CocoaError(.fileWriteFileExists)
    }

    public static func validatedRange(start: Double, end: Double, duration: Double) throws -> CMTimeRange {
        guard start.isFinite, end.isFinite, duration.isFinite,
              start >= 0, end > start, duration > 0,
              end <= duration + 0.05 else { throw ExportError.invalidRange }
        let safeEnd = min(duration, end)
        guard start < safeEnd else { throw ExportError.invalidRange }
        return CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 600),
                           end: CMTime(seconds: safeEnd, preferredTimescale: 600))
    }

    public static func duration(for source: URL) async throws -> Double {
        guard source.isFileURL, source.pathExtension.lowercased() == "mp4",
              FileManager.default.isReadableFile(atPath: source.path) else { throw ExportError.unsupportedFile }
        let asset = AVURLAsset(url: source)
        let length = try await asset.load(.duration)
        let seconds = CMTimeGetSeconds(length)
        guard seconds.isFinite, seconds > 0 else { throw ExportError.unsupportedFile }
        return seconds
    }

    /// Optional post-production rendering. Unlike passthrough trimming, this
    /// creates a fresh timeline, allows audio removal, and re-encodes using an
    /// explicit quality preset. The original file is never changed.
    public enum StudioQuality: String, CaseIterable, Identifiable {
        case high, compact
        public var displayName: String { self == .high ? "High Quality" : "Compact" }
        public var preset: String {
            self == .high ? AVAssetExportPresetHighestQuality : AVAssetExportPresetMediumQuality
        }
    }

    public static func render(source: URL, start: Double, end: Double,
                       muteAudio: Bool, quality: StudioQuality,
                       studio: AOMStudioSettings = AOMStudioSettings(),
                       outputSuffix: String = "Edited",
                       clips: [AOMStudioClip]? = nil) async throws -> URL {
        try Task.checkCancellation()
        let total = try await duration(for: source)
        let selected = clips ?? [AOMStudioClip(start: start, end: end)]
        guard !selected.isEmpty, selected.count <= 1000 else { throw ExportError.invalidRange }
        let ranges = try selected.map { try validatedRange(start: $0.start, end: $0.end, duration: total) }
        let asset = AVURLAsset(url: source)
        guard let sourceVideo = try await asset.loadTracks(withMediaType: .video).first else {
            throw ExportError.unsupportedFile
        }
        // A track doesn't keep the movie it is in.
        defer { withExtendedLifetime(asset) {} }
        let composition = AVMutableComposition()
        guard let video = composition.addMutableTrack(withMediaType: .video,
                         preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw ExportError.failed("Could not create the video timeline.")
        }
        var outputTime = CMTime.zero
        for range in ranges {
            try video.insertTimeRange(range, of: sourceVideo, at: outputTime)
            outputTime = CMTimeAdd(outputTime, range.duration)
        }
        video.preferredTransform = try await sourceVideo.load(.preferredTransform)

        // 7.22: a 10 ms fade out and in at every cut (silence cuts), so a cut never clicks.
        var fades: [AVMutableAudioMixInputParameters] = []
        if !muteAudio {
            let audioTracks = try await asset.loadTracks(withMediaType: .audio)
            for sourceAudio in audioTracks {
                guard let audio = composition.addMutableTrack(withMediaType: .audio,
                                  preferredTrackID: kCMPersistentTrackID_Invalid) else {
                    throw ExportError.failed("Could not create the audio timeline.")
                }
                if selected.count > 1 {
                    let parameter = AVMutableAudioMixInputParameters(track: audio)
                    let fade = CMTime(seconds: AOMSilenceCutter.fadeSeconds, preferredTimescale: 48_000)
                    for boundary in AOMSilenceCutter.boundaries(selected) {
                        let at = CMTime(seconds: boundary, preferredTimescale: 48_000)
                        parameter.setVolumeRamp(fromStartVolume: 1, toEndVolume: 0,
                                                timeRange: CMTimeRange(start: CMTimeSubtract(at, fade), duration: fade))
                        parameter.setVolumeRamp(fromStartVolume: 0, toEndVolume: 1, timeRange: CMTimeRange(start: at, duration: fade))
                    }
                    fades.append(parameter)
                }
                var outputTime = CMTime.zero
                let available = try await sourceAudio.load(.timeRange)
                for range in ranges {
                    let intersection = CMTimeRangeGetIntersection(range, otherRange: available)
                    if intersection.duration > .zero {
                        try audio.insertTimeRange(intersection, of: sourceAudio, at: CMTimeAdd(outputTime, CMTimeSubtract(intersection.start, range.start)))
                    }
                    outputTime = CMTimeAdd(outputTime, range.duration)
                }
            }
        }
        guard let exporter = AVAssetExportSession(asset: composition,
                                                  presetName: quality.preset) else {
            throw ExportError.failed("A compatible video encoder is unavailable.")
        }
        let staged = staged(beside: source)
        guard exporter.supportedFileTypes.contains(.mp4) else {
            // 7.3.1: say which choice works (the two Studio qualities).
            let other: StudioQuality = quality == .high ? .compact : .high
            throw ExportError.failed("\(quality.displayName) can't be saved as MP4 for this recording. Choose \(other.displayName) and export again.")
        }
        exporter.outputURL = staged
        exporter.outputFileType = .mp4
        exporter.shouldOptimizeForNetworkUse = true
        if !fades.isEmpty {
            let mix = AVMutableAudioMix()
            mix.inputParameters = fades
            exporter.audioMix = mix
        }
        defer { AOMStudioRenderer.forgetPlates() }
        let camera = studio.showCamera ? AOMStudioCameraFrames(source: source) : nil
        // 9.2: a plain trim has nothing to draw, so its frames go straight to
        // the encoder, as a GIF's do.
        if studio.isActive || camera != nil {
            let effect = studio
            let naturalSize = try await sourceVideo.load(.naturalSize)
            let transform = try await sourceVideo.load(.preferredTransform)
            let transformed = CGRect(origin: .zero, size: naturalSize).applying(transform).size
            let sourceSize = CGSize(width: abs(transformed.width), height: abs(transformed.height))
            let filters = AVMutableVideoComposition(asset: composition, applyingCIFiltersWithHandler: { request in
                let outputTime = CMTimeGetSeconds(request.compositionTime)
                let sourceTime = AOMStudioClip.sourceTime(at: outputTime, clips: selected) ?? selected.last!.end
                let result = AOMStudioRenderer.frame(request.sourceImage, time: sourceTime, settings: effect,
                    cameraImage: camera?.frame(at: sourceTime))
                request.finish(with: result, context: nil)
            })
            filters.renderSize = studio.outputSize(source: sourceSize)
            exporter.videoComposition = filters
        }
        do {
            try await complete(exporter)
            guard (try? staged.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) ?? 0 > 0 else {
                throw ExportError.failed("The rendered MP4 was empty.")
            }
            try Task.checkCancellation()
            let url = try publish(staged, for: source, suffix: outputSuffix)
            // Without it the movie opens by itself instead of with its source.
            try? AOMStudioSourceLink.write(presentation: url, source: source)
            return url
        } catch {
            try? FileManager.default.removeItem(at: staged)
            throw error
        }
    }

    /// Mix separately captured microphone/system tracks into one universally
    /// playable AAC track. Replace only after the full export has completed.
    ///
    /// 9.2: the picture is copied as it was recorded. Mixing the sound encoded
    /// the whole video a second time, which took as long as an export and cost
    /// a generation of quality.
    public static func mixRecordedAudio(in source: URL) async throws {
        try Task.checkCancellation()
        let originalSlot = AOMFileSlot(source)
        let asset = AVURLAsset(url: source)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        guard tracks.count > 1 else { return }
        let duration = try await asset.load(.duration)
        let range = CMTimeRange(start: .zero, duration: duration)
        let mixed = source.deletingLastPathComponent().appendingPathComponent(".mixed-\(UUID().uuidString)")
        let sound = mixed.appendingPathExtension("m4a"), movie = mixed.appendingPathExtension("mp4")
        defer { for file in [sound, movie] { try? FileManager.default.removeItem(at: file) } }

        let composition = AVMutableComposition()
        var parameters: [AVMutableAudioMixInputParameters] = []
        for original in tracks {
            guard let track = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
                throw ExportError.failed("Could not create the mixed audio track.")
            }
            // A sound source may begin a little after the first screen frame.
            let available = try await original.load(.timeRange)
            let segment = CMTimeRangeGetIntersection(range, otherRange: available)
            if segment.duration > .zero { try track.insertTimeRange(segment, of: original, at: segment.start) }
            let parameter = AVMutableAudioMixInputParameters(track: track)
            parameter.setVolume(0.75, at: .zero)
            parameters.append(parameter)
        }
        let mix = AVMutableAudioMix()
        mix.inputParameters = parameters
        guard let mixer = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetAppleM4A) else {
            throw ExportError.failed("Audio mixing is unavailable.")
        }
        mixer.outputURL = sound; mixer.outputFileType = .m4a
        mixer.audioMix = mix
        try await complete(mixer)

        let joined = AVMutableComposition()
        for original in try await asset.loadTracks(withMediaType: .video) {
            guard let track = joined.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
                throw ExportError.failed("Could not create the video track.")
            }
            try track.insertTimeRange(range, of: original, at: .zero)
            track.preferredTransform = try await original.load(.preferredTransform)
        }
        let mixedAsset = AVURLAsset(url: sound)
        // A track doesn't keep the movie it is in.
        defer { withExtendedLifetime((asset, mixedAsset)) {} }
        guard let voice = try await mixedAsset.loadTracks(withMediaType: .audio).first,
              let track = joined.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw ExportError.failed("Could not create the mixed audio track.")
        }
        let length = CMTimeMinimum(duration, try await mixedAsset.load(.duration))
        try track.insertTimeRange(CMTimeRange(start: .zero, duration: length), of: voice, at: .zero)
        guard let writer = AVAssetExportSession(asset: joined, presetName: AVAssetExportPresetPassthrough) else {
            throw ExportError.failed("Audio mixing is unavailable.")
        }
        writer.outputURL = movie; writer.outputFileType = .mp4
        try await complete(writer)
        try Task.checkCancellation()
        guard originalSlot.stamp != nil, AOMFileSlot(source) == originalSlot else {
            throw AOMFileSlot.Failure.changed(source.lastPathComponent)
        }
        try originalSlot.publish(movie)
    }

    /// Fragmented MP4 files keep completed fragments usable after a stream or
    /// process interruption. Export a new movie; retain the original fragments.
    public static func recoverInterrupted(source: URL) async throws -> URL {
        try Task.checkCancellation()
        let asset = AVURLAsset(url: source)
        let length = try await asset.load(.duration)
        guard CMTimeGetSeconds(length).isFinite, length > .zero,
              !(try await asset.loadTracks(withMediaType: .video)).isEmpty else {
            throw ExportError.failed("No complete movie fragment was saved.")
        }
        guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) else {
            throw ExportError.failed("These fragments cannot be recovered.")
        }
        let staged = staged(beside: source)
        exporter.outputURL = staged; exporter.outputFileType = .mp4
        let target: URL
        do {
            try await complete(exporter)
            target = try publish(staged, for: source, suffix: "Recovered")
        } catch {
            try? FileManager.default.removeItem(at: staged)
            throw error
        }
        // 9.3.1: the film is back by here. Sound that couldn't be mixed (both
        // tracks stay in it), or a pointer or camera file that couldn't be
        // copied, had it deleted again and the recovery called impossible.
        do { try await mixRecordedAudio(in: target) }
        catch let changed as AOMFileSlot.Failure { throw changed }
        catch { /* The two original audio tracks are still playable. */ }
        if let track = AOMCursorTrack.read(for: source) ?? AOMCursorJournal.read(for: source) { try? track.write(for: target, replacingExisting: false) }
        let camera = AOMStudioCameraFrames.url(for: source)
        if FileManager.default.fileExists(atPath: camera.path) {
            try? FileManager.default.copyItem(at: camera, to: AOMStudioCameraFrames.url(for: target))
        }
        return target
    }

    private static func complete(_ exporter: AVAssetExportSession) async throws {
        try Task.checkCancellation()
        // Wait for AVFoundation to release its output before the caller's
        // cleanup runs. Cancellation alone does not end an ongoing export.
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                exporter.exportAsynchronously { continuation.resume() }
                // Cancellation may have arrived just before registration.
                if Task.isCancelled { exporter.cancelExport() }
            }
        } onCancel: { exporter.cancelExport() }
        try Task.checkCancellation()
        guard exporter.status == .completed else {
            throw exporter.error ?? ExportError.failed("The export did not complete.")
        }
    }

    /// Export the requested span as a GIF, capped at 120 seconds / 30 fps to keep
    /// memory and output file sizes bounded. Work runs off the main event loop.
    /// `maxDimension` bounds the longest frame edge (320…1600 px); `loops`
    /// false plays the animation once (3.3.3 GIF options).
    public static func gif(source: URL, start: Double, end: Double, fps: Int = 8,
                    studio: AOMStudioSettings = AOMStudioSettings(), clips: [AOMStudioClip]? = nil,
                    maxDimension: Int = 960, loops: Bool = true) async throws -> URL {
        let total = try await duration(for: source)
        let range = try validatedRange(start: start, end: end, duration: total)
        let safeEnd = CMTimeGetSeconds(range.end)
        let selected = clips ?? [AOMStudioClip(start: start, end: safeEnd)]
        guard !selected.isEmpty, selected.count <= 1000, selected.allSatisfy({ $0.isValid(duration: total) }) else { throw ExportError.invalidRange }
        guard selected.reduce(0, { $0 + $1.duration }) <= 120.5, (1...30).contains(fps) else {
            throw ExportError.failed("GIFs support up to 120 seconds at 1–30 fps.")
        }
        try Task.checkCancellation()
        let side = CGFloat(min(1600, max(320, maxDimension)))
        let worker = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            return try await generateGIF(source: source, clips: selected, fps: fps, studio: studio,
                                         maximumSize: CGSize(width: side, height: side), loops: loops)
        }
        return try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            worker.cancel()
        }
    }

    private static func generateGIF(source: URL, clips: [AOMStudioClip], fps: Int,
                                    studio: AOMStudioSettings, maximumSize: CGSize = CGSize(width: 960, height: 960),
                                    loops: Bool = true) async throws -> URL {
        // 9.3.1: as after a movie; a GIF made without the editor kept them.
        defer { AOMStudioRenderer.forgetPlates() }
        let target = outputURL(for: source, suffix: "Animated", extension: "gif")
        let temporary = target.deletingLastPathComponent()
            .appendingPathComponent(".\(UUID().uuidString).gif")
        defer { try? FileManager.default.removeItem(at: temporary) }
        let asset = AVURLAsset(url: source)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = maximumSize
        let camera = studio.showCamera ? AOMStudioCameraFrames(source: source) : nil
        if studio.isActive || camera != nil {
            let filters = AVMutableVideoComposition(asset: asset, applyingCIFiltersWithHandler: { request in
                let result = AOMStudioRenderer.frame(request.sourceImage,
                    time: CMTimeGetSeconds(request.compositionTime), settings: studio, cameraImage: camera?.frame(at: CMTimeGetSeconds(request.compositionTime)))
                request.finish(with: result, context: nil)
            })
            filters.renderSize = studio.outputSize(source: filters.renderSize)
            generator.videoComposition = filters
        }
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.5 / Double(fps), preferredTimescale: 600)
        let length = clips.reduce(0) { $0 + $1.duration }
        let frames = max(1, Int((length * Double(fps)).rounded(.up)))
        let times = (0..<frames).map { index -> CMTime in
            let sample = AOMStudioClip.sourceTime(at: min(length - 0.001, Double(index) / Double(fps)), clips: clips) ?? clips[0].start
            return CMTime(seconds: max(0, sample), preferredTimescale: 600)
        }
        let writer = try AOMGIFWriter(url: temporary, loops: loops)
        for first in stride(from: 0, to: frames, by: framesAtOnce) {
            try Task.checkCancellation()
            let last = min(frames, first + framesAtOnce)
            let read = try await pictures(at: Array(times[first..<last]), from: generator)
            for index in first..<last {
                try Task.checkCancellation()
                guard let picture = read[key(times[index])] else { throw ExportError.failed("A picture of the recording could not be read.") }
                try autoreleasepool { try writer.add(picture, hundredths: AOMGIFWriter.hundredths(of: index, fps: fps)) }
            }
        }
        try writer.finish()
        try Task.checkCancellation()
        try FileManager.default.moveItem(at: temporary, to: target)
        return target
    }

    /// 9.3.1: the pictures of a GIF are asked for sixteen at a time, in their
    /// order, which AVFoundation reads in one go. One by one, each went back to
    /// the last whole picture of the movie and was unpacked from there.
    private static let framesAtOnce = 16

    private static func key(_ time: CMTime) -> Int { Int((CMTimeGetSeconds(time) * 600).rounded()) }

    private static func pictures(at times: [CMTime], from generator: AVAssetImageGenerator) async throws -> [Int: CGImage] {
        // A range that is in the cut twice asks for the same picture twice.
        var seen = Set<Int>()
        let wanted = times.filter { seen.insert(key($0)).inserted }.sorted { CMTimeCompare($0, $1) < 0 }
        let state = AOMLocked<(found: [Int: CGImage], left: Int, failure: Error?)>(([:], wanted.count, nil))
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<[Int: CGImage], Error>) in
            generator.generateCGImagesAsynchronously(forTimes: wanted.map { NSValue(time: $0) }) { requested, image, _, _, error in
                let done = state.withValue { state -> (found: [Int: CGImage], failure: Error?)? in
                    if let image { state.found[key(requested)] = image }
                    else if state.failure == nil { state.failure = error ?? ExportError.failed("A picture of the recording could not be read.") }
                    state.left -= 1
                    if state.left > 0 { return nil }
                    return (found: state.found, failure: state.failure)
                }
                guard let done else { return }
                if let failure = done.failure { continuation.resume(throwing: failure) } else { continuation.resume(returning: done.found) }
            }
        }
    }
}

/// 9.3.1: an animated GIF written picture by picture. ImageIO holds each
/// picture of one, unpacked, until the file is finished: a minute at ten a
/// second is 600 of them, more than a gigabyte. Here ImageIO encodes one at a
/// time, and its colours and pixels go into the file at once.
package final class AOMGIFWriter {
    private var file: FileHandle?
    private let loops: Bool
    private var hasBegun = false

    package init(url: URL, loops: Bool) throws {
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        file = try FileHandle(forWritingTo: url)
        self.loops = loops
    }

    deinit { try? file?.close() }

    package func add(_ picture: CGImage, hundredths: Int) throws {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.gif.identifier as CFString, 1, nil) else {
            throw RecordingExportService.ExportError.failed("Could not initialize the GIF encoder.")
        }
        CGImageDestinationAddImage(destination, picture, nil)
        guard CGImageDestinationFinalize(destination), let frame = Self.frame(of: data as Data, hundredths: hundredths) else {
            throw RecordingExportService.ExportError.failed("Failed to finalize GIF frames.")
        }
        if !hasBegun {
            hasBegun = true
            try file?.write(contentsOf: Self.head(size: frame.size, loops: loops))
        }
        try file?.write(contentsOf: frame.data)
    }

    package func finish() throws {
        try file?.write(contentsOf: Data([0x3B]))
        try file?.close()
        file = nil
    }

    /// Pure: how long picture `index` stays, in the hundredths of a second a
    /// GIF counts in. Thirty a second are 3, 4 and 3 of them in turn: with 3
    /// for each, a GIF ran a tenth faster than its recording.
    package static func hundredths(of index: Int, fps: Int) -> Int {
        func end(_ count: Int) -> Int { Int((Double(count) * 100 / Double(max(1, fps))).rounded()) }
        return end(index + 1) - end(index)
    }

    /// Pure: the start of the file. Without the loop block it plays once.
    static func head(size: (width: Int, height: Int), loops: Bool) -> Data {
        var head = Data("GIF89a".utf8) + low(size.width) + low(size.height) + Data([0x70, 0, 0])
        if loops { head += Data([0x21, 0xFF, 0x0B]) + Data("NETSCAPE2.0".utf8) + Data([3, 1, 0, 0, 0]) }
        return head
    }

    /// Pure: the one picture of `gif` as a picture of a longer one, with the
    /// file's colours as its own. Nil when the bytes are no whole GIF.
    static func frame(of gif: Data, hundredths: Int) -> (size: (width: Int, height: Int), data: Data)? {
        let bytes = [UInt8](gif)
        guard bytes.count > 13, bytes.starts(with: Array("GIF8".utf8)) else { return nil }
        let size = (width: Int(bytes[6]) | Int(bytes[7]) << 8, height: Int(bytes[8]) | Int(bytes[9]) << 8)
        /// The table of 2, 4 … 256 colours that a packed byte announces.
        func colors(_ packed: UInt8, at start: Int) -> ArraySlice<UInt8>? {
            let length = 3 << (Int(packed & 7) + 1)
            return start + length <= bytes.count ? bytes[start..<(start + length)] : nil
        }
        /// The place after a run of data blocks, which ends with an empty one.
        func afterBlocks(from start: Int) -> Int? {
            var at = start
            while at < bytes.count {
                if bytes[at] == 0 { return at + 1 }
                at += Int(bytes[at]) + 1
            }
            return nil
        }
        var at = 13, table: ArraySlice<UInt8>?, packed = bytes[10], clear: UInt8?
        if packed & 0x80 != 0 {
            guard let shared = colors(packed, at: at) else { return nil }
            table = shared
            at = shared.endIndex
        }
        while at + 10 < bytes.count {
            if bytes[at] == 0x21 {
                // Of the extensions only the see-through colour matters.
                if bytes[at + 1] == 0xF9, bytes[at + 3] & 1 != 0 { clear = bytes[at + 6] }
                guard let next = afterBlocks(from: at + 2) else { return nil }
                at = next
            } else if bytes[at] == 0x2C {
                var descriptor = Array(bytes[at..<(at + 10)]), pixels = at + 10
                if descriptor[9] & 0x80 != 0 {
                    guard let own = colors(descriptor[9], at: pixels) else { return nil }
                    table = own; packed = descriptor[9]; pixels = own.endIndex
                }
                guard let table, let end = afterBlocks(from: pixels + 1) else { return nil }
                descriptor[9] = 0x80 | (descriptor[9] & 0x40) | (packed & 7)
                // A see-through picture clears what was there before it.
                let control = Data([0x21, 0xF9, 4, clear == nil ? 0x04 : 0x09]) + low(hundredths) + Data([clear ?? 0, 0])
                return (size, control + Data(descriptor) + Data(table) + Data(bytes[pixels..<end]))
            } else {
                return nil
            }
        }
        return nil
    }

    private static func low(_ value: Int) -> Data { Data([UInt8(value & 0xFF), UInt8(value >> 8 & 0xFF)]) }
}
