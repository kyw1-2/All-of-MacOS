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

/// Dedicated capture queue avoids blocking the main actor while the camera starts.
final class RecordingCameraSource: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "com.kyw.allofmacos.recording-camera")
    /// On `queue`: counted among AOM's own cameras.
    private var isCounted = false
    /// For the live preview bubble only; frames still arrive through `onFrame`.
    var captureSession: AVCaptureSession { session }
    /// Told on the camera's own queue; set before `start()`.
    var onFrame: (@Sendable (CVPixelBuffer) -> Void)?
    func start() async throws {
        // The chosen camera when it is connected, else the system default.
        let chosen = RecordingInputDevice.chosen(CaptureSettings.recordingCameraID,
                                                 among: RecordingInputDevice.cameras().map(\.id))
        guard let device = chosen.flatMap(AVCaptureDevice.init(uniqueID:)) ?? AVCaptureDevice.default(for: .video) else {
            throw CaptureError.captureFailed("No camera is available.")
        }
        let input = try AVCaptureDeviceInput(device: device)
        session.beginConfiguration()
        session.sessionPreset = .medium
        guard session.canAddInput(input) else { session.commitConfiguration(); throw CaptureError.captureFailed("The camera is in use or unavailable.") }
        session.addInput(input)
        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        guard session.canAddOutput(output) else { session.commitConfiguration(); throw CaptureError.captureFailed("Cannot receive camera frames.") }
        session.addOutput(output); output.setSampleBufferDelegate(self, queue: queue)
        session.commitConfiguration()
        await withCheckedContinuation { continuation in queue.async { self.count(true); self.session.startRunning(); continuation.resume() } }
        guard session.isRunning else { stop(); throw CaptureError.captureFailed("The camera did not start.") }
    }
    func stop() { queue.async { self.session.stopRunning(); self.count(false) } }
    private func count(_ on: Bool) {
        guard isCounted != on else { return }
        isCounted = on
        AOMInUse.ownCameras.withValue { $0 += on ? 1 : -1 }
    }
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let pixel = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        onFrame?(pixel)
    }
}
