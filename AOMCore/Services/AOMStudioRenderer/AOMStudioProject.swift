import Foundation

public struct AOMStudioProject: Codable, Equatable {
    public var version = 1
    public var sourceName: String
    public var sourceBytes: Int
    public var sourceDuration: Double
    public var clips: [AOMStudioClip]
    public var settings: AOMStudioSettings
    public var muteAudio = false
    public static func url(for source: URL) -> URL { source.appendingPathExtension("aom-studio.json") }
    /// The project embeds the whole input track (up to ~16 MB for a long,
    /// busy recording) plus edits. Reading used to stop at 16 MB while
    /// writing had no bound, so a long take's project was saved but silently
    /// never restored.
    public static let maximumBytes = 40_000_000
    func validate(for source: URL, bytes: Int, duration: Double) throws {
        guard version == 1 else { throw AOMStudioProjectFile.Problem.incompatible }
        guard sourceName == source.lastPathComponent, sourceBytes == bytes,
              abs(sourceDuration - duration) < 0.1 else { throw AOMStudioProjectFile.Problem.differentRecording }
        guard settings.isValid, duration.isFinite, duration > 0, sourceDuration.isFinite, sourceDuration > 0,
              !clips.isEmpty, clips.count <= 1000,
              clips.allSatisfy({ $0.isValid(duration: min(duration, sourceDuration)) }) else {
            throw AOMStudioProjectFile.Problem.invalid
        }
    }

    public func write(for source: URL) throws {
        var file = AOMStudioProjectFile.open(for: source, duration: sourceDuration).file
        try file.save(self)
    }

    public static func read(for source: URL, duration: Double) -> Self? {
        AOMStudioProjectFile.open(for: source, duration: duration).project
    }

    public init(version: Int = 1, sourceName: String, sourceBytes: Int, sourceDuration: Double, clips: [AOMStudioClip],
                settings: AOMStudioSettings, muteAudio: Bool = false) {
        self.version = version; self.sourceName = sourceName; self.sourceBytes = sourceBytes
        self.sourceDuration = sourceDuration; self.clips = clips; self.settings = settings; self.muteAudio = muteAudio
    }
}
