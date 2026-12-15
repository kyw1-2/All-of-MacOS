import AppKit
import Darwin
import ImageIO
import UniformTypeIdentifiers

public enum AOMSharedImageStaging {
    public static let extensionBundleID = "com.kyw.allofmacos.annotationshare"

    /// 7.27.1: the one staging folder, shared by the Share extension (which
    /// writes it) and the app (which opens only files from it). Built from the
    /// account's real home, which `getpwuid` reports even inside the sandbox
    /// (where `NSHomeDirectory()` is the container itself), so both sides name
    /// the same path: the extension's container `Data/tmp`.
    public static var directory: URL {
        let home = getpwuid(getuid()).flatMap { $0.pointee.pw_dir.map { String(cString: $0) } }
            ?? NSHomeDirectoryForUser(NSUserName()) ?? NSHomeDirectory()
        return URL(fileURLWithPath: home, isDirectory: true)
            .appendingPathComponent("Library/Containers/\(extensionBundleID)/Data/tmp/AOMSharedImages", isDirectory: true)
    }

    /// One batch per share, including retries with a different provider type.
    /// Only this request's files are rolled back. Handed-off files live until
    /// a later request finds our matching receipt at least a day old.
    final class Request {
        private let directory: URL
        private let folder: FileHandle
        private var made: [Receipt] = []
        private static let attribute = "com.kyw.allofmacos.annotationshare.handed-off-v2"

