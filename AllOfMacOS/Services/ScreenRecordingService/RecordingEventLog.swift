import AOMCore
import Foundation
import os

private let recordingEventLogger = AOMApp.log("recording")

/// A small persistent record of how screen recordings ended, added with the
/// 2026-10-28 audit's recording work (F06). Until 3.3.1 a failed,
/// truncated or partly saved take left only a transient HUD and an NSLog line.
///
/// One JSON object per line in `Application Support/AllOfMacOS/Diagnostics/
/// recording-events.jsonl` (0600): time, event, the movie's file name — never
/// its folder or any content — and a short reason. Only the newest
/// `maximumLines` are kept.
enum RecordingEventLog {
    static let maximumLines = 500
    static let fileName = "recording-events.jsonl"
    private static let queue = DispatchQueue(label: "com.kyw.allofmacos.recording-events", qos: .utility)
    /// Built once (ISO8601DateFormatter is thread-safe).
    private static let timeFormatter = ISO8601DateFormatter()

    /// Tests and UI previews never write into the real Application Support.
    static var defaultDirectory: URL {
        AOMSupportDirectory.resolve("Diagnostics", preview: PresetManager.previewDirectory)
    }

    static func record(_ event: String, file: URL?, detail: String = "",
                       directory: URL = RecordingEventLog.defaultDirectory, now: Date = Date()) {
        let entry: [String: String] = [
            "time": timeFormatter.string(from: now),
            "event": event,
            "file": file?.lastPathComponent ?? "",
            "detail": String(detail.prefix(600)),
        ]
        guard let line = try? JSONSerialization.data(withJSONObject: entry, options: [.sortedKeys]) else { return }
        let target = directory.appendingPathComponent(fileName)
        queue.async { append(String(decoding: line, as: UTF8.self), to: target) }
    }

    static func append(_ line: String, to target: URL) {
        let folder = target.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        guard !AOMPathPolicy.isSymlink(target) else {
            recordingEventLogger.error("Recording event log is a link. Nothing written.")
            return
        }
        let previous = AOMCheckedFile.load(target, owner: "Recording") { bytes -> String in
            guard let text = String(data: bytes, encoding: .utf8) else { throw CocoaError(.fileReadCorruptFile) }
            return text
        }
        if case .blocked(_, let reason) = previous {
            recordingEventLogger.error("Recording event log not written: \(reason, privacy: .public)")
            return
        }
        var lines = (previous.value ?? "").split(separator: "\n").map(String.init)
        lines.append(line)
        if lines.count > maximumLines { lines.removeFirst(lines.count - maximumLines) }
        do {
            try (lines.joined(separator: "\n") + "\n").write(to: target, atomically: true, encoding: .utf8)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
        } catch {
            recordingEventLogger.error("Recording event log not written: \(error.localizedDescription, privacy: .public)")
        }
    }
}
