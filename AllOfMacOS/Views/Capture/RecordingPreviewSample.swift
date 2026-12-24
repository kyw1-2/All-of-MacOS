#if DEBUG || AOM_INTERNAL_PREVIEWS
import AOMCore
import AVFoundation
import AppKit

/// 9.4 (U9): the recording editor on a made-up movie, with something on every
/// part of its timeline (`--aom-preview-recording`).
enum RecordingPreviewSample {
    static var isOn: Bool { PresetManager.isUIPreview && ProcessInfo.processInfo.arguments.contains("--aom-preview-recording") }
    static let seconds = 24.0

    static let clips = [(1.5, 8.0), (9.5, 15.0), (16.5, 23.0)].map { AOMStudioClip(start: $0.0, end: $0.1) }
    static let keys = [(5.2, "⌘C", 1.4), (7.4, "⌘V", 1.2), (10.4, "⇧⌘4", 1.8), (18.0, "⌘S", 1.4)]
        .map { AOMKeystrokeEvent(time: $0.0, label: $0.1, duration: $0.2) }
    static let zooms = [(3.0, 1.0), (6.5, 2.0), (12.5, 1.6)].map { AOMStudioZoomKeyframe(time: $0.0, magnification: $0.1) }
    static let pauses: [ClosedRange<Double>] = [3.6...4.6, 6.2...7.0, 11.4...12.1, 19.5...21.0]
    static let playhead = 6.8

    @MainActor static func open() {
        Task {
            do { RecordingExportEditorController.shared.open(source: try await movie()) } catch { print("Preview movie: \(error)") }
        }
    }

    /// Two pictures a second of a window that wanders over a pale desktop.
    private static func movie() async throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("AOMRecordingPreview-\(ProcessInfo.processInfo.processIdentifier)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("Lecture demo.mp4"), width = 960, height = 600
        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height])
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<Int(seconds * 2) {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
            var buffer: CVPixelBuffer?
            if let pool = adaptor.pixelBufferPool { CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) }
            guard let buffer else { throw CocoaError(.fileWriteUnknown) }
            draw(frame, in: buffer, width: width, height: height)
            guard adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 2)) else {
                throw writer.error ?? CocoaError(.fileWriteUnknown)
            }
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(seconds: seconds, preferredTimescale: 600))
        await writer.finishWriting()
        if let error = writer.error { throw error }
        return url
    }

    private static func draw(_ frame: Int, in buffer: CVPixelBuffer, width: Int, height: Int) {
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return }
        context.setFillColor(CGColor(red: 0.80, green: 0.85, blue: 0.88, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let window = CGRect(x: 120 + frame * 4, y: 90, width: 600, height: 400)
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.addPath(CGPath(roundedRect: window, cornerWidth: 14, cornerHeight: 14, transform: nil))
        context.fillPath()
        context.setFillColor(CGColor(red: 0.62, green: 0.66, blue: 0.70, alpha: 1))
        for line in 0...min(9, frame / 4) {
            context.fill(CGRect(x: window.minX + 36, y: window.maxY - 70 - CGFloat(line) * 32, width: CGFloat(300 + line * 53 % 210), height: 12))
        }
    }
}
#endif
