import Foundation
import CoreGraphics
import CoreImage
import Vision
import VisionKit
import NaturalLanguage

// 7.27: split out of TextCaptureEngine.swift (one type per file).

struct OCRPass: Equatable {
    var label: String
    /// nil for script-agnostic passes (automatic detection, inverted).
    var group: TextScriptGroup?
    var observations: [OCRPassObservation]

    var text: String { observations.map(\.text).joined(separator: "\n") }
}
