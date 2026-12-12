import Foundation
import CoreGraphics
import CoreImage
import Vision
import VisionKit
import NaturalLanguage

// 7.27: split out of TextCaptureEngine.swift (one type per file).

public struct OCRPassObservation: Equatable {
    public var text: String
    public var box: CGRect
    public var confidence: Float
    public var tokens: [OCRToken]

    public init(text: String, box: CGRect, confidence: Float, tokens: [OCRToken]) {
        self.text = text; self.box = box; self.confidence = confidence; self.tokens = tokens
    }
}
