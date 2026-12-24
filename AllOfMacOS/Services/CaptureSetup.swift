import AOMCore
import Foundation

/// 9.4 (U12): three common kinds of recording, each a handful of the settings
/// under them. What would change is shown before it does.
enum CaptureSetup: String, CaseIterable, Identifiable {
    case lecture, bugReport, shortGIF
    var id: String { rawValue }

    var title: String {
        switch self {
        case .lecture: "Lecture"
        case .bugReport: "Bug Report"
        case .shortGIF: "Short GIF"
        }
    }

    var detail: String {
        switch self {
        case .lecture: "You and the screen, with your voice"
        case .bugReport: "Every click and key, in a small file"
        case .shortGIF: "A few seconds that play anywhere"
        }
    }

    var symbol: String {
        switch self {
        case .lecture: "person.crop.rectangle"
        case .bugReport: "ladybug"
        case .shortGIF: "photo.stack"
        }
    }

    /// One setting of a setup.
    struct Part {
        let title: String
        let stored: SettingStored
        let value: Any
    }

    struct Change: Equatable, Identifiable {
        let title: String
        let before: String
        let after: String
        var id: String { title }
    }

    private static let formats = [(label: "MP4", value: "mp4"), (label: "GIF", value: "gif")]
    private static let audio = RecordingAudioSource.allCases.map { (label: $0.displayName, value: $0.rawValue) }

    var parts: [Part] {
        let gif = self == .shortGIF
        var parts = [
            Part(title: "Recording format", stored: .text(CaptureSettings.PreferenceKey.recordingOutputFormat, "mp4", Self.formats), value: gif ? "gif" : "mp4"),
            gif ? Part(title: "GIF frame rate", stored: .number(CaptureSettings.PreferenceKey.recordingGIFFPS, 10), value: 15)
                : Part(title: "Frame rate", stored: .number("AOMCaptureRecordingFPS", 30), value: 30),
            Part(title: "Audio source", stored: .text("AOMCaptureRecordingAudioSource", RecordingAudioSource.off.rawValue, Self.audio),
                 value: (self == .lecture ? RecordingAudioSource.computerAndMicrophone : .off).rawValue),
            Part(title: "Camera overlay", stored: .flag(CaptureSettings.PreferenceKey.recordingCameraOverlay), value: self == .lecture),
            Part(title: "Show mouse clicks", stored: .flag("AOMCaptureRecordingClickIndicators"), value: true),
            Part(title: "Show keystrokes", stored: .flag(CaptureSettings.PreferenceKey.recordingKeystrokeOverlay), value: !gif),
            Part(title: "Scale Retina videos to 1x", stored: .flag(CaptureSettings.RecordingKey.scalesTo1x), value: self != .lecture),
        ]
        if self == .lecture {
            parts.append(Part(title: "Highlight cursor", stored: .flag(CaptureSettings.RecordingKey.cursorHighlight), value: true))
        }
        return parts
    }

    /// What applying it would change, in words; empty when all is so already.
    func changes(in defaults: UserDefaults = .standard) -> [Change] {
        parts.compactMap { part in
            let before = part.stored.words(defaults.object(forKey: part.stored.key)) ?? "Another value"
            let after = part.stored.words(part.value) ?? ""
            return before == after ? nil : Change(title: part.title, before: before, after: after)
        }
    }

    /// Applies it; returns what was there, for `putBack`.
    @discardableResult
    func apply(to defaults: UserDefaults = .standard) -> [String: Any?] {
        var before: [String: Any?] = [:]
        for part in parts where part.stored.words(defaults.object(forKey: part.stored.key)) != part.stored.words(part.value) {
            before.updateValue(defaults.object(forKey: part.stored.key), forKey: part.stored.key)
            defaults.set(part.value, forKey: part.stored.key)
        }
        return before
    }

    static func putBack(_ before: [String: Any?], in defaults: UserDefaults = .standard) {
        for (key, value) in before {
            if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
        }
    }
}
