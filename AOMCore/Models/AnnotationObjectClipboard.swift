import AppKit

/// Annotation object copy & paste (CleanShot "Copy Object to Clipboard").
///
/// The pasteboard gets an AOM-private JSON payload (so objects paste back as
/// editable objects, including into another editor window) plus a PNG of the
/// rendered objects for other apps.
public enum AnnotationObjectClipboard {
    public static let pasteboardType = NSPasteboard.PasteboardType("com.kyw.allofmacos.annotation-objects")
    public static let maximumObjects = 500
    /// Each successive paste of the same clipboard contents moves this much further.
    public static let pasteStep: CGFloat = 10

    public struct Payload: Codable, Equatable {
        public var version = 1
        public var objects: [AnnotationObject]
    }

    /// What is read back; more isn't written (9.6.2). It was, as copied, and
    /// was pasted as one flat picture.
    static let maximumBytes = 20_000_000

    @discardableResult
    public static func write(_ objects: [AnnotationObject], image: CGImage?, scale: CGFloat,
                      to pasteboard: NSPasteboard = .general) -> Bool {
        guard !objects.isEmpty, objects.count <= maximumObjects,
              let data = try? JSONEncoder().encode(Payload(objects: objects)), data.count <= maximumBytes else { return false }
        pasteboard.clearContents()
        var types: [NSPasteboard.PasteboardType] = [pasteboardType]
        let png = image.flatMap { image -> Data? in
            let rep = NSBitmapImageRep(cgImage: image)
            rep.size = NSSize(width: CGFloat(image.width) / max(1, scale), height: CGFloat(image.height) / max(1, scale))
            return rep.representation(using: .png, properties: [:])
        }
        if png != nil { types.append(.png) }
        pasteboard.declareTypes(types, owner: nil)
        var ok = pasteboard.setData(data, forType: pasteboardType)
        if let png { ok = pasteboard.setData(png, forType: .png) && ok }
        return ok
    }

    /// Validated objects from the pasteboard, or nil when there are none.
    public static func read(from pasteboard: NSPasteboard = .general) -> [AnnotationObject]? {
        guard let data = pasteboard.data(forType: pasteboardType), data.count <= maximumBytes,
              let payload = try? JSONDecoder().decode(Payload.self, from: data),
              payload.version == 1, !payload.objects.isEmpty, payload.objects.count <= maximumObjects else {
            return nil
        }
        // 7.27: the project file's rules (it checked less: negative sizes,
        // unbounded radii and thickness, no total for image layers).
        let valid = AnnotationObject.areValidForImport(payload.objects)
        return valid ? payload.objects : nil
    }

}
