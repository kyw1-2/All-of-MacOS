import Foundation
import CoreGraphics
import CoreImage
import Vision
import VisionKit
import NaturalLanguage

// 7.27: split out of TextCaptureEngine.swift (one type per file).

struct TextCaptureBarcode: Equatable, Hashable {
    var payload: String
    var symbology: String
}
