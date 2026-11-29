import Foundation
import CoreGraphics
import CoreImage
import AppKit
import AVFoundation
import ImageIO

// 7.27: split out of AOMStudioRenderer.swift (one type per file).

struct AOMStudioProject: Codable {
    var version = 1
    var sourceName: String
    var sourceBytes: Int
    var sourceDuration: Double
    var clips: [AOMStudioClip]
    var settings: AOMStudioSettings
    var muteAudio = false
    static func url(for source: URL) -> URL { source.appendingPathExtension("aom-studio.json") }
    /// The project embeds the whole input track (up to ~16 MB for a long,
    /// busy recording) plus edits. Reading used to stop at 16 MB while
    /// writing had no bound, so a long take's project was saved but silently
    /// never restored.
    static let maximumBytes = 40_000_000
    func write(for source: URL) throws {
        guard settings.isValid, sourceDuration.isFinite, sourceDuration > 0, clips.count <= 1000, !clips.isEmpty, clips.allSatisfy({ $0.isValid(duration: sourceDuration) }) else { throw CocoaError(.fileWriteInvalidFileName) }
        let data = try JSONEncoder().encode(self)
        guard data.count <= Self.maximumBytes else { throw AOMCursorTrack.Failure.tooLarge(bytes: data.count) }
        try data.write(to: Self.url(for: source), options: .atomic)
    }
    static func read(for source: URL, duration: Double) -> Self? {
        guard let handle = try? FileHandle(forReadingFrom: url(for: source)) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: maximumBytes + 1), data.count <= maximumBytes,
              let project = try? JSONDecoder().decode(Self.self, from: data), project.version == 1, project.settings.isValid,
              project.sourceName == source.lastPathComponent,
              project.sourceBytes == (try? source.resourceValues(forKeys: [.fileSizeKey]).fileSize),
              abs(project.sourceDuration - duration) < 0.1, !project.clips.isEmpty,
              project.clips.count <= 1000, project.clips.allSatisfy({ $0.isValid(duration: duration) }) else { return nil }
        return project
    }
}
