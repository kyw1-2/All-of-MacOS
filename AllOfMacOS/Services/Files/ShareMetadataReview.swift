import AOMCore
import Darwin
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// An explicit, local-only inspection and PNG copy. Never edits the input.
enum ShareMetadataReview {
    static let maxBytes = 64 * 1024 * 1024
    static let maxPixels = 48_000_000

    struct Stamp: Equatable, Sendable {
        let device: Int32
        let inode: UInt64
        let kind: mode_t
        let size: Int64
        let modified: Int64
        let changed: Int64

        init(_ info: stat) {
            device = info.st_dev
            inode = UInt64(info.st_ino)
            kind = info.st_mode & S_IFMT
            size = Int64(info.st_size)
            modified = Int64(info.st_mtimespec.tv_sec) &* 1_000_000_000 &+ Int64(info.st_mtimespec.tv_nsec)
            changed = Int64(info.st_ctimespec.tv_sec) &* 1_000_000_000 &+ Int64(info.st_ctimespec.tv_nsec)
        }

        static func at(_ url: URL) -> Self? {
            var value = stat()
            guard lstat(url.path, &value) == 0 else { return nil }
            return Self(value)
        }

        func sameDirectory(_ other: Self?) -> Bool {
            kind == S_IFDIR && other?.kind == S_IFDIR && device == other?.device && inode == other?.inode
        }
    }

    struct Facts: Equatable, Sendable {
        let width: Int
        let height: Int
        let type: String
        let gps: Bool
        let time: Bool
        let device: Bool
        let otherMetadata: Bool

        var knownTags: [String] {
            [gps ? "GPS" : nil, time ? "Date/time" : nil, device ? "Camera/device" : nil,
             otherMetadata ? "Other metadata" : nil].compactMap { $0 }
        }
    }

    struct Entry: Identifiable, Sendable {
        let item: SubmissionCheck.Item
        let stamp: Stamp?
        let facts: Facts?
        let problem: String?
        var id: UUID { item.id }
        var eligible: Bool { facts != nil && stamp != nil && problem == nil }
    }

    struct Output: Equatable, Sendable {
        let url: URL
        let facts: Facts
        let bytes: Int
    }

    enum Failure: LocalizedError {
        case refused(String)
        var errorDescription: String? {
            switch self { case .refused(let reason): return reason }
        }
    }

