import Foundation
import CoreGraphics
import CoreImage
import Vision
import VisionKit
import NaturalLanguage

// 7.27: split out of TextCaptureEngine.swift (one type per file).

public struct TextCaptureBarcode: Equatable, Hashable {
    public var payload: String
    public var symbology: String

    public init(payload: String, symbology: String) { self.payload = payload; self.symbology = symbology }
}
