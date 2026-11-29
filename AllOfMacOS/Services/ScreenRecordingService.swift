import AppKit
import AVFoundation
import CoreMedia
import CoreGraphics
import CoreImage
import Carbon
import Foundation
import ScreenCaptureKit
import SwiftUI

/// Captures each intersecting display into a shared, pause-aware movie timeline.
@MainActor
final class ScreenRecordingService: NSObject, ObservableObject, SCStreamOutput, SCStreamDelegate {
    static let shared = ScreenRecordingService()
    @Published private(set) var isRecording = false
    @Published private(set) var isPaused = false
    @Published private(set) var elapsedSeconds = 0
    private var streams: [SCStream] = []
    private var displayRects: [ObjectIdentifier: CGRect] = [:]
    private var frames: [ObjectIdentifier: CIImage] = [:]
    private var writer: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var pixelAdaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var audioInput: AVAssetWriterInput?
    private var microphoneInput: AVAssetWriterInput?
    private var outputURL: URL?
    private var firstSampleTime: CMTime?
    private var lastVideoTime: CMTime?
    private var firstImage: CGImage?
    private var recordingRect = CGRect.zero
    private var timer: Timer?
    private var isSessionStarted = false
    private var isStarting = false
    private var isStopping = false
    private var recordedScale: CGFloat = 1
    private var outputGIF = false
    private var recordsEditableCursor = false
    /// The pointer path is also kept for the cursor highlight.
    private var recordsPointerPath = false
    /// ScreenCaptureKit draws the system pointer into this take.
    private var capturesSystemPointer = false
    private var gifFPS = 10
    private var outputSize = CGSize.zero
    /// Free space required on the save volume before a take starts.
    nonisolated static let minimumFreeBytes: Int64 = 2_000_000_000
    private var cursorSampler: Timer?
    /// Bounded but full-length: thins itself instead of stopping at 50 min.
    /// 7.22: 60 Hz (was 20 Hz), so a fast pointer is a curve, not a polyline.
    private var cursorSamples = AOMCursorSampler(spacing: AOMCursorSampler.recordingSpacing)
    /// Clicks or keystrokes beyond the 60,000-event track limit were seen.
    private var inputEventsOverflowed = false
    /// Recording time of the last crash-recovery sidecar write.
    private var lastSidecarWrite: Double = 0
    /// Sidecar encoding (several MB for long takes) stays off the main
    /// thread, where it competed with the frame timer. Serial, so the final
    /// write at stop always lands after every periodic one.
    private let sidecarQueue = DispatchQueue(label: "com.kyw.allofmacos.recording-sidecar", qos: .utility)
    private var sidecarWriteInFlight = false
    /// The last sidecar failure logged for this take. A folder that stays
    /// unwritable fails every 2 s; logging each one filled the 500-line
    /// recording event log in about 17 minutes and pushed out how earlier
    /// recordings ended. A new reason is still logged.
    private var loggedSidecarFailure: String?
    /// Why ScreenCaptureKit or the writer ended the take early, if it did.
    private var interruption: String?
    private var pauseStarted: CMTime?
    private var pausedDuration = CMTime.zero
    private var acceptAudioAfter = CMTime.zero
    private var camera: RecordingCameraSource?
    private var cameraImage: CIImage?
    private var cameraWriter: AVAssetWriter?
    private var cameraInput: AVAssetWriterInput?
    private var cameraAdaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var cameraStarted = false
    private var clickEvents: [AOMClickEvent] = []
    private var keyEvents: [AOMKeystrokeEvent] = []
    private var clickMonitor: Any?
    private var localClickMonitor: Any?
    private var keyMonitor: Any?
    private var localKeyMonitor: Any?
    /// 7.27: one context per recording, released with the session (it held
    /// its Metal texture pool for the app's lifetime).
    private var sessionContext: CIContext?
    private var ciContext: CIContext {
        if let sessionContext { return sessionContext }
        let context = CIContext(options: [.cacheIntermediates: false])
        sessionContext = context
        return context
    }
    /// 7.27: frames are rendered and appended here, not on the main thread,
    /// so a 4K/60 fps take no longer stalls AOM's UI and gestures.
    private let renderQueue = DispatchQueue(label: "com.kyw.allofmacos.recording.render", qos: .userInitiated)
    private var rendersInFlight = 0
    private var firstImageRequested = false
    private let recordingQueue = DispatchQueue(label: "com.kyw.allofmacos.screen-recording", qos: .userInitiated)
    private let audioQueue = DispatchQueue(label: "com.kyw.allofmacos.screen-recording-audio", qos: .userInitiated)

    private override init() { super.init() }