        init(directory: URL = AOMSharedImageStaging.directory, now: Date = Date()) throws {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            let fd = Darwin.open(directory.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard fd >= 0 else { throw CocoaError(.fileWriteNoPermission) }
            self.directory = directory
            self.folder = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            var info = stat()
            guard fstat(fd, &info) == 0, info.st_uid == geteuid(), info.st_mode & 0o022 == 0 else {
                throw CocoaError(.fileWriteNoPermission)
            }
            expire(before: now.addingTimeInterval(-86_400))
        }

        deinit { cancel() }

        func cancel() {
            for receipt in made { remove(receipt) }
            made.removeAll()
        }

        /// Recheck the whole batch before exposing any paths. A failed open
        /// must not leave a partial batch for the app, or lose its receipts.
        func handOff(at date: Date? = nil, _ open: ([URL]) -> Bool) throws {
            var pinned = stat(), live = stat()
            guard !made.isEmpty, fstat(folder.fileDescriptor, &pinned) == 0,
                  lstat(directory.path, &live) == 0, pinned.st_dev == live.st_dev, pinned.st_ino == live.st_ino,
                  made.allSatisfy(matches), open(made.map { directory.appendingPathComponent($0.name) })
            else { throw CocoaError(.fileNoSuchFile) }
            // A pending provider can outlive the expiry interval. Other
            // extension processes cannot expire the file until open succeeds.
            // Once accepted, a missing receipt must never roll it back.
            let accepted = made
            made.removeAll()
            let completed = (date ?? Date()).timeIntervalSince1970
            for receipt in accepted { markAccepted(receipt, at: completed) }
        }

        /// Validate image bytes rather than trusting provider filenames. Some
        /// valid providers return an extensionless NSURL even for PNG.
        func stage(_ item: NSSecureCoding) throws -> URL? {
            let file = (item as? URL) ?? (item as? Data).flatMap { URL(dataRepresentation: $0, relativeTo: nil) }
            if let file, file.isFileURL {
                let scoped = file.startAccessingSecurityScopedResource()
                defer { if scoped { file.stopAccessingSecurityScopedResource() } }
                let fd = Darwin.open(file.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
                guard fd >= 0 else { throw CocoaError(.fileReadNoPermission) }
                let input = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
                var info = stat()
                guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
                      info.st_size > 0, info.st_size <= 200_000_000,
                      let ext = Self.imageExtension(input, size: info.st_size) else { return nil }
                return try write(ext: ext) { output in
                    // Preserve image bytes and extended attributes (including
                    // quarantine), not the provider's file permissions or age.
                    var final = stat()
                    guard fcopyfile(input.fileDescriptor, output.fileDescriptor, nil,
                                    copyfile_flags_t(COPYFILE_DATA | COPYFILE_XATTR)) == 0,
                          fstat(input.fileDescriptor, &final) == 0, final.st_size == info.st_size,
                          final.st_mtimespec.tv_sec == info.st_mtimespec.tv_sec,
                          final.st_mtimespec.tv_nsec == info.st_mtimespec.tv_nsec,
                          final.st_ctimespec.tv_sec == info.st_ctimespec.tv_sec,
                          final.st_ctimespec.tv_nsec == info.st_ctimespec.tv_nsec
                    else { throw CocoaError(.fileWriteUnknown) }
                }
            }
            let data = (item as? Data) ?? (item as? NSImage)?.tiffRepresentation
            guard let data, data.count <= 200_000_000,
                  let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
                  let ext = validatedExtension(source) else { return nil }
            return try write(ext: ext) { try $0.write(contentsOf: data) }
        }

        /// Inspect the same file description that fcopyfile will consume.
        /// Positional reads leave its copy offset at zero and avoid buffering
        /// a provider's entire image just to determine its type and dimensions.
        private static func imageExtension(_ file: FileHandle, size: off_t) -> String? {
            let retained = Unmanaged.passRetained(file)
            var callbacks = CGDataProviderDirectCallbacks(
                version: 0, getBytePointer: nil, releaseBytePointer: nil,
                getBytesAtPosition: { context, bytes, offset, count in
                    guard let context else { return 0 }
                    let fd = Unmanaged<FileHandle>.fromOpaque(context).takeUnretainedValue().fileDescriptor
                    var total = 0
                    while total < count {
                        let n = pread(fd, bytes.advanced(by: total), count - total, offset + off_t(total))
                        if n < 0 && errno == EINTR { continue }
                        guard n > 0 else { break }
                        total += n
                    }
                    return total
                }, releaseInfo: { context in
                    if let context { Unmanaged<FileHandle>.fromOpaque(context).release() }
                })
            guard let provider = CGDataProvider(directInfo: retained.toOpaque(), size: size, callbacks: &callbacks) else {
                retained.release()
                return nil
            }
            let options = [kCGImageSourceShouldCache: false] as CFDictionary
            guard let source = CGImageSourceCreateWithDataProvider(provider, options) else { return nil }
            return AOMSharedImageStaging.validatedExtension(source)
        }

        private func write(ext: String, body: (FileHandle) throws -> Void) throws -> URL {
            guard !ext.isEmpty, !ext.contains("/"), !ext.contains("\0") else { throw CocoaError(.fileWriteInvalidFileName) }
            let name = UUID().uuidString + "." + ext
            let fd = openat(folder.fileDescriptor, name, O_RDWR | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, mode_t(0o600))
            guard fd >= 0 else { throw CocoaError(.fileWriteNoPermission) }
            let output = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            defer { try? output.close() }
            var info = stat()
            do {
                try body(output)
                guard fstat(fd, &info) == 0, info.st_size > 0, info.st_size <= 200_000_000,
                      let receipt = Receipt(name, info), matches(receipt) else { throw CocoaError(.fileWriteUnknown) }
                made.append(receipt)
                return directory.appendingPathComponent(name)
            } catch {
                if fstat(fd, &info) == 0, let receipt = Receipt(name, info) { remove(receipt) }
                throw error
            }
        }

        /// A copied marker, a hard link and an edited or replaced file are not
        /// the item we wrote. Never recurse into a directory or follow a link.
        private struct Receipt: Equatable {
            let name: String
            let stamp: Data

            init?(_ name: String, _ info: stat) {
                guard info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1, info.st_uid == geteuid() else { return nil }
                self.name = name
                let born = info.st_birthtimespec, changed = info.st_mtimespec
                let key = "\(name):\(info.st_dev):\(info.st_ino):\(born.tv_sec):\(born.tv_nsec)"
                stamp = Data("\(key):\(info.st_size):\(changed.tv_sec):\(changed.tv_nsec)".utf8)
            }
        }

        private func matches(_ receipt: Receipt) -> Bool {
            var info = stat()
            return fstatat(folder.fileDescriptor, receipt.name, &info, AT_SYMLINK_NOFOLLOW) == 0
                && Receipt(receipt.name, info) == receipt
        }

        private func remove(_ receipt: Receipt) {
            guard matches(receipt) else { return }
            _ = unlinkat(folder.fileDescriptor, receipt.name, 0)
        }

        private func markAccepted(_ receipt: Receipt, at completed: TimeInterval) {
            let fd = openat(folder.fileDescriptor, receipt.name, O_RDWR | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
            guard fd >= 0 else { return }
            defer { _ = Darwin.close(fd) }
            var info = stat()
            guard fstat(fd, &info) == 0, Receipt(receipt.name, info) == receipt, matches(receipt) else { return }
            var time = completed.bitPattern.bigEndian
            let stamp = withUnsafeBytes(of: &time) { receipt.stamp + Data($0) }
            // Some volumes cannot store attributes. In that case leave this
            // handed-off file to the system's temporary directory policy.
            _ = stamp.withUnsafeBytes { fsetxattr(fd, Self.attribute, $0.baseAddress, $0.count, 0, 0) }
        }

        private func expire(before cutoff: Date) {
            let root = folder.fileDescriptor
            for name in (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? [] {
                var info = stat()
                guard UUID(uuidString: (name as NSString).deletingPathExtension) != nil,
                      fstatat(root, name, &info, AT_SYMLINK_NOFOLLOW) == 0,
                      TimeInterval(info.st_birthtimespec.tv_sec) <= cutoff.timeIntervalSince1970,
                      let receipt = Receipt(name, info) else { continue }
                let fd = openat(root, name, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
                guard fd >= 0 else { continue }
                defer { _ = Darwin.close(fd) }
                guard fstat(fd, &info) == 0, Receipt(name, info) == receipt else { continue }
                var stamp = Data(count: receipt.stamp.count + MemoryLayout<UInt64>.size)
                let count = stamp.withUnsafeMutableBytes { fgetxattr(fd, Self.attribute, $0.baseAddress, $0.count, 0, 0) }
                guard count == stamp.count, stamp.starts(with: receipt.stamp) else { continue }
                let bits = stamp.suffix(MemoryLayout<UInt64>.size).reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
                let completed = TimeInterval(bitPattern: bits)
                if completed.isFinite, completed > 0, completed <= cutoff.timeIntervalSince1970 { remove(receipt) }
            }
        }
    }

    /// Single-item callers use the same validation and ownership policy.
    public static func stage(_ item: NSSecureCoding, in directory: URL) throws -> URL? {
        let request = try Request(directory: directory)
        guard let file = try request.stage(item) else { return nil }
        try request.handOff { _ in true }
        return file
    }

    private static func validatedExtension(_ source: CGImageSource) -> String? {
        guard let raw = CGImageSourceGetType(source), let type = UTType(raw as String), type.conforms(to: .image),
              let ext = type.preferredFilenameExtension,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0, width <= 32768, height <= 32768,
              Int64(width) * Int64(height) <= 100_000_000 else { return nil }
        return ext
    }
}
