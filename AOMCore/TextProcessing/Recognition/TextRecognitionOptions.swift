import Foundation

/// Which recogniser Capture Text uses.
package enum TextRecognitionEngineMode: String, CaseIterable, Identifiable {
    /// Vision multi-pass per script group, cross-checked by Live Text.
    case automatic
    /// VisionKit Live Text transcript first (TextSniper's CJK path).
    case liveText
    /// Vision only (no VisionKit).
    case vision

    package var id: String { rawValue }

    package var displayName: String {
        switch self {
        case .automatic: return "Automatic (Vision + Live Text)"
        case .liveText: return "Live Text"
        case .vision: return "Vision"
        }
    }
}

/// The app snapshots the user's preferences before starting a capture.
package struct TextRecognitionOptions: Equatable {
    /// Explicit language priority (Vision codes). Empty uses the settings.
    package var languages: [String] = []
    package var keepsLineBreaks = true
    package var joinsHyphenatedWords = true
    package var usesLanguageCorrection = true
    package var customWords: [String] = []
    package var engine: TextRecognitionEngineMode = .automatic
    package var detectsColumns = true
    /// Upscale small text and add an inverted pass for dark captures.
    package var preprocesses = true
    package var maximumScriptPasses = 4
    /// TextSniper-style instant path: one accurate Vision pass with the
    /// user's own languages. The multi-pass voting pipeline only runs when
    /// that pass is empty, low-confidence or sees a script it cannot read.
    package var prefersSpeed = true

    package init() {}
}