    static func uniqueRecordingURL(in directory: URL, at date: Date = Date()) -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        let stem = "Screen Recording \(formatter.string(from: date))"
        return AOMPathPolicy.uniqueURL(directory.appendingPathComponent(stem).appendingPathExtension("mp4"), separator: "-")
    }

    func toggleRecording() {
        if isRecording { Task { try? await stopRecording() } }
        else { promptAndStartRecording() }
    }

    func recordFullscreenUnderPointer(completion: ((Bool) -> Void)? = nil) {
        guard !isRecording, !isStarting, !isStopping, !SelectionOverlayController.isActive else { completion?(false); return }
        Task {
            do {
                let content = try await SCShareableContent.current
                guard let display = ScreenCaptureService.displayUnderPointer(in: content.displays)
                        ?? content.displays.first else { throw CaptureError.noDisplays }
                try await startRecording(globalRect: display.frame)
                completion?(isRecording)
            } catch {
                GestureHUD.shared.show(title: "Recording Failed", detail: error.localizedDescription)
                completion?(false)
            }
        }
    }

    func promptAndStartRecording() {
        guard !isRecording, !isStarting, !isStopping, !SelectionOverlayController.isActive else { return }
        SelectionOverlayController { [weak self] rect in
            guard let self, let selected = rect, selected.width >= 30, selected.height >= 30 else { return }
            Task {
                do { try await self.startRecording(globalRect: selected) }
                catch { GestureHUD.shared.show(title: "Recording Failed", detail: error.localizedDescription) }
            }
        }.present()
    }

    func startRecording(globalRect: CGRect) async throws {
        guard !isRecording, !isStarting, !isStopping else { return }
        isStarting = true
        defer {
            isStarting = false
            // Any failed start, wherever it threw, takes the camera bubble down
            // and gives the desktop icons back.
            if !isRecording {
                RecordingCameraBubble.shared.hide()
                RecordingDesktopIcons.shared.restore()
            }
        }
        recordsEditableCursor = CaptureSettings.recordingCursorMotion
        capturesSystemPointer = Self.capturesSystemPointer(editableTrack: recordsEditableCursor,
                                                           showsCursor: CaptureSettings.recordingShowsCursor)
        recordsPointerPath = recordsEditableCursor || CaptureSettings.recordingCursorHighlight
        outputGIF = UserDefaults.standard.string(forKey: "AOMCaptureRecordingOutputFormat") == "gif"
        gifFPS = max(1, min(30, UserDefaults.standard.integer(forKey: "AOMCaptureRecordingGIFFPS") == 0 ? 10 : UserDefaults.standard.integer(forKey: "AOMCaptureRecordingGIFFPS")))
        let source = outputGIF ? RecordingAudioSource.off : CaptureSettings.recordingAudioSource
        let wantsMic = source == .microphone || source == .computerAndMicrophone
        let wantsComputer = source == .computer || source == .computerAndMicrophone
        if wantsMic {
            guard #available(macOS 15.0, *) else {
                throw CaptureError.captureFailed("Microphone screen recording requires macOS 15 or later.")
            }
            if AVCaptureDevice.authorizationStatus(for: .audio) != .authorized {
                guard await AVCaptureDevice.requestAccess(for: .audio) else {
                    throw CaptureError.captureFailed("Enable microphone access in Privacy & Security.")
                }
            }
        }
        if CaptureSettings.recordingCameraOverlay {
            if AVCaptureDevice.authorizationStatus(for: .video) != .authorized {
                guard await AVCaptureDevice.requestAccess(for: .video) else {
                    throw CaptureError.captureFailed("Enable camera access in Privacy & Security, or disable the camera overlay.")
                }
            }
        }
        // Opt-in: Finder redraws the desktop without icons before the first frame.
        if CaptureSettings.recordingHidesDesktopIcons, RecordingDesktopIcons.shared.hide() {
            try? await Task.sleep(for: .milliseconds(900))
        }
        // The bubble must exist before ScreenCaptureKit lists AOM's windows,
        // so the own-window exclusion below keeps it out of the video.
        if CaptureSettings.recordingCameraOverlay && CaptureSettings.recordingCameraBubble {
            RecordingCameraBubble.shared.show(recording: globalRect)
        }
        let content = try await SCShareableContent.current
        let displays = content.displays.filter { !$0.frame.intersection(globalRect).isEmpty }
        guard !displays.isEmpty else { throw CaptureError.noDisplays }
        guard globalRect.width >= 20, globalRect.height >= 20 else { throw CaptureError.areaTooSmall }
        let scales = displays.map { display in
            NSScreen.screens.first { $0.displayID == display.displayID }?.backingScaleFactor ?? 1
        }
        // H.264 hardware encoders have finite dimensions. Keep the entire selection
        // while scaling oversized multi-display canvases down proportionally.
        let effectiveScale = Self.captureScale(displayScales: scales, scalesTo1x: CaptureSettings.recordingScalesTo1x,
                                               longestEdge: max(globalRect.width, globalRect.height))
        let width = max(2, Int(globalRect.width * effectiveScale) & ~1)
        let height = max(2, Int(globalRect.height * effectiveScale) & ~1)
        let folder = CaptureSettings.saveDirectory
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // An hour at the default quality is roughly 10 GB; refuse to start
        // on a nearly full volume rather than fail mid-take.
        if let free = try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage, free < Self.minimumFreeBytes {
            throw CaptureError.captureFailed("Only \(ByteCountFormatter.string(fromByteCount: free, countStyle: .file)) is free where recordings are saved. Free up space before recording.")
        }
        let url = Self.uniqueRecordingURL(in: folder)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        writer.movieFragmentInterval = CMTime(seconds: 2, preferredTimescale: 600)
        let multiplier = CaptureSettings.recordingQuality == 1 ? 0.65 : (CaptureSettings.recordingQuality == 3 ? 2.0 : 1.0)
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: Int(Double(max(2_000_000, width * height * 4)) * multiplier),
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                AVVideoExpectedSourceFrameRateKey: CaptureSettings.recordingFPS
            ]
        ])
        video.expectsMediaDataInRealTime = true
        guard writer.canAdd(video) else { throw CaptureError.captureFailed("Cannot configure the video encoder.") }
        writer.add(video)
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:]
        ])
        func audioTrack() throws -> AVAssetWriterInput {
            let track = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 128_000
            ])
            track.expectsMediaDataInRealTime = true
            guard writer.canAdd(track) else { throw CaptureError.captureFailed("Cannot configure the audio encoder.") }
            writer.add(track)
            return track
        }
        var systemTrack: AVAssetWriterInput?
        var micTrack: AVAssetWriterInput?
        if wantsComputer { systemTrack = try audioTrack() }
        if wantsMic { micTrack = try audioTrack() }
        guard writer.startWriting() else { throw writer.error ?? CaptureError.captureFailed("Could not start recording.") }
        self.writer = writer
        videoInput = video; pixelAdaptor = adaptor
        audioInput = systemTrack; microphoneInput = micTrack
        outputURL = url; recordingRect = globalRect; recordedScale = effectiveScale
        outputSize = CGSize(width: width, height: height)
        firstSampleTime = nil; lastVideoTime = nil; firstImage = nil
        pausedDuration = .zero; pauseStarted = nil; isPaused = false; acceptAudioAfter = .zero
        isSessionStarted = false; elapsedSeconds = 0
        frames.removeAll(); displayRects.removeAll(); cursorSamples.removeAll(); clickEvents.removeAll(); keyEvents.removeAll()
        inputEventsOverflowed = false; lastSidecarWrite = 0; loggedSidecarFailure = nil; interruption = nil
        do {
            try RecordingRecovery.add(url)
            if CaptureSettings.recordingCameraOverlay {
                let cameraURL = AOMStudioCameraFrames.url(for: url)
                let cameraWriter = try AVAssetWriter(outputURL: cameraURL, fileType: .mp4)
                cameraWriter.movieFragmentInterval = CMTime(seconds: 2, preferredTimescale: 600)
                let cameraInput = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 640, AVVideoHeightKey: 640])
                cameraInput.expectsMediaDataInRealTime = true
                guard cameraWriter.canAdd(cameraInput) else { throw CaptureError.captureFailed("Cannot save editable camera track.") }
                cameraWriter.add(cameraInput)
                self.cameraAdaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: cameraInput, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 640, kCVPixelBufferHeightKey as String: 640, kCVPixelBufferIOSurfacePropertiesKey as String: [:]])
                guard cameraWriter.startWriting() else { throw cameraWriter.error ?? CaptureError.captureFailed("Cannot start camera track.") }
                self.cameraWriter = cameraWriter; self.cameraInput = cameraInput; cameraStarted = false
                let camera = RecordingCameraSource()
                camera.onFrame = { [weak self] image in self?.cameraImage = image }
                try await camera.start()
                self.camera = camera
                if RecordingCameraBubble.shared.isVisible { RecordingCameraBubble.shared.attach(camera.captureSession) }
            }
            if CaptureSettings.recordingKeystrokeOverlay { startKeyOverlay() }
            for (index, display) in displays.enumerated() {
                let piece = globalRect.intersection(display.frame)
                let filter = SCContentFilter(display: display, excludingWindows: content.windows.filter {
                    $0.owningApplication?.processID == ProcessInfo.processInfo.processIdentifier
                })
                let config = SCStreamConfiguration()
                config.sourceRect = piece.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
                config.width = max(2, Int(piece.width * effectiveScale))
                config.height = max(2, Int(piece.height * effectiveScale))
                config.showsCursor = capturesSystemPointer
                if #available(macOS 15.0, *) {
                    config.showMouseClicks = false // Editable local click events are rendered in Studio.
                    config.captureMicrophone = wantsMic && index == 0
                    if wantsMic, index == 0, let microphone = RecordingInputDevice.chosen(
                        CaptureSettings.recordingMicrophoneID, among: RecordingInputDevice.microphones().map(\.id)) {
                        config.microphoneCaptureDeviceID = microphone
                    }
                }
                config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(CaptureSettings.recordingFPS))
                config.queueDepth = 6; config.pixelFormat = kCVPixelFormatType_32BGRA
                config.captureResolution = .best
                config.capturesAudio = wantsComputer && index == 0
                config.sampleRate = 48_000; config.channelCount = 2
                config.excludesCurrentProcessAudio = true
                let stream = SCStream(filter: filter, configuration: config, delegate: self)
                try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: recordingQueue)
                if index == 0 {
                    if wantsComputer { try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: audioQueue) }
                    if wantsMic, #available(macOS 15.0, *) {
                        try stream.addStreamOutput(self, type: .microphone, sampleHandlerQueue: audioQueue)
                    }
                }
                streams.append(stream); displayRects[ObjectIdentifier(stream)] = piece
                try await stream.startCapture()
            }
            isRecording = true
            RecordingFocus.engage()
            startCursorSampling()
            startClickMonitoring()
            startTimer(); ScreenRecordingBarController.shared.show()
            GestureHUD.shared.show(title: "Recording Started", detail: "\(Int(globalRect.width)) × \(Int(globalRect.height))")
        } catch {
            for stream in streams { try? await stream.stopCapture() }
            writer.cancelWriting(); cameraWriter?.cancelWriting(); try? FileManager.default.removeItem(at: AOMStudioCameraFrames.url(for: url)); try? FileManager.default.removeItem(at: AOMCursorTrack.sidecarURL(for: url)); try? FileManager.default.removeItem(at: url)
            RecordingRecovery.remove(url); clearSession()
            throw error
        }
    }

    func pauseRecording() {
        if isRecording && !isPaused { togglePause() }
    }

    func resumeRecording() {
        if isRecording && isPaused { togglePause() }
    }

    func togglePause() {
        guard isRecording, !isStopping else { return }
        if isPaused {
            if let start = pauseStarted {
                pausedDuration = CMTimeAdd(pausedDuration, CMTimeSubtract(CMClockGetTime(CMClockGetHostTimeClock()), start))
            }
            pauseStarted = nil; isPaused = false; acceptAudioAfter = CMClockGetTime(CMClockGetHostTimeClock())
        } else {
            pauseStarted = CMClockGetTime(CMClockGetHostTimeClock()); isPaused = true
        }
    }

    func stopRecording() async throws -> URL? {
        guard isRecording, !isStopping else { return nil }
        isStopping = true
        defer { isStopping = false }
        isRecording = false; stopTimer(); stopCursorSampling(); stopOverlays()
        RecordingFocus.release()
        let bubblePlacement = RecordingCameraBubble.shared.placement(recording: recordingRect)
        RecordingCameraBubble.shared.hide()
        ScreenRecordingBarController.shared.hide()
        for stream in streams { try? await stream.stopCapture() }
        streams.removeAll()
        // After the last frame, so the icons coming back are never recorded.
        RecordingDesktopIcons.shared.restore()
        await drainRenders()
        guard let writer, let url = outputURL else { clearSession(); return nil }
        videoInput?.markAsFinished(); audioInput?.markAsFinished(); microphoneInput?.markAsFinished()
        let hasFrames = isSessionStarted
        let needsMix = audioInput != nil && microphoneInput != nil
        let thumb = firstImage ?? Self.makeFallbackThumbnail(size: recordingRect.size)
        let rect = recordingRect; let scale = recordedScale; let points = cursorSamples.points
        let telemetry = currentTrack(points: points)
        let overflowed = inputEventsOverflowed
        let interruption = self.interruption
        let cameraWriter = cameraWriter
        cameraInput?.markAsFinished()
        if cameraWriter?.status == .writing { await cameraWriter?.finishWriting() }
        let wantsGIF = outputGIF; let animationFPS = gifFPS
        let wantsRipples = CaptureSettings.recordingClickIndicators
        if writer.status == .writing { await writer.finishWriting() }
        clearSession()
        guard hasFrames, writer.status == .completed else {
            // Preserve fragments and the journal for the recovery flow.
            let reason = interruption ?? writer.error?.localizedDescription ?? "The movie could not be finalized."
            RecordingEventLog.record("interrupted", file: url, detail: reason)
            GestureHUD.shared.show(title: "Recording Interrupted",
                                   detail: "\(reason) Saved fragments are available for recovery when AOM next opens.")
            throw writer.error ?? CaptureError.captureFailed("The recording could not finalize. Its fragments have been retained.")
        }
        if needsMix {
            do { try await RecordingExportService.mixRecordedAudio(in: url) }
            catch {
                GestureHUD.shared.show(title: "Audio Mix Warning", detail: "Both audio tracks were saved, but could not be mixed: \(error.localizedDescription)")
            }
        }
        // The recovery journal keeps this take until it is in Capture History
        // (below): a quit or crash during the long Presentation render used to
        // leave a finished movie that no list or recovery prompt pointed to.
        var warnings: [String] = []
        do { try await writeFinalTrack(telemetry, for: url) }
        catch { warnings.append("Editable input track could not be saved: \(error.localizedDescription)") }
        if overflowed {
            warnings.append("More than 60,000 clicks or keystrokes: later ones are not in the editable overlay.")
        }
        // The Presentation applies the recording's display options (click
        // style, pointer size and visibility, highlight, keystroke badges).
        var defaultStyle = AOMStudioSettings.recordingDefaults(track: telemetry)
        // The camera layer starts where the live bubble was left, round like it.
        if let bubblePlacement, cameraWriter != nil {
            defaultStyle.cameraX = bubblePlacement.x
            defaultStyle.cameraY = bubblePlacement.y
            defaultStyle.cameraSize = bubblePlacement.size
            defaultStyle.cameraRoundness = 0.5
        }
        var presentation = url
        if !telemetry.points.isEmpty || !(telemetry.keystrokes ?? []).isEmpty || cameraWriter?.status == .completed || (wantsRipples && !(telemetry.clicks ?? []).isEmpty) {
            GestureHUD.shared.show(title: "Finishing Recording", detail: "Rendering editable layers. The original screen and camera tracks are kept.")
            do {
                let length = try await RecordingExportService.duration(for: url)
                let rendered = try await RecordingExportService.render(source: url, start: 0, end: length,
                    muteAudio: false, quality: .high, studio: defaultStyle, outputSuffix: "Presentation")
                try AOMStudioSourceLink.write(presentation: rendered, source: url)
                presentation = rendered
            } catch {
                warnings.append("Layer export failed; raw recording and editable tracks were kept: \(error.localizedDescription). Open Edit Recording to retry.")
            }
        }
        if let cameraWriter, cameraWriter.status != .completed {
            warnings.append("Camera fragments were retained: \(cameraWriter.error?.localizedDescription ?? "Camera track could not finalize.")")
        }
        let result = CaptureResult(image: thumb, globalRect: rect, scale: scale, kind: .videoRecording, windowTitle: "Screen Recording")
        let entry = CaptureHistory.shared.add(result, url: presentation)
        RecordingRecovery.remove(url)
        CaptureCoordinator.shared.showRecordingOverlay(for: entry)
        let outcome = Self.stopOutcome(interruption: interruption, warnings: warnings, file: presentation.lastPathComponent)
        if wantsGIF {
            GestureHUD.shared.show(title: "Creating GIF", detail: "The MP4 source has been saved.")
            do {
                let duration = try await RecordingExportService.duration(for: url)
                let gif = try await RecordingExportService.gif(source: url, start: 0, end: duration, fps: animationFPS,
                    studio: defaultStyle, maxDimension: CaptureSettings.recordingGIFMaxDimension,
                    loops: CaptureSettings.recordingGIFLoops)
                NSWorkspace.shared.activateFileViewerSelecting([gif])
                if outcome.event == "saved" { GestureHUD.shared.show(title: "GIF Saved", detail: gif.lastPathComponent) }
                else { GestureHUD.shared.show(title: "GIF Saved — \(outcome.title)", detail: outcome.detail) }
            } catch {
                GestureHUD.shared.show(title: "GIF Export Failed", detail: "MP4 retained. \(error.localizedDescription)")
                warnings.append("GIF export failed: \(error.localizedDescription)")
            }
        } else {
            GestureHUD.shared.show(title: outcome.title, detail: outcome.detail)
        }
        RecordingEventLog.record(outcome.event, file: presentation,
                                 detail: ([interruption].compactMap { $0 } + warnings).joined(separator: " | "))
        AOMSystemSound.play("Glass")
        return presentation
    }

    /// What the user is told when a take ends. A take that macOS or the
    /// writer cut short is never announced as a plain "Recording Saved"
    /// (3.3.1, alongside audit F09), and several warnings are all kept instead of the last
    /// one overwriting the others.
    nonisolated static func stopOutcome(interruption: String?, warnings: [String], file: String)
        -> (title: String, detail: String, event: String) {
        if let interruption {
            let rest = warnings.isEmpty ? "" : " " + warnings.joined(separator: " ")
            return ("Recording Stopped Early", "\(interruption) Saved up to that point: \(file).\(rest)", "stopped-early")
        }
        if !warnings.isEmpty {
            return ("Recording Saved with Warning", warnings.joined(separator: " "), "saved-with-warning")
        }
        return ("Recording Saved", file, "saved")
    }

    /// CleanShot's Restart: throw the take away and record the same area again
    /// with the same options, without re-selecting it.
    func restartRecording() {
        guard isRecording, !isStopping else { return }
        let rect = recordingRect
        // Focus and hidden desktop icons carry over into the new take.
        cancelRecording(announce: false, releasesFocus: false, restoresDesktopIcons: false)
        Task { @MainActor in
            for _ in 0..<80 where isStopping { try? await Task.sleep(for: .milliseconds(50)) }
            do {
                try await startRecording(globalRect: rect)
                if isRecording { GestureHUD.shared.show(title: "Recording Restarted", detail: "") }
            } catch {
                GestureHUD.shared.show(title: "Recording could not restart", detail: error.localizedDescription)
            }
            // No new take: give back what the first one changed.
            if !isRecording {
                RecordingFocus.release()
                RecordingDesktopIcons.shared.restore()
            }
        }
    }

    func cancelRecording(announce: Bool = true, releasesFocus: Bool = true, restoresDesktopIcons: Bool = true) {
        guard isRecording, !isStopping else { return }
        isStopping = true; isRecording = false
        if releasesFocus { RecordingFocus.release() }
        if restoresDesktopIcons { RecordingDesktopIcons.shared.restore() }
        RecordingCameraBubble.shared.hide()
        stopTimer(); stopCursorSampling(); stopOverlays(); ScreenRecordingBarController.shared.hide()
        let activeStreams = streams; let writer = writer; let cameraWriter = cameraWriter; let url = outputURL
        clearSession()
        let sidecarQueue = sidecarQueue
        Task {
            defer { isStopping = false }
            for stream in activeStreams { try? await stream.stopCapture() }
            writer?.cancelWriting(); cameraWriter?.cancelWriting()
            if let url {
                try? FileManager.default.removeItem(at: url); try? FileManager.default.removeItem(at: AOMStudioCameraFrames.url(for: url))
                // Behind any periodic sidecar write still running, so a
                // discarded take cannot leave its pointer/keystroke track.
                sidecarQueue.async { try? FileManager.default.removeItem(at: AOMCursorTrack.sidecarURL(for: url)) }
                RecordingRecovery.remove(url)
            }
        }
        if announce { GestureHUD.shared.show(title: "Recording Discarded", detail: "") }
    }

    private func clearSession() {
        stopOverlays(); stopTimer(); stopCursorSampling()
        streams.removeAll(); frames.removeAll(); displayRects.removeAll()
        cameraWriter = nil; cameraInput = nil; cameraAdaptor = nil; cameraStarted = false
        writer = nil; videoInput = nil; pixelAdaptor = nil; audioInput = nil; microphoneInput = nil
        outputURL = nil; isSessionStarted = false; isPaused = false
        firstSampleTime = nil; lastVideoTime = nil; cursorSamples.removeAll()
        // 7.27: a 4K/5K thumbnail, up to 120,000 input events and the GPU
        // caches stayed in the singleton until the next recording.
        firstImage = nil; firstImageRequested = false; rendersInFlight = 0
        clickEvents.removeAll(keepingCapacity: false); keyEvents.removeAll(keepingCapacity: false)
        sidecarWriteInFlight = false
        sessionContext?.clearCaches(); sessionContext = nil
    }

    /// Waits until every frame handed to the render queue is appended.
    private func drainRenders() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            renderQueue.async { continuation.resume() }
        }
    }

    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
        let reason = error.localizedDescription
        Task { @MainActor [weak self] in
            guard let self, self.streams.contains(where: { $0 === stream }), self.isRecording, !self.isStopping else { return }
            // Permission revoked, display gone…: the take is saved but must
            // not be announced as a normal stop.
            self.interruption = "macOS stopped the screen capture: \(reason)."
            do { _ = try await self.stopRecording() }
            catch { GestureHUD.shared.show(title: "Recording Interrupted", detail: error.localizedDescription) }
        }
    }

    nonisolated func stream(_ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard buffer.isValid else { return }
        if type == .screen {
            guard let attachments = CMSampleBufferGetSampleAttachmentsArray(buffer, createIfNecessary: false) as? [[CFString: Any]],
                  let raw = attachments.first?[SCStreamFrameInfo.status.rawValue as CFString] as? Int,
                  SCFrameStatus(rawValue: raw) == .complete else { return }
        }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.streams.contains(where: { $0 === stream }),
                  self.isRecording || self.isStarting, !self.isStopping else { return }
            let sourcePTS = CMSampleBufferGetPresentationTimeStamp(buffer)
            let pts = CMTimeSubtract(sourcePTS, self.pausedDuration)
            if type == .screen {
                guard let pixel = CMSampleBufferGetImageBuffer(buffer) else { return }
                self.frames[ObjectIdentifier(stream)] = CIImage(cvImageBuffer: pixel)
            } else {
                guard !self.isPaused, sourcePTS >= self.acceptAudioAfter, self.isSessionStarted, let start = self.firstSampleTime, pts >= start else { return }
                let input: AVAssetWriterInput?
                if #available(macOS 15.0, *), type == .microphone { input = self.microphoneInput }
                else { input = self.audioInput }
                guard let input, input.isReadyForMoreMediaData,
                      let adjusted = Self.adjustedAudio(buffer, subtracting: self.pausedDuration) else { return }
                if !input.append(adjusted) { NSLog("[Recording] Audio error: %@", self.writer?.error?.localizedDescription ?? "unknown") }
            }
        }
    }

    private func appendVideoFrame(at hostTime: CMTime) {
        guard isRecording, !isPaused, !isStopping, frames.count == displayRects.count,
              !frames.isEmpty, let writer, writer.status == .writing else { return }
        let pts = CMTimeSubtract(hostTime, pausedDuration)
        if !isSessionStarted {
            writer.startSession(atSourceTime: pts)
            firstSampleTime = pts; isSessionStarted = true
            if let cameraWriter, cameraWriter.status == .writing {
                cameraWriter.startSession(atSourceTime: pts); cameraStarted = true
            }
        }
        guard videoInput?.isReadyForMoreMediaData == true,
              let adaptor = pixelAdaptor, let pool = adaptor.pixelBufferPool else { return }
        if let previous = lastVideoTime, pts <= previous { return }
        // A frame still rendering means the encoder is behind: drop this one
        // rather than queue frames without bound.
        guard rendersInFlight < 2 else { return }
        var destination: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &destination) == kCVReturnSuccess,
              let destination else { return }
        let canvas = compositedFrame()
        let context = ciContext
        var camera: (image: CIImage, adaptor: AVAssetWriterInputPixelBufferAdaptor, pool: CVPixelBufferPool)?
        if let image = cameraImage, let cameraWriter, cameraWriter.status == .writing {
            if !cameraStarted { cameraWriter.startSession(atSourceTime: pts); cameraStarted = true }
            if cameraInput?.isReadyForMoreMediaData == true, let adaptor = cameraAdaptor, let pool = adaptor.pixelBufferPool {
                camera = (image, adaptor, pool)
            }
        }
        let wantsFirstImage = firstImage == nil && !firstImageRequested
        if wantsFirstImage { firstImageRequested = true }
        lastVideoTime = pts
        rendersInFlight += 1
        renderQueue.async { [weak self] in
            context.render(canvas, to: destination)
            if let camera {
                var cameraPixel: CVPixelBuffer?
                if CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, camera.pool, &cameraPixel) == kCVReturnSuccess, let cameraPixel {
                    let image = camera.image
                    let factor = max(640 / image.extent.width, 640 / image.extent.height)
                    let scaled = image.transformed(by: CGAffineTransform(scaleX: factor, y: factor))
                    let centered = scaled.transformed(by: CGAffineTransform(translationX: 320 - scaled.extent.midX, y: 320 - scaled.extent.midY)).cropped(to: CGRect(x: 0, y: 0, width: 640, height: 640))
                    context.render(centered, to: cameraPixel)
                    _ = camera.adaptor.append(cameraPixel, withPresentationTime: pts)
                }
            }
            let appended = adaptor.append(destination, withPresentationTime: pts)
            let first = appended && wantsFirstImage ? context.createCGImage(canvas, from: canvas.extent) : nil
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.rendersInFlight = max(0, self.rendersInFlight - 1)
                    if let first, self.firstImage == nil { self.firstImage = first }
                    else if wantsFirstImage, first == nil { self.firstImageRequested = false }
                }
            }
        }
    }

    private static func adjustedAudio(_ buffer: CMSampleBuffer, subtracting offset: CMTime) -> CMSampleBuffer? {
        var count = 0
        guard CMSampleBufferGetSampleTimingInfoArray(buffer, entryCount: 0, arrayToFill: nil, entriesNeededOut: &count) == noErr else { return nil }
        var timing = Array(repeating: CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: .invalid, decodeTimeStamp: .invalid), count: count)
        guard CMSampleBufferGetSampleTimingInfoArray(buffer, entryCount: count, arrayToFill: &timing, entriesNeededOut: &count) == noErr else { return nil }
        for index in timing.indices {
            timing[index].presentationTimeStamp = CMTimeSubtract(timing[index].presentationTimeStamp, offset)
            if timing[index].decodeTimeStamp.isValid { timing[index].decodeTimeStamp = CMTimeSubtract(timing[index].decodeTimeStamp, offset) }
        }
        var result: CMSampleBuffer?
        guard CMSampleBufferCreateCopyWithNewTiming(allocator: kCFAllocatorDefault, sampleBuffer: buffer, sampleTimingEntryCount: count, sampleTimingArray: &timing, sampleBufferOut: &result) == noErr else { return nil }
        return result
    }

    private func compositedFrame() -> CIImage {
        let bounds = CGRect(origin: .zero, size: outputSize)
        var canvas = CIImage(color: .black).cropped(to: bounds)
        for (id, image) in frames {
            guard let rect = displayRects[id] else { continue }
            let target = CGRect(x: (rect.minX - recordingRect.minX) * recordedScale,
                                y: (recordingRect.maxY - rect.maxY) * recordedScale,
                                width: rect.width * recordedScale, height: rect.height * recordedScale)
            let fitted = image.transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY))
                .transformed(by: CGAffineTransform(scaleX: target.width / image.extent.width, y: target.height / image.extent.height))
                .transformed(by: CGAffineTransform(translationX: target.minX, y: target.minY))
            canvas = fitted.cropped(to: target).composited(over: canvas)
        }
        // Camera and shortcuts remain independent editable tracks.
        return canvas.cropped(to: bounds)
    }

    private func startKeyOverlay() {
        keyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            Task { @MainActor in self?.showKey(event) }
        }
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.showKey(event); return event
        }
    }

    private func showKey(_ event: NSEvent) {
        guard isRecording, !isPaused else { return }
        guard !IsSecureEventInputEnabled() else { return }
        // By default only shortcuts and navigation keys are shown, so ordinary
        // typed text is not copied into the overlay; "All Keys" opts in.
        // Password fields (Secure Input) are always excluded above.
        guard let label = Self.keystrokeLabel(keyCode: event.keyCode, flags: event.modifierFlags,
                                              characters: event.charactersIgnoringModifiers,
                                              allKeys: CaptureSettings.recordingKeystrokesAllKeys,
                                              shortcutModifiers: Self.modifierFlags(CaptureSettings.recordingKeystrokeModifiers)) else { return }
        guard let time = recordingTime() else { return }
        guard keyEvents.count < 60_000 else { inputEventsOverflowed = true; return }
        keyEvents.append(AOMKeystrokeEvent(time: time, label: label))
    }

    /// The input track as it stands: pointer samples only when they replace
    /// the pointer or feed the highlight, flagged when the system pointer is
    /// already in the video.
    private func currentTrack(points: [AOMCursorPoint]) -> AOMCursorTrack {
        AOMCursorTrack(points: recordsPointerPath ? points : [], clicks: clickEvents, keystrokes: keyEvents,
                       pointerInVideo: recordsPointerPath ? capturesSystemPointer : nil)
    }

    /// ScreenCaptureKit draws the system pointer only when the user wants a
    /// pointer and no editable one replaces it. Show Mouse Clicks no longer
    /// forces it on (audit CS-38).
    nonisolated static func capturesSystemPointer(editableTrack: Bool, showsCursor: Bool) -> Bool {
        !editableTrack && showsCursor
    }

    /// Pixels per point for the movie: the sharpest display's scale, or 1 with
    /// "Scale Retina videos to 1x", and never beyond the 7680 px H.264 limit.
    nonisolated static func captureScale(displayScales: [CGFloat], scalesTo1x: Bool, longestEdge: CGFloat) -> CGFloat {
        let scale = scalesTo1x ? 1 : (displayScales.max() ?? 1)
        return min(scale, 7680 / max(1, longestEdge))
    }

    nonisolated static func modifierFlags(_ modifiers: Set<KeystrokeShortcutModifier>) -> NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if modifiers.contains(.command) { flags.insert(.command) }
        if modifiers.contains(.control) { flags.insert(.control) }
        if modifiers.contains(.option) { flags.insert(.option) }
        if modifiers.contains(.shift) { flags.insert(.shift) }
        return flags
    }

    /// 0 left, 1 right, 2 other. A ⌃-click is a right click on macOS, so it
    /// takes the right-click colour.
    nonisolated static func clickButton(type: NSEvent.EventType, buttonNumber: Int, flags: NSEvent.ModifierFlags) -> Int {
        if type == .rightMouseDown || (type == .leftMouseDown && flags.contains(.control)) { return 1 }
        if type == .leftMouseDown { return 0 }
        return min(2, max(0, buttonNumber))
    }

    /// The badge text for a key press, or nil when it is not shown. A key
    /// counts as a shortcut when one of `shortcutModifiers` is held (3.3.3:
    /// the user picks them; ⌘ ⌃ ⌥ before).
    nonisolated static func keystrokeLabel(keyCode: UInt16, flags: NSEvent.ModifierFlags, characters: String?,
                                           allKeys: Bool,
                                           shortcutModifiers: NSEvent.ModifierFlags = [.command, .control, .option]) -> String? {
        let special: [UInt16: String] = [36: "↩", 48: "⇥", 49: "Space", 51: "⌫", 53: "Esc", 123: "←", 124: "→", 125: "↓", 126: "↑"]
        let shortcut = !flags.intersection(shortcutModifiers.intersection([.command, .control, .option, .shift])).isEmpty
        guard shortcut || special[keyCode] != nil || allKeys else { return nil }
        let modifiers = (flags.contains(.control) ? "⌃" : "") + (flags.contains(.option) ? "⌥" : "")
            + (flags.contains(.shift) && shortcut ? "⇧" : "") + (flags.contains(.command) ? "⌘" : "")
        let key = special[keyCode] ?? (shortcut ? characters?.uppercased() : characters) ?? ""
        let label = modifiers + key
        return label.trimmingCharacters(in: .whitespaces).isEmpty ? nil : label
    }

    private func recordingTime() -> Double? {
        guard isRecording, !isPaused, let start = firstSampleTime else { return nil }
        let time = CMTimeGetSeconds(CMTimeSubtract(CMTimeSubtract(CMClockGetTime(CMClockGetHostTimeClock()), pausedDuration), start))
        return time.isFinite && time >= 0 ? time : nil
    }

    private func startClickMonitoring() {
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] event in
            Task { @MainActor in self?.recordClick(event) }
        }
        localClickMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in self?.recordClick(event); return event }
    }

    private func recordClick(_ event: NSEvent) {
        guard let time = recordingTime() else { return }
        guard clickEvents.count < 60_000 else { inputEventsOverflowed = true; return }
        let mouse = NSEvent.mouseLocation
        let x = (mouse.x - recordingRect.minX) / recordingRect.width
        let y = ((NSScreen.screens.first?.frame.maxY ?? 0) - mouse.y - recordingRect.minY) / recordingRect.height
        guard (0...1).contains(x), (0...1).contains(y) else { return }
        clickEvents.append(AOMClickEvent(time: time, x: x, y: y,
                                         button: Self.clickButton(type: event.type, buttonNumber: event.buttonNumber,
                                                                  flags: event.modifierFlags)))
    }

    private func stopOverlays() {
        camera?.stop(); camera = nil; cameraImage = nil
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor); self.clickMonitor = nil }
        if let localClickMonitor { NSEvent.removeMonitor(localClickMonitor); self.localClickMonitor = nil }
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor); self.keyMonitor = nil }
        if let localKeyMonitor { NSEvent.removeMonitor(localKeyMonitor); self.localKeyMonitor = nil }
    }

    private func startCursorSampling() {
        stopCursorSampling()
        cursorSampler = Timer.scheduledTimer(withTimeInterval: AOMCursorSampler.recordingSpacing, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.sampleCursor() }
        }
    }
    private func sampleCursor() {
        guard isRecording, !isPaused, let start = firstSampleTime else { return }
        let mouse = NSEvent.mouseLocation
        let sx = (mouse.x - recordingRect.minX) / recordingRect.width
        let sy = ((NSScreen.screens.first?.frame.maxY ?? 0) - mouse.y - recordingRect.minY) / recordingRect.height
        let seconds = CMTimeGetSeconds(CMTimeSubtract(CMTimeSubtract(CMClockGetTime(CMClockGetHostTimeClock()), pausedDuration), start))
        guard sx.isFinite, sy.isFinite, seconds.isFinite, seconds >= 0 else { return }
        cursorSamples.append(AOMCursorPoint(time: seconds, x: Double(min(1, max(0, sx))), y: Double(min(1, max(0, sy))), visible: (0...1).contains(sx) && (0...1).contains(sy)))
        // Crash-recovery copy every two seconds of recording, encoded and
        // written off the main thread; a write still running is not doubled.
        if seconds - lastSidecarWrite >= 2, !sidecarWriteInFlight, let url = outputURL {
            lastSidecarWrite = seconds
            sidecarWriteInFlight = true
            let track = currentTrack(points: cursorSamples.points)
            sidecarQueue.async { [weak self] in
                let failure: String?
                do { try track.write(for: url); failure = nil } catch { failure = error.localizedDescription }
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        self.sidecarWriteInFlight = false
                        if let failure, failure != self.loggedSidecarFailure {
                            self.loggedSidecarFailure = failure
                            RecordingEventLog.record("sidecar-write-failed", file: url, detail: failure)
                        }
                    }
                }
            }
        }
    }

    /// Writes the final input track after every periodic write, off main.
    private func writeFinalTrack(_ track: AOMCursorTrack, for url: URL) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            sidecarQueue.async {
                do { try track.write(for: url); continuation.resume() }
                catch { continuation.resume(throwing: error) }
            }
        }
    }
    private func stopCursorSampling() { cursorSampler?.invalidate(); cursorSampler = nil }
    private func startTimer() {
        stopTimer()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / Double(CaptureSettings.recordingFPS), repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isRecording, !self.isStopping, !self.isPaused else { return }
                // A full disk or encoder failure used to stop writing silently
                // while the REC bar kept counting. Stop and say why; the
                // fragments stay recoverable.
                if let writer = self.writer, writer.status == .failed, self.isRecording, !self.isStopping {
                    self.interruption = "The movie writer failed: \(writer.error?.localizedDescription ?? "unknown error")."
                    _ = try? await self.stopRecording()
                    return
                }
                self.appendVideoFrame(at: CMClockGetTime(CMClockGetHostTimeClock()))
                guard let start = self.firstSampleTime else { return }
                let seconds = CMTimeGetSeconds(CMTimeSubtract(CMTimeSubtract(CMClockGetTime(CMClockGetHostTimeClock()), self.pausedDuration), start))
                if self.outputGIF && seconds >= 120 && !self.isStopping {
                    Task { @MainActor in _ = try? await self.stopRecording() }
                }
                if seconds.isFinite {
                    let elapsed = max(0, Int(seconds))
                    if self.elapsedSeconds != elapsed { self.elapsedSeconds = elapsed }
                }
            }
        }
    }
    private func stopTimer() { timer?.invalidate(); timer = nil }
    private static func makeFallbackThumbnail(size: CGSize) -> CGImage {
        let context = CGContext(data: nil, width: 400, height: 240, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        return context.makeImage()!
    }

    func offerInterruptedRecordingRecovery() {
        // Undo what an interrupted take changed in the system first.
        if !isRecording, !isStarting {
            RecordingDesktopIcons.shared.restore()
            RecordingFocus.recoverAfterUnexpectedExit()
        }
        let recordings = RecordingRecovery.pending()
        guard !recordings.isEmpty else { return }
        let alert = NSAlert()
        alert.messageText = "Recover interrupted recordings?"
        alert.informativeText = "AOM found \(recordings.count) interrupted recording(s). Recover the saved video fragments, keep them for later, or discard them. The last few seconds may be unavailable."
        alert.addButton(withTitle: "Recover"); alert.addButton(withTitle: "Later"); alert.addButton(withTitle: "Discard")
        let response = alert.runModal()
        if response == .alertThirdButtonReturn {
            for url in recordings { try? FileManager.default.removeItem(at: url); RecordingRecovery.remove(url) }
        } else if response == .alertFirstButtonReturn {
            Task {
                for url in recordings {
                    do {
                        let recovered = try await RecordingExportService.recoverInterrupted(source: url)
                        RecordingRecovery.remove(url)
                        RecordingEventLog.record("recovered", file: recovered, detail: "from \(url.lastPathComponent)")
                        NSWorkspace.shared.activateFileViewerSelecting([recovered])
                    } catch {
                        RecordingEventLog.record("recovery-failed", file: url, detail: error.localizedDescription)
                        GestureHUD.shared.show(title: "Recovery Unavailable", detail: "\(url.lastPathComponent): \(error.localizedDescription). Original fragments were kept.")
                    }
                }
            }
        }
    }
}

