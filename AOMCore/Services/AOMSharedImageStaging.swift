import AppKit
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

    /// Validate image bytes rather than trusting provider filenames. Some valid
    /// providers return an extensionless NSURL even when PNG was requested.
    public static func stage(_ item: NSSecureCoding, in directory: URL) throws -> URL? {
        let file = (item as? URL) ?? (item as? Data).flatMap { URL(dataRepresentation: $0, relativeTo: nil) }
        if let file, file.isFileURL {
            let scoped = file.startAccessingSecurityScopedResource()
            defer { if scoped { file.stopAccessingSecurityScopedResource() } }
            let values = try file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard values.isRegularFile == true, (values.fileSize ?? Int.max) <= 200_000_000,
                  let source = CGImageSourceCreateWithURL(file as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
                  let ext = validatedExtension(source) else { return nil }
            let target = directory.appendingPathComponent(UUID().uuidString).appendingPathExtension(ext)
            try FileManager.default.copyItem(at: file, to: target)
            return target
        }
        let data = (item as? Data) ?? (item as? NSImage)?.tiffRepresentation
        guard let data, data.count <= 200_000_000,
              let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let ext = validatedExtension(source) else { return nil }
        let target = directory.appendingPathComponent(UUID().uuidString).appendingPathExtension(ext)
        try data.write(to: target, options: .withoutOverwriting)
        return target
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
