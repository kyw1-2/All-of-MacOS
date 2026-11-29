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

@MainActor
enum RecordingRecovery {
    private static var journalURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AllOfMacOS", isDirectory: true).appendingPathComponent("interrupted-recordings.json")
    }
    static func pending() -> [URL] {
        guard let data = try? Data(contentsOf: journalURL) else { return [] }
        guard let paths = try? JSONDecoder().decode([String].self, from: data) else {
            // 3.3.1 archive hardening: an unreadable journal was silently replaced by the
            // next recording's entry. Keep its bytes before starting afresh.
            let kept = journalURL.deletingLastPathComponent()
                .appendingPathComponent("interrupted-recordings.unreadable-\(UUID().uuidString.prefix(8)).json")
            if (try? data.write(to: kept, options: .atomic)) != nil {
                try? FileManager.default.removeItem(at: journalURL)
                RecordingEventLog.record("journal-unreadable", file: nil, detail: "Kept as \(kept.lastPathComponent)")
            }
            return []
        }
        return paths.map { URL(fileURLWithPath: $0) }.filter { FileManager.default.fileExists(atPath: $0.path) }
    }
    static func add(_ url: URL) throws {
        var urls = pending(); urls.append(url)
        try FileManager.default.createDirectory(at: journalURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(urls.map(\.path)).write(to: journalURL, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: journalURL.path)
    }
    static func remove(_ url: URL) {
        try? JSONEncoder().encode(pending().filter { $0 != url }.map(\.path)).write(to: journalURL, options: .atomic)
    }
}