/// Dedicated capture queue avoids blocking the main actor while the camera starts.
private final class RecordingCameraSource: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "com.kyw.allofmacos.recording-camera")
    /// For the live preview bubble only; frames still arrive through `onFrame`.
    var captureSession: AVCaptureSession { session }
    var onFrame: (@MainActor (CIImage) -> Void)?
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
        await withCheckedContinuation { continuation in queue.async { self.session.startRunning(); continuation.resume() } }
        guard session.isRunning else { throw CaptureError.captureFailed("The camera did not start.") }
    }
    func stop() { queue.async { self.session.stopRunning() } }
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let pixel = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let image = CIImage(cvImageBuffer: pixel)
        Task { @MainActor [weak self] in self?.onFrame?(image) }
    }
}

@MainActor
private enum RecordingRecovery {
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

// MARK: - Floating CleanShot X-style Recording Control Bar

@MainActor
final class ScreenRecordingBarController: NSObject {
    static let shared = ScreenRecordingBarController()

    private var panel: NSPanel?
    private var keyMonitor: Any?

    func show() {
        if panel == nil {
            let p = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: 300, height: 44),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            p.level = .floating
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = true
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            p.contentView = NSHostingView(rootView: ScreenRecordingBarView())
            panel = p
        }

        guard let panel, let screen = NSScreen.main else { return }

