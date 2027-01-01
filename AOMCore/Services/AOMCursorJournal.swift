import Darwin
import Foundation

/// What a recording has of its pointer, clicks and keys until now, in case it
/// is interrupted: every two seconds what is new is added as one line.
///
/// 9.2: the whole track, up to 16 MB for a long recording, was encoded and
/// written anew each time. The track itself is written once, at the end.
public final class AOMCursorJournal: Sendable {
    public static func url(for movie: URL) -> URL { movie.appendingPathExtension("aom-cursor.jsonl") }

    private let movie: URL
    private let file = AOMLocked<FileHandle?>(nil)

    public init(movie: URL) { self.movie = movie }

    deinit { file.withValue { try? $0?.close() } }

    /// Claim the file and append one whole line under the same lock, including
    /// on the first write. Encoding does not need the handle.
    public func add(_ news: AOMCursorTrack) throws {
        let line = try JSONEncoder().encode(news) + Data("\n".utf8)
        try file.withValue { handle in
            if handle == nil {
                let url = Self.url(for: movie)
                let fd = open(url.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
                guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
                handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            }
            try handle?.write(contentsOf: line)
        }
    }

    /// The lines as one track; one that was being written when AOM ended is
    /// left out.
    public static func read(for movie: URL) -> AOMCursorTrack? {
        guard let handle = try? FileHandle(forReadingFrom: url(for: movie)) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: AOMCursorTrack.maximumBytes * 2) else { return nil }
        var sampler = AOMCursorSampler(spacing: AOMCursorSampler.recordingSpacing)
        var clicks: [AOMClickEvent] = [], keys: [AOMKeystrokeEvent] = [], activity: [AOMActivityEvent] = []
        var pointerInVideo: Bool?, lines = 0
        for line in data.split(separator: UInt8(ascii: "\n")) {
            guard let news = try? JSONDecoder().decode(AOMCursorTrack.self, from: line) else { continue }
            lines += 1
            news.points.forEach { sampler.append($0) }
            clicks += news.clicks ?? []
            keys += news.keystrokes ?? []
            activity += news.activity ?? []
            pointerInVideo = news.pointerInVideo ?? pointerInVideo
        }
        guard lines > 0 else { return nil }
        let track = AOMCursorTrack(points: sampler.points, clicks: clicks, keystrokes: keys, activity: activity, pointerInVideo: pointerInVideo)
        return track.isValid ? track : nil
    }

    /// A recording can run for hours after its file names were chosen.
    public func removeOwnedFile() {
        file.withValue { handle in
            guard let handle else { return }
            let path = Self.url(for: movie).path
            var actual = stat(), opened = stat()
            guard fstat(handle.fileDescriptor, &opened) == 0, lstat(path, &actual) == 0,
                  actual.st_dev == opened.st_dev, actual.st_ino == opened.st_ino else { return }
            _ = unlink(path)
        }
    }

    public static func remove(for movie: URL) { _ = unlink(url(for: movie).path) }
}
