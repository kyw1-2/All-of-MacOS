import Foundation
import AppKit
import CoreGraphics
import CoreImage

// 7.27: split out of AnnotationDocument.swift (one type per file).

/// Where an added image goes relative to the current canvas
/// (CleanShot "Place on the right / left / top / bottom").
public enum AnnotationCombinePlacement: String, CaseIterable, Identifiable {
    case top, bottom, left, right
    public var id: String { rawValue }

    public var title: String { "Place on the \(rawValue)" }

    public var symbol: String {
        switch self {
        case .top: return "arrow.up"
        case .bottom: return "arrow.down"
        case .left: return "arrow.left"
        case .right: return "arrow.right"
        }
    }

    /// The drop zone for a pointer at `point` over a canvas of `size`: the
    /// nearest edge, measured relative to the canvas dimensions.
    public static func zone(for point: CGPoint, in size: CGSize) -> AnnotationCombinePlacement {
        guard size.width > 0, size.height > 0 else { return .bottom }
        let nx = min(max(point.x / size.width, 0), 1)
        let ny = min(max(point.y / size.height, 0), 1)
        let distances: [(AnnotationCombinePlacement, CGFloat)] = [
            (.top, ny), (.bottom, 1 - ny), (.left, nx), (.right, 1 - nx),
        ]
        // The centre of the canvas means "append below" (the classic behaviour).
        if abs(nx - 0.5) < 0.2 && abs(ny - 0.5) < 0.2 { return .bottom }
        return distances.min { $0.1 < $1.1 }!.0
    }
}