        let frame = NSRect(
            x: screen.visibleFrame.midX - 150,
            y: screen.visibleFrame.maxY - 56,
            width: 300,
            height: 44
        )
        panel.setFrame(frame, display: true)
        panel.orderFrontRegardless()

        // 7.27: a second show() replaced the monitor without removing it.
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor); self.keyMonitor = nil }
        keyMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown]) { event in
            if event.keyCode == 53 { // ESC to stop
                Task { @MainActor in
                    try? await ScreenRecordingService.shared.stopRecording()
                }
            }
        }
    }

    func hide() {
        panel?.orderOut(nil)
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
    }
}

private struct ScreenRecordingBarView: View {
    @ObservedObject var service = ScreenRecordingService.shared
    @State private var isPulsing = false

    private var formattedTime: String {
        let mins = service.elapsedSeconds / 60
        let secs = service.elapsedSeconds % 60
        return String(format: "%02d:%02d", mins, secs)
    }

    var body: some View {
        HStack(spacing: 10) {
            // Pulsing Red REC indicator
            HStack(spacing: 5) {
                Circle()
                    .fill(Color.red)
                    .frame(width: 9, height: 9)
                    .opacity(isPulsing ? 1.0 : 0.3)
                    .animation(AOMMotion.resolve(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)), value: isPulsing)
                Text(service.isPaused ? "PAUSED" : "REC")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.red)
            }
            .onAppear { isPulsing = true }

