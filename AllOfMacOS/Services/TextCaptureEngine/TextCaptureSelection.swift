import AOMCore
import Foundation
import CoreGraphics
import ImageIO

/// The user's drag belongs to macOS. Its image is decoded from a private
/// temporary directory and removed on success, cancellation and failure.
enum TextCaptureSelection {
    static func arguments(for output: URL, regionOnly: Bool) -> [String] {
        ["-i"] + (regionOnly ? ["-s"] : []) + ["-x", "-t", "png", output.path]
    }

    private static func select(_ output: URL, _ regionOnly: Bool) async throws {
        // The shared runner serializes cancellation with Process.run(), also
        // covering cancellation before the selector has appeared on screen.
        let result = await AOMProcessRunner.run("/usr/sbin/screencapture", arguments(for: output, regionOnly: regionOnly),
                                                timeout: 30 * 60, outputLimit: 0)
        if result.launchError != nil {
            throw CaptureError.captureFailed("The macOS screen selector could not be opened.")
        }
        guard result.succeeded else { throw CaptureError.cancelled }
    }

    static func capture(regionOnly: Bool = false) async throws -> CGImage {
        try await capture(regionOnly: regionOnly, select: select)
    }

    static func capture(regionOnly: Bool, select: (URL, Bool) async throws -> Void) async throws -> CGImage {
        guard !Task.isCancelled else { throw CaptureError.cancelled }
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("AOM-TextCapture-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: directory) }
        let output = directory.appendingPathComponent("selection.png")
        try await select(output, regionOnly)
        guard !Task.isCancelled, FileManager.default.fileExists(atPath: output.path) else {
            throw CaptureError.cancelled
        }
        guard let source = CGImageSourceCreateWithURL(output as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0,
                [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) else {
            throw CaptureError.captureFailed("The selected image could not be read.")
        }
        return image
    }
}
