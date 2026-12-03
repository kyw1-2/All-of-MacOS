import Foundation
import CoreGraphics
import CoreImage
import Vision
import VisionKit
import NaturalLanguage

// 7.27: split out of TextCaptureEngine.swift (one type per file).

public struct TextRecognitionResult {
    public var text: String
    /// Fused line segments in the original image's pixels, top-left origin.
    public var lines: [TextLayoutLine]
    public var imageSize: CGSize
    /// BCP-47 code of the dominant language (NaturalLanguage), if any.
    public var detectedLanguage: String?
    public var passCount: Int
    public var usedLiveText: Bool
    public var upscale: CGFloat
    public var inverted: Bool
    public var liveTextTranscript: String?

    public static func empty(_ size: CGSize) -> Self {
        .init(text: "", lines: [], imageSize: size, detectedLanguage: nil, passCount: 0,
              usedLiveText: false, upscale: 1, inverted: false, liveTextTranscript: nil)
    }

    public init(text: String, lines: [TextLayoutLine], imageSize: CGSize, detectedLanguage: String? = nil,
                passCount: Int, usedLiveText: Bool, upscale: CGFloat, inverted: Bool,
                liveTextTranscript: String? = nil) {
        self.text = text; self.lines = lines; self.imageSize = imageSize; self.detectedLanguage = detectedLanguage
        self.passCount = passCount; self.usedLiveText = usedLiveText; self.upscale = upscale; self.inverted = inverted
        self.liveTextTranscript = liveTextTranscript
    }
}