            Text(formattedTime)
                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                .foregroundStyle(.primary)

            Spacer(minLength: 0)

            Button { service.restartRecording() } label: {
                Image(systemName: "arrow.counterclockwise")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 26, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Restart — discard this take and record the same area again")
            .accessibilityLabel("Restart recording")
            Button { service.togglePause() } label: {
                Image(systemName: service.isPaused ? "play.fill" : "pause.fill")
                    .font(.system(size: 13, weight: .semibold))
            }
            .buttonStyle(.plain)
            .help(service.isPaused ? "Resume Recording" : "Pause Recording")

            // Finish Recording button
            Button {
                Task { try? await service.stopRecording() }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "stop.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(.white)
                    Text("Stop")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 4.5)
                .background(Color.red, in: Capsule())
            }
            .buttonStyle(.plain)
            .help("Stop Recording (Esc)")

            // Cancel button
            Button {
                service.cancelRecording()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 20, height: 20)
                    .background(Color.primary.opacity(0.06), in: Circle())
            }
            .buttonStyle(.plain)
            .help("Discard Recording")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .aomFloatingSurface(.hud, radius: 22)
        .shadow(color: .black.opacity(0.2), radius: 6, y: 3)
    }
}

/// Runs the user's Focus Shortcuts around a recording (CleanShot's "Do Not
/// Disturb while recording"). The Shortcuts CLI is launched directly, without a
/// shell, so a Shortcut name never needs quoting. A failure is reported once and
/// never blocks or stops the recording.
@MainActor
enum RecordingFocus {
    private static var engaged = false
    /// Runs a Shortcut by name; tests replace it, so no Shortcut ever runs there.
    static var runner: (String) -> Void = { run($0) }
    /// Names the end Shortcut while Focus is engaged, so a crash or force
    /// quit mid-recording still turns Focus off at the next launch (3.3.3,
    /// audit CS-37).
    static var journalURL: URL = RecordingSystemState.directory.appendingPathComponent("recording-focus.json")

