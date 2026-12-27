import AVFoundation
import ImageIO
import UniformTypeIdentifiers

/// 9.5: a copy of a photo or film that doesn't tell where it was taken. The
/// picture itself is not packed anew where macOS can leave it as it is.
public enum LocationRemover {
    public enum Failure: LocalizedError, Equatable {
        case unreadable(String)
        case stays(String)

        public var errorDescription: String? {
            switch self {
            case .unreadable(let name): "“\(name)” can’t be read."
            case .stays(let name): "The location couldn’t be taken out of “\(name)”."
            }
        }
    }

    public enum Kind { case picture, film }

    public static func kind(of url: URL) -> Kind? {
        guard let type = UTType(filenameExtension: url.pathExtension.lowercased()) else { return nil }
        return type.conforms(to: .image) ? .picture : type.conforms(to: .movie) ? .film : nil
    }

    /// Throws when that can't be read: a file nobody could look into was said
    /// to have no location (9.6.2).
    public static func hasLocation(_ url: URL) async throws -> Bool {
        switch kind(of: url) {
        case .picture: try pictureHasLocation(url)
        case .film: try await filmHasLocation(url)
        case nil: false
        }
    }

    static func pictureHasLocation(_ url: URL) throws -> Bool {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(source) > 0 else {
            throw Failure.unreadable(url.lastPathComponent)
        }
        return try (0..<CGImageSourceGetCount(source)).contains { index in
            guard let facts = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any] else {
                throw Failure.unreadable(url.lastPathComponent)
            }
            return (facts[kCGImagePropertyGPSDictionary] as? [CFString: Any])?.isEmpty == false
        }
    }

    static func filmHasLocation(_ url: URL) async throws -> Bool {
        let asset = AVURLAsset(url: url)
        var all = try await asset.load(.metadata)
        for format in try await asset.load(.availableMetadataFormats) { all += try await asset.loadMetadata(for: format) }
        return all.contains { item in
            item.commonKey == .commonKeyLocation || (item.identifier?.rawValue.lowercased().contains("location") ?? false)
        }
    }

    /// Writes the copy to `place`, which must not exist yet.
    public static func copy(_ url: URL, to place: URL) async throws {
        switch kind(of: url) {
        case .picture: try copyPicture(url, to: place)
        case .film: try await copyFilm(url, to: place)
        case nil: throw Failure.unreadable(url.lastPathComponent)
        }
    }

    static func copyPicture(_ url: URL, to place: URL) throws {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), let type = CGImageSourceGetType(source) else { throw Failure.unreadable(url.lastPathComponent) }
        let count = CGImageSourceGetCount(source)
        // As it is, with only the notes about it written again. They have to be
        // handed over: a JPEG lost its date and which way is up without them.
        var options: [CFString: Any] = [kCGImageMetadataShouldExcludeGPS: true]
        if let notes = CGImageSourceCopyMetadataAtIndex(source, 0, nil) { options[kCGImageDestinationMetadata] = notes }
        if count == 1, let destination = CGImageDestinationCreateWithURL(place as CFURL, type, 1, nil),
           CGImageDestinationCopyImageSource(destination, source, options as CFDictionary, nil), (try? pictureHasLocation(place)) == false {
            return
        }
        try? FileManager.default.removeItem(at: place)
        // Kinds that can't be left as they are: made again at the best quality.
        guard let destination = CGImageDestinationCreateWithURL(place as CFURL, type, count, nil) else { throw Failure.stays(url.lastPathComponent) }
        for index in 0..<count {
            CGImageDestinationAddImageFromSource(destination, source, index,
                                                 [kCGImagePropertyGPSDictionary: kCFNull!, kCGImageDestinationLossyCompressionQuality: 0.95] as CFDictionary)
        }
        guard CGImageDestinationFinalize(destination), (try? pictureHasLocation(place)) == false else {
            try? FileManager.default.removeItem(at: place)
            throw Failure.stays(url.lastPathComponent)
        }
    }

    static func copyFilm(_ url: URL, to place: URL) async throws {
        let asset = AVURLAsset(url: url)
        guard let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) else { throw Failure.unreadable(url.lastPathComponent) }
        let type: AVFileType = switch place.pathExtension.lowercased() {
        case "mp4": .mp4
        case "m4v": .m4v
        default: .mov
        }
        guard export.supportedFileTypes.contains(type) else { throw Failure.stays(url.lastPathComponent) }
        export.outputURL = place
        export.outputFileType = type
        export.metadataItemFilter = .forSharing()
        await export.export()
        let stays = export.status == .completed ? (try? await filmHasLocation(place)) ?? true : true
        guard !stays else {
            try? FileManager.default.removeItem(at: place)
            throw Failure.stays(url.lastPathComponent)
        }
    }
}
