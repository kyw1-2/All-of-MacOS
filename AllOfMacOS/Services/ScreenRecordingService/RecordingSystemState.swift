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

/// Small journals for system state a recording changes (Focus, desktop
/// icons). Each is written before the change, so the next launch can undo it
/// after a crash or force quit. Tests use a temporary folder.
enum RecordingSystemState {
    static var directory: URL {
        if PresetManager.isRunningTests {
            return FileManager.default.temporaryDirectory.appendingPathComponent(
                "AOMTestRecordingState-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
        }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AllOfMacOS", isDirectory: true)
    }

    @discardableResult
    static func write(_ entry: [String: String], to url: URL) -> Bool {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(entry).write(to: url, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            return true
        } catch {
            return false
        }
    }

    /// nil when there is no journal; an unreadable one reads as empty.
    static func read(_ url: URL) -> [String: String]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return (try? JSONDecoder().decode([String: String].self, from: data)) ?? [:]
    }
}