    static func engage() {
        guard CaptureSettings.recordingFocus, !engaged else { return }
        engaged = true
        let off = CaptureSettings.recordingFocusOffShortcut
        RecordingSystemState.write(["offShortcut": off], to: journalURL)
        runner(CaptureSettings.recordingFocusOnShortcut)
    }

    static func release() {
        guard engaged else { return }
        engaged = false
        runner(CaptureSettings.recordingFocusOffShortcut)
        try? FileManager.default.removeItem(at: journalURL)
    }

    /// After an unexpected exit: run the end Shortcut that was journaled.
    static func recoverAfterUnexpectedExit() {
        guard !engaged, let entry = RecordingSystemState.read(journalURL) else { return }
        try? FileManager.default.removeItem(at: journalURL)
        let name = entry["offShortcut"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !name.isEmpty { runner(name) }
    }

    /// Also used by the settings "Test" buttons.
    static func run(_ name: String, completion: ((Bool, String) -> Void)? = nil) {
        let shortcut = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !shortcut.isEmpty else { completion?(false, "No Shortcut name"); return }
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Self.launch(shortcut)
            DispatchQueue.main.async {
                if !result.ok {
                    GestureHUD.shared.show(title: "Focus Shortcut Failed",
                                           detail: "“\(shortcut)”: \(result.message)")
                }
                completion?(result.ok, result.message)
            }
        }
    }

