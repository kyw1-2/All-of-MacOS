import Foundation
import CoreGraphics
import CoreImage
import Vision
import VisionKit
import NaturalLanguage

// 7.27: split out of TextCaptureEngine.swift (one type per file).

public struct OCRToken: Equatable {
    public var text: String
    /// Pixels, top-left origin.
    public var box: CGRect
    /// Whether the source string had whitespace right before this token.
    public var leadingSpace = false

    public init(text: String, box: CGRect, leadingSpace: Bool = false) {
        self.text = text; self.box = box; self.leadingSpace = leadingSpace
    }
}
