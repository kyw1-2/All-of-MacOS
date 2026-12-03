import AppKit
import ImageIO
import UniformTypeIdentifiers

/// AOM-owned, versioned document. The original pixels and editable objects are
/// intentionally retained; use image export when sharing a flattened redaction.
extension AnnotationObject {
    public static func isValidRect(_ rect: CGRect) -> Bool {
        [rect.origin.x, rect.origin.y, rect.width, rect.height].allSatisfy { $0.isFinite && abs($0) <= 1_000_000 }
            && rect.width >= 0 && rect.height >= 0
    }

    /// 7.27: what a project file and the object clipboard both accept: finite
    /// geometry, bounded points, text and styles, valid text styles, rotation
    /// and image layers, and at most 280 MB of image layers in all. The
    /// clipboard checked less (negative sizes, any thickness or radius).
    public var isValidForImport: Bool {
        guard Self.isValidRect(rect), points.count <= 200_000, text.utf8.count <= 1_000_000,
              points.allSatisfy({ $0.x.isFinite && $0.y.isFinite && abs($0.x) <= 1_000_000 && abs($0.y) <= 1_000_000 }),
              [style.thickness, style.fontSize, style.pixelBlockSize, style.blurRadius, style.cornerRadius]
                .allSatisfy({ $0.isFinite && $0 >= 0 && $0 <= 10_000 }),
              style.opacity.isFinite, (0...1).contains(style.opacity), style.hasValidTextStyle else { return false }
        if let rotation, !(rotation.isFinite && abs(rotation) <= 100) { return false }
        if let image, !image.isValid { return false }
        return true
    }

    public static func areValidForImport(_ objects: [AnnotationObject]) -> Bool {
        let imageBytes = objects.reduce(0) { $0 + ($1.image?.pngData.count ?? 0) }
        return imageBytes <= 280_000_000 && objects.allSatisfy(\.isValidForImport)
    }
}

public struct AnnotationProject: Codable {
    public static let contentType = UTType(exportedAs: "com.kyw.allofmacos.annotation-project", conformingTo: .data)
    public var version: Int = 1
    public var imagePNG: Data
    public var scale: CGFloat
    public var crop: CGRect?
    public var objects: [AnnotationObject]
    public var background: AnnotationBackground

    public init(document: AnnotationDocument, scale: CGFloat) throws {
        guard let data = NSBitmapImageRep(cgImage: document.baseImage).representation(using: .png, properties: [:]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        imagePNG = data
        self.scale = scale
        crop = document.cropRect
        objects = document.objects
        background = document.background
    }

    public func write(to url: URL) throws {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        try encoder.encode(self).write(to: url, options: .atomic)
    }

    public static func read(from url: URL, thumbnailMaxPixelSize: Int? = nil) throws -> (AnnotationDocument, CGFloat) {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true, (values.fileSize ?? Int.max) <= 300_000_000 else {
            throw CocoaError(.fileReadTooLarge)
        }
        let project = try PropertyListDecoder().decode(Self.self, from: Data(contentsOf: url))
        guard project.version == 1, project.scale.isFinite, (0.25...8).contains(project.scale),
              project.objects.count <= 20_000,
              let source = CGImageSourceCreateWithData(project.imagePNG as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0, width <= 32768, height <= 32768,
              Int64(width) * Int64(height) <= 100_000_000 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        // 7.27: one rule set, shared with the object clipboard.
        guard project.crop.map(AnnotationObject.isValidRect) ?? true,
              AnnotationObject.areValidForImport(project.objects), project.background.isValid else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let image: CGImage
        let renderScale: CGFloat
        if let maximum = thumbnailMaxPixelSize {
            guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: min(1024, max(32, maximum)),
                kCGImageSourceShouldCacheImmediately: true
            ] as CFDictionary) else { throw CocoaError(.fileReadCorruptFile) }
            image = thumbnail
            renderScale = project.scale * min(CGFloat(image.width) / CGFloat(width), CGFloat(image.height) / CGFloat(height))
        } else {
            guard let original = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw CocoaError(.fileReadCorruptFile) }
            image = original
            renderScale = project.scale
        }
        var document = AnnotationDocument(baseImage: image)
        document.cropRect = project.crop.map { rect in
            CGRect(x: rect.minX * CGFloat(image.width) / CGFloat(width),
                   y: rect.minY * CGFloat(image.height) / CGFloat(height),
                   width: rect.width * CGFloat(image.width) / CGFloat(width),
                   height: rect.height * CGFloat(image.height) / CGFloat(height))
        }
        document.objects = project.objects
        document.background = project.background
        if let maximum = thumbnailMaxPixelSize {
            // Quick Look thumbnails: decode image layers small too, under a new
            // asset id so a full-size open in the same process never sees them.
            let side = min(1024, max(32, maximum))
            document.objects = document.objects.map { object in
                guard let payload = object.image, max(payload.pixelWidth, payload.pixelHeight) > side else { return object }
                var small = object
                small.image = payload.downsampled(maximumSide: side)
                return small
            }
        }
        if thumbnailMaxPixelSize != nil {
            let canvas = document.backgroundLayout(scale: renderScale).canvasSize
            guard canvas.width <= 4096, canvas.height <= 4096, canvas.width * canvas.height <= 4_194_304 else {
                throw CocoaError(.fileReadTooLarge)
            }
        }
        return (document, renderScale)
    }
}

public struct AnnotationStylePreset: Codable, Identifiable {
    public var id: UUID = UUID()
    public var name: String
    public var style: AnnotationStyle

    public static func load() -> [Self] {
        guard let data = UserDefaults.standard.data(forKey: "AOMAnnotationStylePresets") else { return [] }
        return (try? JSONDecoder().decode([Self].self, from: data)) ?? []
    }
    public static func save(_ presets: [Self]) {
        guard let data = try? JSONEncoder().encode(Array(presets.prefix(30))) else { return }
        UserDefaults.standard.set(data, forKey: "AOMAnnotationStylePresets")
    }

    public init(id: UUID = UUID(), name: String, style: AnnotationStyle) { self.id = id; self.name = name; self.style = style }
}
