import Foundation
import CoreGraphics
import CoreImage
import Vision
import VisionKit
import NaturalLanguage

// 7.27: split out of TextCaptureEngine.swift (one type per file).

public struct OCRPass: Equatable {
    public var label: String
    /// nil for script-agnostic passes (automatic detection, inverted).
    public var group: TextScriptGroup?
    public var observations: [OCRPassObservation]

    public var text: String { observations.map(\.text).joined(separator: "\n") }

    public init(label: String, group: TextScriptGroup? = nil, observations: [OCRPassObservation]) {
        self.label = label; self.group = group; self.observations = observations
    }
}
