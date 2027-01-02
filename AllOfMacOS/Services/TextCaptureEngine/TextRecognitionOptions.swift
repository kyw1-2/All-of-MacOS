import Foundation
import CoreGraphics
import CoreImage
import Vision
import VisionKit
import NaturalLanguage

/// Per-capture recognition options. `fromSettings` mirrors the user's
/// Text Recognition preferences.
struct TextRecognitionOptions: Hashable {
    /// Explicit language priority (Vision codes). Empty uses the settings.
    var languages: [String] = []
    /// Instant Live Text needs the actual preferences, not the full list of
    /// every language Vision supports used for the detailed fallback.
    var instantPreferredLanguages: [String]? = nil
    var keepsLineBreaks = true
    var joinsHyphenatedWords = true
    var usesLanguageCorrection = true
    var customWords: [String] = []
    var engine: TextRecognitionEngineMode = .automatic
    var detectsColumns = true
    /// Upscale small text and add an inverted pass for dark captures.
    var preprocesses = true
    var maximumScriptPasses = 4
    /// TextSniper-style instant path: one accurate Vision pass with the
    /// user's own languages. The multi-pass voting pipeline only runs when
    /// that pass is empty, low-confidence or sees a script it cannot read.
    var prefersSpeed = true
    /// 9.2: the instant pass's word is enough when it sees no text at all.
    /// For indexing: most copied pictures have none, and each took every pass
    /// there is to find that out. Someone who asks for the text of a place
    /// gets them all.
    var trustsNothingFound = false
    /// 9.2: nobody waits for it, so it leaves the fast cores to those who are
    /// waited for.
    var isBackground = false

    static func fromSettings(_ settings: TextCaptureSettings = .shared, keepsLineBreaks: Bool? = nil) -> Self {
        var options = TextRecognitionOptions()
        options.languages = settings.recognitionLanguages
        options.instantPreferredLanguages = settings.usesAutomaticLanguages ? Locale.preferredLanguages : settings.selectedLanguages
        options.keepsLineBreaks = keepsLineBreaks ?? settings.keepsLineBreaks
        options.joinsHyphenatedWords = settings.joinsHyphenatedWords
        options.usesLanguageCorrection = settings.usesLanguageCorrection
        options.customWords = settings.customWords
        options.engine = settings.engine
        options.prefersSpeed = settings.prefersFastRecognition
        return options
    }
}
