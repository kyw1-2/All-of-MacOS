import Foundation
import CoreGraphics
import CoreImage
import AppKit
import AVFoundation
import ImageIO

/// The exported presentation is self-contained. Its adjacent local link lets
/// AOM reopen the untouched screen/camera/telemetry sources for later editing.
public enum AOMStudioSourceLink {
    public static func url(for movie: URL) -> URL { movie.appendingPathExtension("aom-source.json") }
    public static func write(presentation: URL, source: URL) throws {
        guard presentation.deletingLastPathComponent() == source.deletingLastPathComponent(), presentation != source else { throw CocoaError(.fileWriteInvalidFileName) }
        let target = url(for: presentation)
        let staged = AOMFileSlot(target).staged()
        defer { try? FileManager.default.removeItem(at: staged) }
        try JSONEncoder().encode(source.lastPathComponent).write(to: staged, options: .withoutOverwriting)
        do { try AOMFileSlot.nameNew(staged.path, target.path) }
        catch let error as POSIXError where error.code == .EEXIST {
            // The recording service also confirms the link after rendering.
            guard !AOMPathPolicy.isSymlink(target), resolve(presentation) == source else { throw error }
        }
    }
    public static func resolve(_ movie: URL) -> URL {
        guard let handle = try? FileHandle(forReadingFrom: url(for: movie)) else { return movie }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 4097), data.count <= 4096,
              let name = try? JSONDecoder().decode(String.self, from: data),
              !name.isEmpty, name == URL(fileURLWithPath: name).lastPathComponent,
              !name.contains("/"), !name.contains("\\"), name != movie.lastPathComponent else { return movie }
        let original = movie.deletingLastPathComponent().appendingPathComponent(name)
        guard original.pathExtension.lowercased() == "mp4", FileManager.default.isReadableFile(atPath: original.path) else { return movie }
        return original
    }
}
