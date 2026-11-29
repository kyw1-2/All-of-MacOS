import AVFoundation
import ImageIO
import UniformTypeIdentifiers

enum CompressionEngine {
    enum ImageFormat: String, CaseIterable, Identifiable {
        case heic, jpeg, webp
        var id: Self { self }
        var type: UTType {
            switch self {
            case .heic: .heic
            case .jpeg: .jpeg
            case .webp: .webP
            }
        }
    }

    enum Failure: LocalizedError {
        case unsupported, tooLong, cannotEncode, notSmaller

        var errorDescription: String? {
            switch self {
            case .unsupported: "Choose an image, PDF, or movie."
            case .tooLong: "Movie compression is available for clips up to 60 seconds."
            case .cannotEncode: "This file could not be encoded."
            case .notSmaller: "The original is already smaller than the compressed copy."
            }
        }
    }

    private static let worker = DispatchQueue(label: "com.kyw.allofmacos.compress", qos: .userInitiated)
    static let packageTypes: [UTType] = [.image, .pdf, .movie]

    static func image(_ data: Data, format: ImageFormat = .heic, pixels: Int = 2560, quality: Double = 0.8) async throws -> Data {
        try await background {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { throw Failure.cannotEncode }
            let output = try encode(source, format: format, pixels: pixels, quality: quality)
            guard output.count < data.count else { throw Failure.notSmaller }
            return output
        }
    }

    static func compressedCopy(of source: URL, format: ImageFormat) async throws -> URL {
        let values = try source.resourceValues(forKeys: [.contentTypeKey, .isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true, let type = values.contentType, let size = values.fileSize else { throw Failure.unsupported }
        let extensionName: String
        if type.conforms(to: .image) { extensionName = format.type.preferredFilenameExtension ?? format.rawValue }
        else if type.conforms(to: .pdf) { extensionName = "pdf" }
        else if type.conforms(to: .movie) { extensionName = "mp4" }
        else { throw Failure.unsupported }
        let folder = source.deletingLastPathComponent().appendingPathComponent(".aom-compress-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: folder) }
        let staged = folder.appendingPathComponent("result").appendingPathExtension(extensionName)
        if type.conforms(to: .image) {
            try await background {
                guard let image = CGImageSourceCreateWithURL(source as CFURL, nil) else { throw Failure.cannotEncode }
                try encode(image, format: format, pixels: 2560, quality: 0.8).write(to: staged)
            }
        } else if type.conforms(to: .pdf) {
            try await background { try MacMagicSystemToolService.shared.compressPDF(url: source, to: staged) }
        } else {
            try await movie(source, to: staged)
        }
        try Task.checkCancellation()
        guard let outputSize = try staged.resourceValues(forKeys: [.fileSizeKey]).fileSize, outputSize < size else {
            throw Failure.notSmaller
        }
        // Serialize selection and move within the source volume so our own
        // batch calls can never claim the same path.
        return try await background {
            let destination = MacMagicSystemToolService.freeName(nextTo: source, suffix: "compressed", ext: extensionName)
            try FileManager.default.moveItem(at: staged, to: destination)
            return destination
        }
    }

    /// A clipboard copy has to paste into every app, so it stays JPEG — or
    /// PNG when pixels really are transparent — whatever the file format
    /// setting says. HEIC and WebP pasteboard data is unreadable in many apps.
    static func clipboardImage(_ data: Data, pixels: Int = 2560, quality: Double = 0.8) async throws -> (data: Data, type: UTType) {
        try await background {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { throw Failure.cannotEncode }
            let image = try thumbnail(source, pixels: pixels)
            let type: UTType = hasTransparency(image) ? .png : .jpeg
            let output = try write(image, type: type, quality: quality)
            guard output.count < data.count else { throw Failure.notSmaller }
            return (output, type)
        }
    }

    /// macOS screenshots always carry an alpha channel, even when every
    /// pixel is opaque, so the pixels decide — not the channel layout.
    static func hasTransparency(_ image: CGImage) -> Bool {
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: return false
        default: break
        }
        let width = image.width, height = image.height
        // 7.27: an 8-bit RGBA/BGRA image is read in place (its own bytes, no
        // 26 MB redraw); other layouts are drawn as before.
        if let direct = alphaScan(image) { return direct }
        guard width > 0, height > 0,
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let base = context.data else { return true }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let row = context.bytesPerRow
        let bytes = base.bindMemory(to: UInt8.self, capacity: row * height)
        for y in 0..<height {
            let start = y * row
            for x in 0..<width where bytes[start + x * 4 + 3] != 255 { return true }
        }
        return false
    }

    /// nil when the layout is not 8-bit, 4-channel with a known alpha byte.
    static func alphaScan(_ image: CGImage) -> Bool? {
        guard image.bitsPerComponent == 8, image.bitsPerPixel == 32,
              let data = image.dataProvider?.data else { return nil }
        let order = image.bitmapInfo.intersection(.byteOrderMask)
        let little = order == .byteOrder32Little
        guard order == .byteOrder32Little || order == .byteOrder32Big || order.rawValue == 0 else { return nil }
        let alphaIndex: Int
        switch image.alphaInfo {
        case .premultipliedLast, .last: alphaIndex = little ? 0 : 3
        case .premultipliedFirst, .first: alphaIndex = little ? 3 : 0
        default: return nil
        }
        let row = image.bytesPerRow, width = image.width, height = image.height
        // 7.27.1: a real size and stride, and the last row only needs its
        // pixels (a provider may stop there, without the row's padding).
        guard width > 0, height > 0, row >= width * 4,
              CFDataGetLength(data) >= (height - 1) * row + width * 4, let bytes = CFDataGetBytePtr(data) else { return nil }
        for y in 0..<height {
            let start = bytes + y * row + alphaIndex
            for x in 0..<width where start[x * 4] != 255 { return true }
        }
        return false
    }

    private static func thumbnail(_ source: CGImageSource, pixels: Int) throws -> CGImage {
        guard CGImageSourceGetCount(source) == 1,
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: pixels
              ] as CFDictionary) else { throw Failure.unsupported }
        return image
    }

    private static func encode(_ source: CGImageSource, format: ImageFormat, pixels: Int, quality: Double) throws -> Data {
        let image = try thumbnail(source, pixels: pixels)
        if format == .webp {
            guard let data = WebPEncoder.encode(image: image, quality: quality) else { throw Failure.cannotEncode }
            return data
        }
        return try write(image, type: format.type, quality: quality)
    }

    private static func write(_ image: CGImage, type: UTType, quality: Double) throws -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil)
        else { throw Failure.cannotEncode }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw Failure.cannotEncode }
        return data as Data
    }

    private static func movie(_ source: URL, to destination: URL) async throws {
        let asset = AVURLAsset(url: source)
        let duration = try await asset.load(.duration).seconds
        guard duration.isFinite, duration > 0, duration <= 60 else { throw Failure.tooLong }
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHEVC1920x1080),
              session.supportedFileTypes.contains(.mp4) else { throw Failure.cannotEncode }
        session.outputFileType = .mp4
        session.outputURL = destination
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in session.exportAsynchronously { continuation.resume() } }
        } onCancel: { session.cancelExport() }
        try Task.checkCancellation()
        if let error = session.error { throw error }
        guard session.status == .completed else { throw Failure.cannotEncode }
    }

    private static func background<T>(_ transform: @escaping () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            worker.async { continuation.resume(with: Result(catching: transform)) }
        }
    }
}
