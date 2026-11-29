import Foundation
import CoreGraphics
import CoreImage
import Vision
import VisionKit
import NaturalLanguage

// 7.27: split out of TextCaptureEngine.swift (one type per file).

struct OCRPassObservation: Equatable {
    var text: String
    var box: CGRect
    var confidence: Float
    var tokens: [OCRToken]
}
