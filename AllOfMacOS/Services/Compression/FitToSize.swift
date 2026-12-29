import AOMCore
import AVFoundation
import ImageIO
import PDFKit
import Quartz
import UniformTypeIdentifiers

/// 9.4: a copy of a picture, a PDF, a film or a sound that is no larger than
/// asked, next to the original, which stays as it is. In formats that every
/// PC and hand-in page opens: JPEG (PNG where it is see-through), PDF, MP4
/// with H.264, M4A.
enum FitToSize {
    enum Failure: LocalizedError, Equatable {
        case unsupported, isLocked, moves, cannotEncode
        case least(Int, String)

        var errorDescription: String? {
            switch self {
            case .unsupported: "This isn't a picture, PDF, film or sound AOM can read."
            case .isLocked: "The PDF is password-protected. Remove the password first."
            case .moves: "It has several pictures in it, which can't be made to fit."
            case .cannotEncode: "macOS couldn't write a copy of it."
            case .least(let bytes, let what): "Not possible: \(what) is about \(FitSizePlan.name(bytes)) at its smallest."
            }
        }
    }

    enum Kind { case picture, pdf, film, sound }
    static let types: [UTType] = [.image, .pdf, .movie, .audio]

    static func kind(of url: URL) -> Kind? {
        if url.pathExtension.lowercased() == "pdf" { return .pdf }
        switch MediaConverter.kind(of: url) {
        case .image: return .picture
        case .video: return .film
        case .audio: return .sound
        case nil: return nil
        }
    }

    /// PDFs whose pages had to become pictures: their text can't be selected.
    static let pictured = AOMLocked(Set<URL>())

