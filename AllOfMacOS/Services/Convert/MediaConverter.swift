import AOMCore
import AVFoundation
import Darwin
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// 7.29 (DeepSeek R1, Permute): change a video, audio or image file into
/// another format, next to the original, which is never touched. AOM had
/// only "Compress Media or PDF" (HEVC 1080p, smaller copies).
///
/// Presets are the ones macOS can encode here: AVFoundation for movies and
/// sound (MP3 has no encoder on macOS — AAC/M4A, WAV and AIFF instead),
/// ImageIO for still images (each format is offered only when
/// `CGImageDestinationCopyTypeIdentifiers` lists it — AVIF on newer macOS),
/// AOM's WebP encoder, and an animated GIF made from a clip.
enum MediaConverter {
    enum Kind: Equatable { case video, audio, image }

    struct Preset: Identifiable, Equatable {
        let id: String
        let title: String
        let kind: Kind
        let fileExtension: String
    }

    enum Failure: LocalizedError, Equatable {
        case unsupported(String), cannotEncode, tooLong(Int), cancelled, noSound
        var errorDescription: String? {
            switch self {
            case .unsupported(let name): return "\(name) isn't a video, sound or image AOM can read."
            case .cannotEncode: return "macOS couldn't write that format."
            case .tooLong(let seconds): return "A GIF is made from at most \(seconds) seconds; trim the clip first."
            case .cancelled: return "Stopped."
            case .noSound: return "This file has no sound to keep."
            }
        }
    }

    static let gifMaxSeconds = 15
    static let gifFramesPerSecond = 10.0
    static let gifWidth = 480

    static let videoPresets = [
        Preset(id: "mp4-1080", title: "MP4 (H.264) 1080p", kind: .video, fileExtension: "mp4"),
        Preset(id: "mp4-720", title: "MP4 (H.264) 720p", kind: .video, fileExtension: "mp4"),
        Preset(id: "mov-hevc", title: "MOV (HEVC) 1080p", kind: .video, fileExtension: "mov"),
        Preset(id: "gif", title: "Animated GIF, 480 px, 10 fps", kind: .video, fileExtension: "gif"),
        Preset(id: "m4a", title: "Sound only, M4A (AAC)", kind: .video, fileExtension: "m4a"),
    ]
    static let audioPresets = [
        Preset(id: "m4a", title: "M4A (AAC)", kind: .audio, fileExtension: "m4a"),
        Preset(id: "wav", title: "WAV", kind: .audio, fileExtension: "wav"),
        Preset(id: "aiff", title: "AIFF", kind: .audio, fileExtension: "aiff"),
    ]

    /// Still-image presets this Mac can write, asked once.
    static let imagePresets: [Preset] = {
        let writable = Set((CGImageDestinationCopyTypeIdentifiers() as? [String]) ?? [])
        var presets: [Preset] = []
        for (type, title, ext) in [(UTType.png, "PNG", "png"), (.jpeg, "JPEG 85 %", "jpg"), (.heic, "HEIC 80 %", "heic"),
                                   (.tiff, "TIFF", "tiff")] where writable.contains(type.identifier) {
            presets.append(Preset(id: "image-" + ext, title: title, kind: .image, fileExtension: ext))
        }
        if writable.contains("public.avif") { presets.append(Preset(id: "image-avif", title: "AVIF 60 %", kind: .image, fileExtension: "avif")) }
        presets.append(Preset(id: "image-webp", title: "WebP 80 %", kind: .image, fileExtension: "webp"))
        return presets
    }()

    // MARK: Pure

    static func kind(of url: URL) -> Kind? {
        guard let type = UTType(filenameExtension: url.pathExtension.lowercased()) else { return nil }
        if type.conforms(to: .movie) || type.conforms(to: .video) { return .video }
        if type.conforms(to: .audio) { return .audio }
        if type.conforms(to: .image) { return .image }
        return nil
    }

    static func presets(for kind: Kind) -> [Preset] {
        switch kind {
        case .video: return videoPresets
        case .audio: return audioPresets
        case .image: return imagePresets
        }
    }

