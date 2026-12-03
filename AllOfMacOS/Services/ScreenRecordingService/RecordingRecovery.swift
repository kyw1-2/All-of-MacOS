import AOMCore
import AppKit
import AVFoundation
import CoreMedia
import CoreGraphics
import CoreImage
import Carbon
import Foundation
import ScreenCaptureKit
import SwiftUI

// 7.27: split out of ScreenRecordingService.swift (one type per file).

/// Recordings a crash or quit cut off, found again at the next launch.
///
/// 7.35 (P1-14): the journal from before 7.35 is only read (and edited when it
/// reads); each new recording is registered in its own small file. A journal
/// that can't be read — or whose damaged bytes can't be kept — is therefore
/// never rewritten from an empty list, and once it reads again its recordings
/// come back next to the ones registered meanwhile.
@MainActor
enum RecordingRecovery {
    /// Tests point this at a temporary folder.
    static var folderOverride: URL?

    private static var folder: URL {
        folderOverride ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AllOfMacOS", isDirectory: true)
    }
    private static var journalURL: URL { folder.appendingPathComponent("interrupted-recordings.json") }
    private static var registrations: URL { folder.appendingPathComponent("interrupted-recordings", isDirectory: true) }

    enum JournalState: Equatable {
        case missing
        case read([String])
        /// It exists but can't be read now, or its damaged bytes couldn't be
        /// kept: it is left exactly as it is.
        case unreadable
    }

    static func journal() -> JournalState {
        guard FileManager.default.fileExists(atPath: journalURL.path) else { return .missing }
        let data: Data
        do { data = try Data(contentsOf: journalURL) } catch { return .unreadable }
        if let paths = try? JSONDecoder().decode([String].self, from: data) { return .read(paths) }
        // 3.3.1 archive hardening: damaged bytes are kept before the journal
        // goes; if they can't be kept, it stays.
        let kept = folder.appendingPathComponent("interrupted-recordings.unreadable-\(UUID().uuidString.prefix(8)).json")
        do {
            try data.write(to: kept, options: .atomic)
            try FileManager.default.removeItem(at: journalURL)
            RecordingEventLog.record("journal-unreadable", file: nil, detail: "Kept as \(kept.lastPathComponent)")
            return .missing
        } catch {
            return .unreadable
        }
    }

    static func pending() -> [URL] {
        var paths: [String] = []
        if case .read(let listed) = journal() { paths += listed }
        paths += registered().map(\.path)
        var seen = Set<String>()
        return paths.filter { seen.insert($0).inserted }
            .map { URL(fileURLWithPath: $0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    private static func registered() -> [(file: URL, path: String)] {
        let files = (try? FileManager.default.contentsOfDirectory(at: registrations, includingPropertiesForKeys: nil)) ?? []
        return files.compactMap { file in
            guard file.pathExtension == "path", let path = try? String(contentsOf: file, encoding: .utf8), !path.isEmpty else { return nil }
            return (file, path)
        }
    }

    static func add(_ url: URL) throws {
        try FileManager.default.createDirectory(at: registrations, withIntermediateDirectories: true)
        let file = registrations.appendingPathComponent("\(UUID().uuidString).path")
        try Data(url.path.utf8).write(to: file, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    static func remove(_ url: URL) {
        for entry in registered() where entry.path == url.path { try? FileManager.default.removeItem(at: entry.file) }
        if case .read(let listed) = journal(), listed.contains(url.path) {
            try? JSONEncoder().encode(listed.filter { $0 != url.path }).write(to: journalURL, options: .atomic)
        }
    }
}
