import Foundation
import CoreGraphics
import CoreImage
import Vision
import VisionKit
import NaturalLanguage

// 7.27: split out of TextCaptureEngine.swift (one type per file).

struct OCRToken: Equatable {
    var text: String
    /// Pixels, top-left origin.
    var box: CGRect
    /// Whether the source string had whitespace right before this token.
    var leadingSpace = false
}
