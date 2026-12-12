import AOMTextProcessing

// The engine takes values. Only the app knows about shared preferences.
extension TextRecognitionOptions {
    static func fromSettings(_ settings: TextCaptureSettings = .shared, keepsLineBreaks: Bool? = nil) -> Self {
        var options = TextRecognitionOptions()
        options.languages = settings.recognitionLanguages
        options.keepsLineBreaks = keepsLineBreaks ?? settings.keepsLineBreaks
        options.joinsHyphenatedWords = settings.joinsHyphenatedWords
        options.usesLanguageCorrection = settings.usesLanguageCorrection
        options.customWords = settings.customWords
        options.engine = settings.engine
        options.prefersSpeed = settings.prefersFastRecognition
        return options
    }
}
