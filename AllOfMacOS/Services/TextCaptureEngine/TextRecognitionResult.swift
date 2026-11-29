import Foundation
import CoreGraphics
import CoreImage
import Vision
import VisionKit
import NaturalLanguage

// 7.27: split out of TextCaptureEngine.swift (one type per file).

struct TextRecognitionResult {
    var text: String
    /// Fused line segments in the original image's pixels, top-left origin.
    var lines: [TextLayoutLine]
    var imageSize: CGSize
    /// BCP-47 code of the dominant language (NaturalLanguage), if any.
    var detectedLanguage: String?
    var passCount: Int
    var usedLiveText: Bool
    var upscale: CGFloat
    var inverted: Bool
    var liveTextTranscript: String?

    var isEmpty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    static func empty(_ size: CGSize) -> Self {
        .init(text: "", lines: [], imageSize: size, detectedLanguage: nil, passCount: 0,
              usedLiveText: false, upscale: 1, inverted: false, liveTextTranscript: nil)
    }
}
