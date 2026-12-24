import Foundation
import ImageIO
import UniformTypeIdentifiers

/// 9.4: a copied picture as a file: in which format, and under which name. Pure.
public enum PastedPicture {
    /// Written as they were copied, the best first; anything else becomes a PNG.
    static let kept: [(type: String, fileExtension: String)] = [
        ("com.compuserve.gif", "gif"), ("public.svg-image", "svg"), ("public.heic", "heic"), ("public.jpeg", "jpg"),
        ("public.png", "png"), ("org.webmproject.webp", "webp"), ("com.adobe.pdf", "pdf")
    ]
    static let converted = ["public.tiff", "com.microsoft.bmp", "NSTIFFPboardType"]

    /// Which of the pasteboard's types to write; nil: there is no picture.
    /// Files come first: they are the Finder's to paste.
    public static func choice(of types: [String]) -> (type: String, fileExtension: String)? {
        guard !types.contains("public.file-url"), !types.contains("NSFilenamesPboardType") else { return nil }
        // An app that offers a drawing also as PDF or SVG means the picture first.
        if let first = types.compactMap({ type in kept.first { $0.type == type } }).first(where: { $0.fileExtension != "pdf" }) { return first }
        if let bitmap = types.first(where: converted.contains) { return (bitmap, "png") }
        return types.contains("com.adobe.pdf") ? ("com.adobe.pdf", "pdf") : nil
    }

    /// Text beside it: the picture may not be what is meant.
    public static func hasWords(_ types: [String]) -> Bool {
        types.contains { ["public.utf8-plain-text", "NSStringPboardType", "public.rtf"].contains($0) }
    }

    /// The bytes for the file: `data` itself, or as PNG.
    public static func bytes(_ data: Data, type: String) -> Data? {
        guard converted.contains(type) else { return data }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let out = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, CGImageSourceCopyPropertiesAtIndex(source, 0, nil))
        return CGImageDestinationFinalize(destination) ? out as Data : nil
    }

    /// "Pasted Image 2026-12-24 at 20.31.05.png"
    public static func name(at time: Date, fileExtension: String, timeZone: TimeZone = .current) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = timeZone
        format.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        return "Pasted Image \(format.string(from: time)).\(fileExtension)"
    }
}