    /// Guard the actual open/read as well as the preflight. A cloud provider
    /// can evict the file between metadata and opening the descriptor.
    private static func localOnly<T>(_ body: () throws -> T) throws -> T {
        let prior = getiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD)
        guard prior >= 0, setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD,
                                       IOPOL_MATERIALIZE_DATALESS_FILES_OFF) == 0 else {
            throw Failure.refused("Could not disable cloud materialization.")
        }
        defer { _ = setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD, prior) }
        return try body()
    }

    static func inspect(_ item: SubmissionCheck.Item, mounts: SubmissionInspector.Mounts) -> Entry {
        do {
            return try localOnly {
                try Task.checkCancellation()
                // The shelf itself does not hydrate remote/cloud files; neither does this action.
                guard UTType(filenameExtension: item.url.pathExtension)?.conforms(to: .image) == true else {
                    throw Failure.refused("Not a supported static image; its contents and metadata are not inspected.")
                }
                guard SubmissionInspector.look(item.url, mounts).mark != nil,
                      let stamp = Stamp.at(item.url), stamp.kind == S_IFREG else {
                    throw Failure.refused("File unavailable, online-only, on a server or not a regular local file.")
                }
                let data = try read(item.url, expected: stamp)
                let (_, facts) = try source(data)
                return Entry(item: item, stamp: stamp, facts: facts, problem: nil)
            }
        } catch {
            return Entry(item: item, stamp: nil, facts: nil, problem: error.localizedDescription)
        }
    }

    static func read(_ url: URL, expected: Stamp) throws -> Data {
        try localOnly { try readResident(url, expected: expected) }
    }

    private static func readResident(_ url: URL, expected: Stamp) throws -> Data {
        var leaf = stat()
        guard lstat(url.path, &leaf) == 0, Stamp(leaf) == expected,
              leaf.st_flags & FolderRuleFileReader.datalessFlag == 0,
              let values = try? URL(fileURLWithPath: url.path).resourceValues(forKeys: [
                .volumeIsLocalKey, .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey, .isAliasFileKey
              ]), values.volumeIsLocal == true, values.isAliasFile != true,
              values.isUbiquitousItem != true || values.ubiquitousItemDownloadingStatus == .current else {
            throw Failure.refused("The selected file isn't confirmed as a resident local file.")
        }
        guard expected.kind == S_IFREG, expected.size >= 0, expected.size <= maxBytes,
              Stamp.at(url) == expected else { throw Failure.refused("File changed or is larger than the 64 MiB review limit.") }
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw Failure.refused("Could not read the selected file.") }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, Stamp(info) == expected, info.st_flags & FolderRuleFileReader.datalessFlag == 0 else { throw Failure.refused("File changed before reading.") }
        var data = Data()
        while true {
            try Task.checkCancellation()
            let count = min(1 << 20, maxBytes + 1 - data.count)
            guard count > 0 else { throw Failure.refused("File exceeds the review limit.") }
            let chunk = try handle.read(upToCount: count) ?? Data()
            if chunk.isEmpty { break }
            data.append(chunk)
        }
        guard data.count == expected.size, fstat(fd, &info) == 0, Stamp(info) == expected,
              info.st_flags & FolderRuleFileReader.datalessFlag == 0,
              Stamp.at(url) == expected else { throw Failure.refused("File changed while reading; review it again.") }
        return data
    }

    /// Only read properties for supported static images; the name alone is not proof of format.
    static func source(_ data: Data) throws -> (CGImageSource, Facts) {
        guard data.count <= maxBytes, let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) == 1, let type = CGImageSourceGetType(source),
              UTType(type as String)?.conforms(to: .image) == true,
              let raw = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
              let width = raw[kCGImagePropertyPixelWidth as String] as? Int,
              let height = raw[kCGImagePropertyPixelHeight as String] as? Int,
              width > 0, height > 0, width <= maxPixels / height else {
            throw Failure.refused("Unreadable, animated, or larger than the 48 megapixel limit.")
        }
        // No metadata values are retained, shown or logged.
        var keys = Set<String>()
        func collect(_ dictionary: [String: Any], depth: Int) {
            guard depth < 6 else { return }
            for (key, value) in dictionary {
                keys.insert(key.lowercased())
                if let nested = value as? [String: Any] { collect(nested, depth: depth + 1) }
            }
        }
        collect(raw, depth: 0)
        // Root metadata tags include XMP information not necessarily reflected
        // in the ordinary property dictionaries. Keep names only, never values.
        if let metadata = CGImageSourceCopyMetadataAtIndex(source, 0, nil),
           let tags = CGImageMetadataCopyTags(metadata) as? [CGImageMetadataTag] {
            for tag in tags {
                if let name = CGImageMetadataTagCopyName(tag) { keys.insert((name as String).lowercased()) }
                if let namespace = CGImageMetadataTagCopyNamespace(tag) { keys.insert((namespace as String).lowercased()) }
            }
        }
        let gps = keys.contains { $0 == "{gps}" || $0.hasPrefix("gps") }
        let time = keys.contains { $0.contains("datetime") || ["creationtime", "modificationtime", "createdate", "modifydate", "metadatadate"].contains($0) }
        let device = keys.contains { ["make", "model", "serialnumber", "bodyserialnumber", "lensserialnumber", "lensmodel", "lensmake", "cameramodel"].contains($0) }
        let other = keys.contains { $0.contains("makernote") || $0.contains("iptc") || $0.contains("xmp") || $0 == "artist" || $0 == "copyright" || $0 == "description" || $0 == "usercomment" }
        return (source, Facts(width: width, height: height, type: type as String, gps: gps, time: time, device: device, otherMetadata: other))
    }

    static func raster(_ data: Data) throws -> CGImage {
        let (source, facts) = try source(data)
        try Task.checkCancellation()
        // Bake EXIF orientation into the pixels. The color space of the resulting
        // CGImage is used by the PNG encoder; do not attach source metadata.
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                       kCGImageSourceCreateThumbnailWithTransform: true,
                       kCGImageSourceThumbnailMaxPixelSize: max(facts.width, facts.height)]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              (image.width == facts.width && image.height == facts.height) || (image.width == facts.height && image.height == facts.width) else {
            throw Failure.refused("Could not decode the full-size oriented image.")
        }
        return image
    }

    static func png(_ image: CGImage) throws -> Data {
        guard image.width > 0, image.height > 0, image.width <= maxPixels / image.height else {
            throw Failure.refused("Image exceeds 48 megapixels.")
        }
        try Task.checkCancellation()
        let out = NSMutableData()
        guard let writer = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil) else {
            throw Failure.refused("Could not make a PNG copy.")
        }
        CGImageDestinationAddImage(writer, image, nil)
        guard CGImageDestinationFinalize(writer), out.length <= maxBytes else {
            throw Failure.refused("PNG encoding failed or the copy exceeds 64 MiB.")
        }
        let data = out as Data
        _ = try verified(data, width: image.width, height: image.height)
        return data
    }

    static func verified(_ data: Data, width: Int, height: Int) throws -> Facts {
        let (source, facts) = try self.source(data)
        guard facts.type == UTType.png.identifier, facts.width == width, facts.height == height,
              !facts.gps, !facts.time, !facts.device, !facts.otherMetadata,
              CGImageSourceCreateImageAtIndex(source, 0, nil) != nil else {
            throw Failure.refused("The new PNG failed its format, decode or known-metadata check.")
        }
        return facts
    }

    /// Different source file versions never share a review. The destination is
    /// a pinned directory and existing names are never replaced.
    static func prepare(_ entry: Entry, folder: URL, destination: Stamp) throws -> Output {
        try localOnly {
            guard entry.eligible, let stamp = entry.stamp,
                  SubmissionInspector.look(entry.item.url, .now()).mark != nil else {
                throw Failure.refused("The reviewed source is no longer available.")
            }
            let data = try read(entry.item.url, expected: stamp)
            let image = try raster(data)
            let png = try self.png(image)
            return try publish(png, image: image, name: entry.item.name, folder: folder, destination: destination) {
                Stamp.at(entry.item.url) == stamp
            }
        }
    }

    /// Shared by Annotation; callers must check their immutable revision before
    /// invoking this method and discard a staged result on revision change.
    static func publish(_ data: Data, image: CGImage, name: String, folder: URL,
                        destination: Stamp, stillCurrent: () -> Bool = { true }) throws -> Output {
        try Task.checkCancellation()
        guard destination.sameDirectory(Stamp.at(folder)), !SubmissionInspector.Mounts.now().isRemote(folder.path),
              (try? URL(fileURLWithPath: folder.path).resourceValues(forKeys: [.volumeIsLocalKey]).volumeIsLocal) == true else {
            throw Failure.refused("The selected destination changed or is not a local folder.")
        }
        let stage = folder.appendingPathComponent(".aom-sharing-\(UUID().uuidString)", isDirectory: true)
        guard mkdir(stage.path, 0o700) == 0, let stageID = Stamp.at(stage) else {
            throw Failure.refused("Could not create a private staging folder.")
        }
        let temp = stage.appendingPathComponent("copy.png")
        defer {
            // Remove only our leaf and our directory, never recursively touch an
            // unknown replacement. A moved folder may require manual cleanup.
            if destination.sameDirectory(Stamp.at(folder)), stageID.sameDirectory(Stamp.at(stage)) {
                _ = rmdir(stage.path)
            }
        }
        guard destination.sameDirectory(Stamp.at(folder)), stageID.sameDirectory(Stamp.at(stage)) else {
            throw Failure.refused("The destination changed before writing.")
        }
        let fd = open(temp.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, mode_t(0o600))
        guard fd >= 0 else { throw Failure.refused("Could not exclusively create the staged copy.") }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var wrote: Stamp?
        defer {
            var latest = stat()
            let owned = wrote ?? (fstat(fd, &latest) == 0 ? Stamp(latest) : nil)
            if let owned, destination.sameDirectory(Stamp.at(folder)),
               stageID.sameDirectory(Stamp.at(stage)), Stamp.at(temp) == owned { _ = unlink(temp.path) }
            try? handle.close()
        }
        try handle.write(contentsOf: data)
        var info = stat()
        guard fstat(fd, &info) == 0 else { throw Failure.refused("Could not confirm the staged copy.") }
        let tempID = Stamp(info)
        wrote = tempID
        guard Stamp.at(temp) == tempID else { throw Failure.refused("The staged copy changed.") }
        let checked = try read(temp, expected: tempID)
        guard checked == data else { throw Failure.refused("The staged bytes no longer match the intended copy.") }
        let facts = try verified(checked, width: image.width, height: image.height)
        let base = (name as NSString).deletingPathExtension
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "\\", with: "_")
        let short = base.unicodeScalars.reduce(into: "") { partial, scalar in
            if partial.utf8.count + String(scalar).utf8.count <= 150, !CharacterSet.controlCharacters.contains(scalar) {
                partial.unicodeScalars.append(scalar)
            }
        }
        let prefix = short.isEmpty ? "Image" : short
        for index in 1...100 {
            try Task.checkCancellation()
            guard destination.sameDirectory(Stamp.at(folder)), stageID.sameDirectory(Stamp.at(stage)),
                  Stamp.at(temp) == tempID, stillCurrent() else {
                throw Failure.refused("The input, destination or staged copy changed; nothing was replaced.")
            }
            let suffix = index == 1 ? "" : "-\(index)"
            let url = folder.appendingPathComponent("\(prefix)-sharing\(suffix).png")
            do {
                try AOMFileSlot.nameNew(temp.path, url.path)
                return Output(url: url, facts: facts, bytes: checked.count)
            } catch let error as POSIXError where error.code == .EEXIST { continue }
        }
        throw Failure.refused("All available copy names are occupied. Choose another folder.")
    }
}