    nonisolated private static func launch(_ shortcut: String) -> (ok: Bool, message: String) {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
        task.arguments = ["run", shortcut]
        let errors = Pipe()
        task.standardError = errors
        task.standardOutput = FileHandle.nullDevice
        do { try task.run() } catch { return (false, error.localizedDescription) }
        // A Shortcut that waits on UI must not leave Focus in limbo forever.
        let deadline = Date().addingTimeInterval(10)
        while task.isRunning, Date() < deadline { usleep(50_000) }
        if task.isRunning { task.terminate(); return (false, "Timed out after 10 seconds") }
        let detail = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if task.terminationStatus == 0 { return (true, "") }
        return (false, detail.isEmpty ? "Exit status \(task.terminationStatus)" : String(detail.prefix(200)))
    }
}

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

/// CleanShot's "Hide desktop icons while recording" (3.3.3, §10 CS-옵션):
/// opt-in, through Finder's `CreateDesktop` preference and a Finder restart.
/// The previous value is journaled before anything changes, and put back on
/// stop, on cancel, on a failed start and, after a crash, at the next launch.
/// Icons the user had already hidden are left alone and never shown.
@MainActor
final class RecordingDesktopIcons {
    struct Finder {
        /// Finder's `CreateDesktop`; nil when never set (icons shown).
        var read: () -> Bool?
        /// Sets `CreateDesktop`, or removes it for nil, and synchronizes.
        var write: (Bool?) -> Void
        var restart: () -> Void