    /// The copy; the file itself when it is small enough already.
    static func copy(of source: URL, under target: Int, progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> URL {
        try Task.checkCancellation()
        guard let kind = kind(of: source), let size = bytes(source) else { throw Failure.unsupported }
        if size <= target { return source }
        let near = source.deletingLastPathComponent()
        let place = FileManager.default.isWritableFile(atPath: near.path) ? near
            : FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first ?? near
        let staging = place.appendingPathComponent(".aom-fit-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: staging) }
        let staged = staging.appendingPathComponent("copy"), isPictured: Bool, ending: String
        switch kind {
        case .picture: (ending, isPictured) = (try await background { try picture(source, to: staged, under: target, check: $0) }, false)
        case .pdf: (ending, isPictured) = ("pdf", try await background { try pdf(source, to: staged, under: target, check: $0, progress: progress) })
        case .film, .sound: (ending, isPictured) = (try await film(source, to: staged, under: target, progress: progress), false)
        }
        try Task.checkCancellation()
        // Two at a time never take one name.
        return try await background { check in
            let free = MacMagicSystemToolService.freeName(nextTo: place.appendingPathComponent(source.lastPathComponent),
                                                          suffix: "under \(FitSizePlan.name(target))", ext: ending)
            try check()
            guard renamex_np(staged.path, free.path, UInt32(RENAME_EXCL)) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            if isPictured { pictured.withValue { _ = $0.insert(free) } }
            return free
        }
    }

    static func bytes(_ file: URL) -> Int? {
        (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?.intValue
    }

    private static let worker = DispatchQueue(label: "com.kyw.allofmacos.fit-size", qos: .userInitiated)

    // The serial worker is outside the Swift task. Let it see Stop between
    // encoding attempts, and wait for it to finish before removing staging.
    private static func background<T>(_ work: @escaping (() throws -> Void) throws -> T) async throws -> T {
        let stopped = AOMLocked(false)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                worker.async {
                    func check() throws { if stopped.value { throw CancellationError() } }
                    continuation.resume(with: Result {
                        try check()
                        return try work(check)
                    })
                }
            }
        } onCancel: { stopped.value = true }
    }

    // MARK: Pictures

    private static func picture(_ source: URL, to output: URL, under target: Int, check: () throws -> Void) throws -> String {
        guard let input = CGImageSourceCreateWithURL(source as CFURL, nil), CGImageSourceGetCount(input) > 0 else { throw Failure.unsupported }
        // A HEIC holds more than its picture; a GIF or a TIFF with several is them.
        let type = CGImageSourceGetType(input) as String? ?? ""
        guard CGImageSourceGetCount(input) == 1 || UTType(type)?.conforms(to: .heic) == true || type == UTType.heif.identifier else { throw Failure.moves }
        let facts = CGImageSourceCopyPropertiesAtIndex(input, CGImageSourceGetPrimaryImageIndex(input), nil) as? [CFString: Any]
        let longest = max((facts?[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0, (facts?[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0)
        guard longest > 0 else { throw Failure.unsupported }
        var last: (side: Int, image: CGImage)?
        func image(_ side: Int) throws -> CGImage {
            if let last, last.side == side { return last.image }
            guard let image = CGImageSourceCreateThumbnailAtIndex(input, CGImageSourceGetPrimaryImageIndex(input), [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: side, kCGImageSourceShouldCacheImmediately: true
            ] as CFDictionary) else { throw Failure.cannotEncode }
            last = (side, image)
            return image
        }
        let isClear = CompressionEngine.hasTransparency(try image(min(longest, 1024)))
        let made = try FitSizePlan.picture(under: target, longSide: longest, isLossless: isClear) { side, quality in
            try check()
            return try autoreleasepool {
                let data = NSMutableData()
                guard let destination = CGImageDestinationCreateWithData(data, (isClear ? UTType.png : .jpeg).identifier as CFString, 1, nil) else { throw Failure.cannotEncode }
                CGImageDestinationAddImage(destination, try image(side), [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
                guard CGImageDestinationFinalize(destination) else { throw Failure.cannotEncode }
                return (data as Data, data.length)
            }
        }
        try check()
        switch made {
        case .made(let data): try data.write(to: output, options: .withoutOverwriting)
        case .least(let bytes): throw Failure.least(bytes, "this picture")
        }
        return isClear ? "png" : "jpg"
    }

    // MARK: PDFs

    /// Whether its pages became pictures. Text and lines stay what they are
    /// for as long as smaller pictures in it are enough.
    private static func pdf(_ source: URL, to output: URL, under target: Int, check: () throws -> Void, progress: (Double) -> Void) throws -> Bool {
        guard let document = PDFDocument(url: source) else { throw Failure.unsupported }
        guard !document.isLocked else { throw Failure.isLocked }
        var least = Int.max
        func fits(_ written: Bool) -> Bool {
            guard let size = checkedPDFSize(output, written: written, pages: document.pageCount) else { return false }
            least = min(least, size)
            if size <= target { return true }
            try? FileManager.default.removeItem(at: output)
            return false
        }
        let tries = Double(1 + 2 * FitSizePlan.pages.count)
        let first: Void? = try? MacMagicSystemToolService.shared.compressPDF(url: source, to: output)
        try check()
        if fits(first != nil) { return false }
        for (step, page) in FitSizePlan.pages.enumerated() {
            try check()
            progress(Double(step + 1) / tries)
            try check()
            guard let filter = QuartzFilter(properties: filterProperties(dpi: page.dpi, quality: page.quality)) else { break }
            let written = autoreleasepool { document.write(to: output, withOptions: [PDFDocumentWriteOption(rawValue: "QuartzFilter"): filter]) }
            if fits(written) { return false }
        }
        for (step, page) in FitSizePlan.pages.enumerated() {
            try check()
            progress(Double(1 + FitSizePlan.pages.count + step) / tries)
            try check()
            try MacMagicSystemToolService.shared.compressPDF(url: source, to: output, mode: .pagesAsImages, quality: page.quality, dpi: Double(page.dpi))
            if fits(true) { return true }
        }
        try check()
        throw least == .max ? Failure.cannotEncode : Failure.least(least, "this PDF")
    }

    /// Only a completed write with every page can be a candidate. A failed
    /// encoder can leave a small partial file in this private staging slot.
    static func checkedPDFSize(_ staged: URL, written: Bool, pages: Int) -> Int? {
        guard written, let size = bytes(staged), size > 0, pages > 0,
              let copy = PDFDocument(url: staged), copy.pageCount == pages else {
            _ = unlink(staged.path)
            return nil
        }
        return size
    }

    /// What `/System/Library/Filters/Reduce File Size.qfilter` is made of, with our numbers.
    static func filterProperties(dpi: Int, quality: Double) -> [AnyHashable: Any] {
        ["Name": "AOM Fit", "FilterType": 1, "Domains": ["Applications": true, "Printing": true],
         "FilterData": ["ColorSettings": ["ImageSettings": [
            "Compression Quality": quality, "ImageCompression": "ImageJPEGCompress",
            "ImageScaleSettings": ["ImageResolution": dpi, "ImageScaleInterpolate": true, "ImageSizeMax": 4_000, "ImageSizeMin": 0] as [String: Any]
         ] as [String: Any]]]]
    }

    // MARK: Films and sounds

    private static func film(_ source: URL, to output: URL, under target: Int, progress: @escaping @Sendable (Double) -> Void) async throws -> String {
        let asset = AVURLAsset(url: source)
        let seconds = try await asset.load(.duration).seconds
        let video = try await asset.loadTracks(withMediaType: .video).first, sound = try await asset.loadTracks(withMediaType: .audio).first
        guard seconds.isFinite, seconds > 0, video != nil || sound != nil else { throw Failure.unsupported }
        let least = Failure.least(FitSizePlan.least(seconds: seconds, hasVideo: video != nil, hasSound: sound != nil), video == nil ? "a sound this long" : "a film this long")
        var plan: FitSizePlan.Movie, replan: (Int) -> FitSizePlan.Movie? = { _ in nil }
        if let video {
            let (size, rate) = try await video.load(.naturalSize, .nominalFrameRate)
            replan = { FitSizePlan.movie(under: $0, seconds: seconds, size: size, frameRate: Double(rate), hasSound: sound != nil) }
            guard let found = replan(target) else { throw least }
            plan = found
        } else {
            guard let rate = FitSizePlan.sound(under: target, seconds: seconds) else { throw least }
            plan = .init()
            plan.soundRate = rate
        }
        var aim = target
        for attempt in 0..<6 {
            let tell: @Sendable (Double) -> Void = { progress(attempt == 0 ? $0 : 0.9 + $0 / 10) }
            try await write(asset, video: video, sound: sound, plan: plan, seconds: seconds, to: output, progress: tell)
            guard let got = bytes(output) else { throw Failure.cannotEncode }
            if got <= target { return video == nil ? "m4a" : "mp4" }
            try FileManager.default.removeItem(at: output)
            if video == nil {
                guard let next = FitSizePlan.soundRates.first(where: { $0 < plan.soundRate }) else { throw least }
                plan.soundRate = next
            } else if attempt == 0 {
                plan.videoRate = FitSizePlan.corrected(plan.videoRate, got: got, target: target)
                guard plan.videoRate > 30_000 else { throw least }
            } else {
                // A short film with a lot in it doesn't get small by its rate
                // alone: its first picture is whole. A smaller picture does.
                aim = Int(Double(aim) * min(0.8, Double(target) / Double(got)))
                guard let smaller = replan(aim) else { throw least }
                plan = smaller
            }
        }
        throw least
    }

    private static func write(_ asset: AVAsset, video: AVAssetTrack?, sound: AVAssetTrack?, plan: FitSizePlan.Movie, seconds: Double,
                              to output: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        let reader = try AVAssetReader(asset: asset)
        let writer = try AVAssetWriter(outputURL: output, fileType: video == nil ? .m4a : .mp4)
        writer.shouldOptimizeForNetworkUse = true
        var pairs: [(from: AVAssetReaderOutput, to: AVAssetWriterInput)] = []
        func join(_ from: AVAssetReaderOutput, _ to: AVAssetWriterInput) throws {
            from.alwaysCopiesSampleData = false
            to.expectsMediaDataInRealTime = false
            guard reader.canAdd(from), writer.canAdd(to) else { throw Failure.cannotEncode }
            reader.add(from)
            writer.add(to)
            pairs.append((from, to))
        }
        if let video {
            let from = AVAssetReaderTrackOutput(track: video, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange])
            let settings: [String: Any] = [
                AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: plan.width, AVVideoHeightKey: plan.height,
                AVVideoScalingModeKey: AVVideoScalingModeResizeAspectFill,
                AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                                            AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2],
                AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: plan.videoRate, AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                                                  AVVideoExpectedSourceFrameRateKey: Int(plan.frameRate.rounded(.up)), AVVideoMaxKeyFrameIntervalDurationKey: 5] as [String: Any]
            ]
            guard writer.canApply(outputSettings: settings, forMediaType: .video) else { throw Failure.cannotEncode }
            let to = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
            to.transform = try await video.load(.preferredTransform)
            try join(from, to)
        }
        if let sound {
            let from = AVAssetReaderTrackOutput(track: sound, outputSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsNonInterleaved: false,
                AVLinearPCMIsBigEndianKey: false, AVSampleRateKey: plan.sampleRate, AVNumberOfChannelsKey: plan.channels
            ])
            // The plain kind first; the very low rates only the other one takes.
            let kinds = [kAudioFormatMPEG4AAC, kAudioFormatMPEG4AAC_HE].map { format -> [String: Any] in
                [AVFormatIDKey: format, AVSampleRateKey: plan.sampleRate, AVNumberOfChannelsKey: plan.channels, AVEncoderBitRateKey: plan.soundRate]
            }
            guard let settings = kinds.first(where: { writer.canApply(outputSettings: $0, forMediaType: .audio) }) else { throw Failure.cannotEncode }
            try join(from, AVAssetWriterInput(mediaType: .audio, outputSettings: settings))
        }
        guard reader.startReading(), writer.startWriting() else { throw reader.error ?? writer.error ?? Failure.cannotEncode }
        writer.startSession(atSourceTime: .zero)
        let frame = 1 / max(plan.frameRate, 1)
        do {
            try await withTaskCancellationHandler {
                try await withThrowingTaskGroup(of: Void.self) { group in
                    for (number, pair) in pairs.enumerated() {
                        let tells = number == 0, isVideo = pair.to.mediaType == .video
                        group.addTask {
                            var next = -Double.infinity
                            defer { pair.to.markAsFinished() }
                            while let buffer = pair.from.copyNextSampleBuffer() {
                                try Task.checkCancellation()
                                let at = CMSampleBufferGetPresentationTimeStamp(buffer).seconds
                                if isVideo {
                                    // Frames over the rate are left out.
                                    guard at >= next - frame * 0.1 else { continue }
                                    next = max(next + frame, at)
                                    if next == at { next = at + frame }
                                }
                                while !pair.to.isReadyForMoreMediaData {
                                    guard writer.status == .writing else { throw writer.error ?? Failure.cannotEncode }
                                    try await Task.sleep(nanoseconds: 3_000_000)
                                }
                                guard pair.to.append(buffer) else { throw writer.error ?? Failure.cannotEncode }
                                if tells { progress(min(1, max(0, at / seconds))) }
                            }
                        }
                    }
                    try await group.waitForAll()
                }
            } onCancel: { reader.cancelReading() }
            try Task.checkCancellation()
            guard reader.status == .completed else { throw reader.error ?? Failure.cannotEncode }
        } catch {
            reader.cancelReading()
            writer.cancelWriting()
            throw error
        }
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? Failure.cannotEncode }
    }
}
