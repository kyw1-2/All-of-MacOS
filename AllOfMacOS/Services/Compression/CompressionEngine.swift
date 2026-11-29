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

    private static func encode(_ source: CGImageSource, format: ImageFormat, pixels: Int, quality: Double) throws -> Data {
        guard CGImageSourceGetCount(source) == 1,
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: pixels
              ] as CFDictionary) else { throw Failure.unsupported }
        if format == .webp {
            guard let data = WebPEncoder.encode(image: image, quality: quality) else { throw Failure.cannotEncode }
            return data
        }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, format.type.identifier as CFString, 1, nil)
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