        static let system = Finder(
            read: {
                let value = CFPreferencesCopyAppValue("CreateDesktop" as CFString, "com.apple.finder" as CFString)
                if let flag = value as? Bool { return flag }
                if let text = value as? String { return !["0", "false", "no"].contains(text.lowercased()) }
                return nil
            },
            write: { value in
                guard !PresetManager.isRunningTests else { return }
                CFPreferencesSetAppValue("CreateDesktop" as CFString, value.map { $0 as CFBoolean }, "com.apple.finder" as CFString)
                CFPreferencesAppSynchronize("com.apple.finder" as CFString)
            },
            restart: {
                guard !PresetManager.isRunningTests else { return }
                let task = Process()
                task.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
                task.arguments = ["Finder"]
                // Finder relaunches itself; a failure means it was not running.
                try? task.run()
            })
    }

    static let shared = RecordingDesktopIcons(
        journal: RecordingSystemState.directory.appendingPathComponent("recording-desktop-icons.json"), finder: .system)

    let journal: URL
    var finder: Finder

    init(journal: URL, finder: Finder) {
        self.journal = journal
        self.finder = finder
    }

    /// The icons are hidden by AOM and not yet put back.
    var isHidingIcons: Bool { FileManager.default.fileExists(atPath: journal.path) }

    /// Hides the icons when they are showing. True when it changed something.
    @discardableResult
    func hide() -> Bool {
        guard !isHidingIcons else { return false }
        let current = finder.read()
        guard current ?? true else { return false }
        var entry: [String: String] = [:]
        if let current { entry["previous"] = current ? "true" : "false" }
        // No journal, no change: a crash could not undo it.
        guard RecordingSystemState.write(entry, to: journal) else { return false }
        finder.write(false)
        finder.restart()
        return true
    }

    /// Puts back what `hide()` changed; does nothing without a journal.
    func restore() {
        guard let entry = RecordingSystemState.read(journal) else { return }
        let previous = entry["previous"].map { $0 == "true" }
        let current = finder.read()
        if (current ?? true) != (previous ?? true) {
            finder.write(previous)
            finder.restart()
        } else if current != previous {
            finder.write(previous)
        }
        try? FileManager.default.removeItem(at: journal)
    }
}

/// Cameras and microphones a recording can use (3.3.3, CS-33/35 device
/// choice). Listing devices records nothing and needs no permission.
struct RecordingInputDevice: Identifiable, Equatable {
    let id: String
    let name: String

    static func cameras() -> [RecordingInputDevice] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera],
                                         mediaType: .video, position: .unspecified)
            .devices.map { RecordingInputDevice(id: $0.uniqueID, name: $0.localizedName) }
    }

    static func microphones() -> [RecordingInputDevice] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone], mediaType: .audio, position: .unspecified)
            .devices.map { RecordingInputDevice(id: $0.uniqueID, name: $0.localizedName) }
    }

    /// The stored choice when that device is connected; nil means the system
    /// default, so an unplugged camera or microphone never blocks a take.
    static func chosen(_ stored: String, among available: [String]) -> String? {
        let id = stored.trimmingCharacters(in: .whitespacesAndNewlines)
        return !id.isEmpty && available.contains(id) ? id : nil
    }
}