    /// "Clip.mov" → "Clip.mp4", or "Clip (converted).mp4" when the name is
    /// the source itself; a number is added when that exists too.
    static func destination(for source: URL, preset: Preset, exists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }) -> URL {
        let folder = source.deletingLastPathComponent()
        let base = source.deletingPathExtension().lastPathComponent
        var candidate = folder.appendingPathComponent(base).appendingPathExtension(preset.fileExtension)
        if candidate.standardizedFileURL == source.standardizedFileURL || exists(candidate) {
            candidate = folder.appendingPathComponent(base + " (converted)").appendingPathExtension(preset.fileExtension)
        }
        var number = 2
        while exists(candidate) {
            candidate = folder.appendingPathComponent("\(base) (converted \(number))").appendingPathExtension(preset.fileExtension)
            number += 1
        }
        return candidate
    }

    /// The GIF frame times for a clip of `duration` seconds.
    static func gifTimes(duration: Double, framesPerSecond: Double = gifFramesPerSecond) -> [Double] {
        guard duration > 0, framesPerSecond > 0 else { return [] }
        let count = max(1, Int((duration * framesPerSecond).rounded(.down)))
        return (0..<count).map { Double($0) / framesPerSecond }
    }

    // MARK: Converting

    static func convert(_ source: URL, preset: Preset, progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> URL {
        let output = destination(for: source, preset: preset)
        do {
            try Task.checkCancellation()
            // Encoders write only to our private staging dir, never to the
            // chosen destination before its exclusive commit.
            let staging = output.deletingLastPathComponent()
                .appendingPathComponent(".aom-media-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: false,
                                                    attributes: [.posixPermissions: 0o700])
            defer { try? FileManager.default.removeItem(at: staging) }
            let staged = staging.appendingPathComponent(output.lastPathComponent)
            switch preset.id {
            case "mp4-1080": try await export(source, to: staged, preset: AVAssetExportPreset1920x1080, type: .mp4, progress: progress)
            case "mp4-720": try await export(source, to: staged, preset: AVAssetExportPreset1280x720, type: .mp4, progress: progress)
            case "mov-hevc": try await export(source, to: staged, preset: AVAssetExportPresetHEVC1920x1080, type: .mov, progress: progress)
            case "m4a":
                // 7.29 harness: a silent clip gave AVFoundation's -11838.
                guard try await !AVURLAsset(url: source).loadTracks(withMediaType: .audio).isEmpty else { throw Failure.noSound }
                try await export(source, to: staged, preset: AVAssetExportPresetAppleM4A, type: .m4a, progress: progress)
            case "wav": try await pcm(source, to: staged, type: .wav, progress: progress)
            case "aiff": try await pcm(source, to: staged, type: .aiff, progress: progress)
            case "gif": try await gif(source, to: staged, progress: progress)
            default: try await image(source, to: staged, preset: preset)
            }
            try Task.checkCancellation()
            try commit(staged, to: output)
            return output
        } catch {
            throw error is CancellationError ? Failure.cancelled : error
        }
    }

    private static func commit(_ staged: URL, to output: URL) throws {
        guard renamex_np(staged.path, output.path, UInt32(RENAME_EXCL)) != 0 else { return }
        let code = errno
        // 9.3.1: a disk that can't rename like this (exFAT, some servers) threw a
        // whole conversion away at its end. This move replaces no file either.
        guard code == ENOTSUP else { throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO) }
        try FileManager.default.moveItem(at: staged, to: output)
    }

    private static func export(_ source: URL, to output: URL, preset: String, type: AVFileType,
                               progress: @escaping @Sendable (Double) -> Void) async throws {
        let asset = AVURLAsset(url: source)
        guard let session = AVAssetExportSession(asset: asset, presetName: preset),
              session.supportedFileTypes.contains(type) else { throw Failure.cannotEncode }
        session.outputURL = output
        session.outputFileType = type
        session.shouldOptimizeForNetworkUse = true
        let ticker = Task { while !Task.isCancelled { progress(Double(session.progress)); try? await Task.sleep(nanoseconds: 250_000_000) } }
        defer { ticker.cancel() }
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in session.exportAsynchronously { continuation.resume() } }
        } onCancel: { session.cancelExport() }
        try Task.checkCancellation()
        if let error = session.error { throw error }
        guard session.status == .completed else { throw Failure.cannotEncode }
        progress(1)
    }

    /// Linear PCM (WAV, AIFF) through a reader and a writer.
    private static func pcm(_ source: URL, to output: URL, type: AVFileType, progress: @escaping @Sendable (Double) -> Void) async throws {
        let asset = AVURLAsset(url: source)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { throw Failure.unsupported(source.lastPathComponent) }
        let duration = try await asset.load(.duration).seconds
        // 7.29 harness: a passthrough writer for WAV throws an Objective-C
        // exception (it wants a format hint), so the writer gets the rate and
        // channel count of the source.
        let description = try await track.load(.formatDescriptions).first
        let basic = description.flatMap { CMAudioFormatDescriptionGetStreamBasicDescription($0)?.pointee }
        let rate = basic.map { $0.mSampleRate > 0 ? $0.mSampleRate : 44_100 } ?? 44_100
        let channels = basic.map { max(1, min(8, Int($0.mChannelsPerFrame))) } ?? 2
        var settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16,
                                       AVLinearPCMIsFloatKey: false, AVLinearPCMIsNonInterleaved: false,
                                       AVLinearPCMIsBigEndianKey: type == .aiff,
                                       AVSampleRateKey: rate, AVNumberOfChannelsKey: channels]
        let reader = try AVAssetReader(asset: asset)
        var read = settings
        if channels > 2 {
            // 9.3.1: of surround sound the writer wants to know which channel is
            // which, or it raises an exception, which ends AOM. The reader gives
            // the channels as they are.
            read[AVNumberOfChannelsKey] = nil
            settings[AVChannelLayoutKey] = channelLayout(of: description, channels: channels)
        }
        let readerOutput = AVAssetReaderTrackOutput(track: track, outputSettings: read)
        guard reader.canAdd(readerOutput) else { throw Failure.unsupported(source.lastPathComponent) }
        reader.add(readerOutput)
        let writer = try AVAssetWriter(outputURL: output, fileType: type)
        let input = AVAssetWriterInput(mediaType: .audio, outputSettings: settings)
        guard writer.canAdd(input) else { throw Failure.cannotEncode }
        writer.add(input)
        guard reader.startReading(), writer.startWriting() else { throw writer.error ?? reader.error ?? Failure.cannotEncode }
        writer.startSession(atSourceTime: .zero)
        do {
            while let buffer = readerOutput.copyNextSampleBuffer() {
                try Task.checkCancellation()
                while !input.isReadyForMoreMediaData {
                    // 9.3.1: one that failed (a full disk) is never ready again,
                    // and this waited for it until Stop.
                    guard writer.status == .writing else { throw writer.error ?? Failure.cannotEncode }
                    try await Task.sleep(nanoseconds: 5_000_000)
                }
                guard input.append(buffer) else { throw writer.error ?? Failure.cannotEncode }
                if duration > 0 { progress(min(1, CMSampleBufferGetPresentationTimeStamp(buffer).seconds / duration)) }
            }
            // It ends like this at a place that can't be read too: half a sound
            // was saved as the whole of it.
            if reader.status == .failed { throw reader.error ?? Failure.cannotEncode }
        } catch {
            reader.cancelReading()
            writer.cancelWriting()
            throw error
        }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? Failure.cannotEncode }
        progress(1)
    }

    /// Where each of more than two channels is heard: as the source has it, or
    /// only their order.
    static func channelLayout(of description: CMAudioFormatDescription?, channels: Int) -> Data {
        var size = 0
        if let description, let layout = CMAudioFormatDescriptionGetChannelLayout(description, sizeOut: &size), size > 0,
           CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee.mChannelsPerFrame == UInt32(channels) {
            return Data(bytes: layout, count: size)
        }
        // CoreAudio's AudioChannelLayout, 32 bytes, with nothing but a tag; the
        // mixer has a type of that name.
        let tag: UInt32 = kAudioChannelLayoutTag_DiscreteInOrder | UInt32(channels)
        return withUnsafeBytes(of: tag) { Data($0) } + Data(count: 28)
    }

    private static func gif(_ source: URL, to output: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        let asset = AVURLAsset(url: source)
        let duration = try await asset.load(.duration).seconds
        guard duration.isFinite, duration > 0 else { throw Failure.unsupported(source.lastPathComponent) }
        guard duration <= Double(gifMaxSeconds) else { throw Failure.tooLong(gifMaxSeconds) }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: gifWidth, height: gifWidth * 4)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let times = gifTimes(duration: duration)
        // A multi-frame ImageIO destination can hold decoded pictures until
        // finalization. Use the recording writer to finish one frame at a time.
        let writer = try AOMGIFWriter(url: output, loops: true)
        for (index, seconds) in times.enumerated() {
            try Task.checkCancellation()
            let image = try await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600)).image
            try Task.checkCancellation()
            try autoreleasepool {
                try writer.add(image, hundredths: AOMGIFWriter.hundredths(of: index, fps: Int(gifFramesPerSecond)))
            }
            progress(Double(index + 1) / Double(times.count))
        }
        try Task.checkCancellation()
        try writer.finish()
    }

    /// Pure: EXIF orientations 2…8 say the stored pixels are turned or
    /// mirrored; 1 (or no orientation) says they are upright.
    static func needsUprighting(orientation: Int) -> Bool { (2...8).contains(orientation) }

    /// The image with its pixels upright. 7.29 security review (B1): only
    /// the pixels are written to the new file, so the orientation a camera
    /// records beside them was lost and a portrait iPhone photo came out on
    /// its side. ImageIO turns them here (the way AOM's other image paths
    /// read a file); an upright image is read as before.
    static func uprightImage(_ input: CGImageSource) -> CGImage? {
        let properties = CGImageSourceCopyPropertiesAtIndex(input, 0, nil) as? [CFString: Any]
        let orientation = (properties?[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        guard needsUprighting(orientation: orientation) else { return CGImageSourceCreateImageAtIndex(input, 0, nil) }
        let width = (properties?[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
        let height = (properties?[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
        guard width > 0, height > 0 else { return CGImageSourceCreateImageAtIndex(input, 0, nil) }
        return CGImageSourceCreateThumbnailAtIndex(input, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(width, height)
        ] as CFDictionary)
    }

    /// Pure: what goes along with the pixels. 9.30: a converted photo lost the
    /// day it was taken and its camera, and a screenshot its resolution, so it
    /// was pasted twice as large. The place it was taken stays out.
    static func keptProperties(_ source: [CFString: Any]) -> [CFString: Any] {
        func only(_ keys: [CFString], of dictionary: CFString) -> [CFString: Any]? {
            guard let all = source[dictionary] as? [CFString: Any] else { return nil }
            let kept = all.filter { keys.contains($0.key) }
            return kept.isEmpty ? nil : kept
        }
        var kept = source.filter { [kCGImagePropertyDPIWidth, kCGImagePropertyDPIHeight].contains($0.key) }
        if let exif = only([
            kCGImagePropertyExifDateTimeOriginal, kCGImagePropertyExifDateTimeDigitized,
            kCGImagePropertyExifOffsetTime, kCGImagePropertyExifOffsetTimeOriginal, kCGImagePropertyExifOffsetTimeDigitized,
            kCGImagePropertyExifSubsecTimeOriginal, kCGImagePropertyExifLensMake, kCGImagePropertyExifLensModel,
            kCGImagePropertyExifFNumber, kCGImagePropertyExifExposureTime, kCGImagePropertyExifISOSpeedRatings,
            kCGImagePropertyExifFocalLength
        ], of: kCGImagePropertyExifDictionary) { kept[kCGImagePropertyExifDictionary] = exif }
        if let tiff = only([kCGImagePropertyTIFFDateTime, kCGImagePropertyTIFFMake, kCGImagePropertyTIFFModel],
                           of: kCGImagePropertyTIFFDictionary) { kept[kCGImagePropertyTIFFDictionary] = tiff }
        return kept
    }

    private static func image(_ source: URL, to output: URL, preset: Preset) async throws {
        guard let input = CGImageSourceCreateWithURL(source as CFURL, nil),
              let image = uprightImage(input) else { throw Failure.unsupported(source.lastPathComponent) }
        let data: Data
        switch preset.fileExtension {
        case "webp":
            guard let encoded = WebPEncoder.encode(image: image, quality: 0.8) else { throw Failure.cannotEncode }
            data = encoded
        default:
            let type: String
            let quality: Double
            switch preset.fileExtension {
            case "jpg": type = UTType.jpeg.identifier; quality = 0.85
            case "heic": type = UTType.heic.identifier; quality = 0.8
            case "tiff": type = UTType.tiff.identifier; quality = 1
            case "avif": type = "public.avif"; quality = 0.6
            default: type = UTType.png.identifier; quality = 1
            }
            let buffer = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(buffer, type as CFString, 1, nil) else { throw Failure.cannotEncode }
            var properties = keptProperties(CGImageSourceCopyPropertiesAtIndex(input, 0, nil) as? [CFString: Any] ?? [:])
            properties[kCGImageDestinationLossyCompressionQuality] = quality
            // JPEG has no transparency: white behind it, as in Folder Rules, not black.
            if preset.fileExtension == "jpg", ![CGImageAlphaInfo.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo) {
                properties[kCGImageDestinationBackgroundColor] = CGColor(gray: 1, alpha: 1)
            }
            CGImageDestinationAddImage(destination, image, properties as CFDictionary)
            guard CGImageDestinationFinalize(destination) else { throw Failure.cannotEncode }
            data = buffer as Data
        }
        try data.write(to: output, options: .withoutOverwriting)
    }
}
