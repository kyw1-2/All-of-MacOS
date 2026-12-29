import AOMCore
import CoreGraphics
import Vision

/// 9.6: where faces are in a picture, for covering them before it is shared.
/// Asks Vision for rectangles only, on this Mac: nobody is recognized, and
/// nothing is kept.
enum FaceFinder {
    /// Normalised boxes, bottom-left origin, as Vision gives them.
    static func faces(in image: CGImage) async throws -> [CGRect] {
        try await Task.detached(priority: .userInitiated) {
            var found = try rectangles(in: image)
            let size = CGSize(width: image.width, height: image.height)
            // A face in a video call is small on a whole screen: parts are looked at closely too.
            for part in parts(of: size) {
                guard let cut = image.cropping(to: part) else { continue }
                found += try rectangles(in: cut).map { box in
                    CGRect(x: (part.minX + box.minX * part.width) / size.width,
                           y: (size.height - part.maxY + box.minY * part.height) / size.height,
                           width: box.width * part.width / size.width, height: box.height * part.height / size.height)
                }
            }
            return merged(found)
        }.value
    }

    private static func rectangles(in image: CGImage) throws -> [CGRect] {
        let request = VNDetectFaceRectanglesRequest()
        try VNImageRequestHandler(cgImage: image).perform([request])
        return (request.results ?? []).map(\.boundingBox)
    }

    /// Pure: overlapping parts of a large picture (pixels, top-left origin);
    /// none of one that is looked at well as a whole.
    static func parts(of size: CGSize) -> [CGRect] {
        let side: CGFloat = 1400
        guard max(size.width, size.height) > side * 1.2 else { return [] }
        func starts(_ length: CGFloat) -> [(from: CGFloat, length: CGFloat)] {
            guard length > side else { return [(0, length)] }
            let count = min(4, Int(((length - side) / (side * 0.8)).rounded(.up)) + 1)
            let part = max(side, length / (1 + 0.8 * CGFloat(count - 1)))
            return (0..<count).map { ((length - part) * CGFloat($0) / CGFloat(max(1, count - 1)), part) }
        }
        return starts(size.height).flatMap { row in
            starts(size.width).map { CGRect(x: $0.from.rounded(.down), y: row.from.rounded(.down), width: $0.length.rounded(.up), height: row.length.rounded(.up)) }
        }
    }

    /// Pure: one box for each face that was found more than once.
    static func merged(_ boxes: [CGRect]) -> [CGRect] {
        func area(_ rect: CGRect) -> CGFloat { rect.isNull ? 0 : rect.width * rect.height }
        var kept: [CGRect] = []
        for box in boxes where area(box) > 0 {
            if let same = kept.firstIndex(where: { area($0.intersection(box)) > 0.4 * min(area($0), area(box)) }) {
                kept[same] = kept[same].union(box)
            } else { kept.append(box) }
        }
        return kept
    }

    /// Pure: what covers a face. Vision's box goes from the brows to the chin,
    /// and hair and ears tell who someone is too. Top-left origin.
    static func cover(_ face: CGRect, within size: CGSize) -> CGRect {
        CGRect(x: face.minX - face.width * 0.2, y: face.minY - face.height * 0.4,
               width: face.width * 1.4, height: face.height * 1.55)
            .intersection(CGRect(origin: .zero, size: size))
    }
}
