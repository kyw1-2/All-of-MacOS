import AOMCore
import AppKit
import AVFoundation
import CoreMedia
import CoreGraphics
import CoreImage
import Carbon
import Foundation
@preconcurrency import ScreenCaptureKit
import SwiftUI
import os

private let recordingLog = AOMApp.log("recording")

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
    /// What of the pointer, clicks and keys the journal has.
    private var journal: AOMCursorJournal?
    private var journalTimer: Timer?
    private var journaled = (pointTime: -1.0, clicks: 0, keys: 0, activity: 0)
    /// Encoding stays off the main thread. Serial, so the final write at stop
    /// always lands after every line of the journal.
    private let sidecarQueue = DispatchQueue(label: "com.kyw.allofmacos.recording-sidecar", qos: .utility)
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
    /// 7.63: typing and scrolling marks for Smart Zoom (time and place only).
    private var activityEvents: [AOMActivityEvent] = []
    private var activityMonitor: Any?
    private var lastActivityAt: [AOMActivityEvent.Kind: Double] = [:]
    private let activityQueue = DispatchQueue(label: "com.kyw.allofmacos.recording.activity", qos: .userInitiated)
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
        let formatter = AOMFormatters.date("yyyy-MM-dd 'at' HH.mm.ss")
        let stem = "Screen Recording \(formatter.string(from: date))"
        return AOMPathPolicy.uniqueURL(directory.appendingPathComponent(stem).appendingPathExtension("mp4"), separator: "-")
    }

    func toggleRecording() {
        if isRecording { Task { try? await stopRecording() } }
        else { promptAndStartRecording() }
    }

    /// Says what is missing before an area is drawn, not after.
    private func isReady() -> Bool {
        guard let step = RecordingStep.missing().first else { return true }
        GestureHUD.shared.show(title: step.title, detail: step.detail, kind: .failure)
        return false
    }

    func recordFullscreenUnderPointer(completion: ((Bool) -> Void)? = nil) {
        guard !isRecording, !isStarting, !isStopping, !SelectionOverlayController.isActive, isReady() else { completion?(false); return }
        Task {
            do {
                let content = try await SCShareableContent.current
                guard let display = ScreenCaptureService.displayUnderPointer(in: content.displays)
                        ?? content.displays.first else { throw CaptureError.noDisplays }
                try await startRecording(globalRect: display.frame)
                completion?(isRecording)
            } catch {
                GestureHUD.shared.show(title: "Recording Failed", detail: error.localizedDescription, kind: .failure)
                completion?(false)
            }
        }
    }

    func promptAndStartRecording() {
        guard !isRecording, !isStarting, !isStopping, !SelectionOverlayController.isActive, isReady() else { return }
        SelectionOverlayController { [weak self] rect in
            guard let self, let selected = rect, selected.width >= 30, selected.height >= 30 else { return }
            Task {
                do { try await self.startRecording(globalRect: selected) }
                catch { GestureHUD.shared.show(title: "Recording Failed", detail: error.localizedDescription, kind: .failure) }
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
                HUDPresenter.shared.setCaptureSuppressed(false, source: .recording)
                RecordingCameraBubble.shared.hide()
                RecordingDesktopIcons.shared.restore()
            }
        }
        recordsEditableCursor = CaptureSettings.recordingCursorMotion
        capturesSystemPointer = Self.capturesSystemPointer(editableTrack: recordsEditableCursor,
                                                           showsCursor: CaptureSettings.recordingShowsCursor)
        recordsPointerPath = recordsEditableCursor || CaptureSettings.recordingCursorHighlight
        outputGIF = UserDefaults.standard.string(forKey: CaptureSettings.PreferenceKey.recordingOutputFormat) == "gif"
        let storedGIFFPS = UserDefaults.standard.integer(forKey: CaptureSettings.PreferenceKey.recordingGIFFPS)
        gifFPS = max(1, min(30, storedGIFFPS == 0 ? 10 : storedGIFFPS))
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
        let processID = ProcessInfo.processInfo.processIdentifier
        let ownApp = content.applications.first { $0.processID == processID }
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
        activityEvents.removeAll(); lastActivityAt.removeAll()
        inputEventsOverflowed = false; loggedSidecarFailure = nil; interruption = nil
        journal = AOMCursorJournal(movie: url); journaled = (-1, 0, 0, 0)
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
            // Hide passive HUD before the first stream can deliver pixels.
            // Controls, the camera bubble and existing AOM app exclusion
            // remain independent of this transient privacy state.
            HUDPresenter.shared.setCaptureSuppressed(true, source: .recording)
            for (index, display) in displays.enumerated() {
                let piece = globalRect.intersection(display.frame)
                // The border and controls may open after the stream starts.
                // Exclude AOM as an app, not just the windows in this snapshot.
                let filter = ownApp.map { SCContentFilter(display: display, excludingApplications: [$0], exceptingWindows: []) }
                    ?? SCContentFilter(display: display, excludingWindows: content.windows.filter {
                        $0.owningApplication?.processID == processID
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
            stayAwake()
            RecordingFocus.engage()
            startCursorSampling()
            startClickMonitoring()
            startTimer(); ScreenRecordingBarController.shared.show()
            if ownApp != nil {
                ScreenRecordingBarController.shared.showRegionBorder(globalRect)
            }
            GestureHUD.shared.show(title: "Recording Started", detail: "\(Int(globalRect.width)) × \(Int(globalRect.height))")
        } catch {
            for stream in streams { try? await stream.stopCapture() }
            await drainRenders() // 7.27.1: no append racing the cancel
            writer.cancelWriting(); cameraWriter?.cancelWriting(); try? FileManager.default.removeItem(at: AOMStudioCameraFrames.url(for: url)); try? FileManager.default.removeItem(at: AOMCursorTrack.sidecarURL(for: url)); try? FileManager.default.removeItem(at: url)
            AOMCursorJournal.remove(for: url)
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
        HUDPresenter.shared.setCaptureSuppressed(false, source: .recording)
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
                                   detail: "\(reason) Saved fragments are available for recovery when AOM next opens.", kind: .failure)
            throw writer.error ?? CaptureError.captureFailed("The recording could not finalize. Its fragments have been retained.")
        }
        if needsMix {
            do { try await RecordingExportService.mixRecordedAudio(in: url) }
            catch {
                GestureHUD.shared.show(title: "Audio Mix Warning",
                                       detail: "Both audio tracks were saved, but could not be mixed: \(error.localizedDescription)",
                                       kind: .failure)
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
        // 7.59 (line audit W09): the take leaves the recovery list only after
        // the history index that now lists it has been written.
        CaptureHistory.afterPendingWrites { Task { @MainActor in RecordingRecovery.remove(url) } }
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
                else { GestureHUD.shared.show(title: "GIF Saved — \(outcome.title)", detail: outcome.detail, kind: .failure) }
            } catch {
                GestureHUD.shared.show(title: "GIF Export Failed", detail: "MP4 retained. \(error.localizedDescription)", kind: .failure)
                warnings.append("GIF export failed: \(error.localizedDescription)")
            }
        } else {
            GestureHUD.shared.show(title: outcome.title, detail: outcome.detail, kind: outcome.event == "saved" ? .completed : .failure)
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
                GestureHUD.shared.show(title: "Recording could not restart", detail: error.localizedDescription, kind: .failure)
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
            // clearSession() drops the service's references before the stop
            // requests. The local streams still own the actual capture.
            HUDPresenter.shared.setCaptureSuppressed(false, source: .recording)
            // 7.27.1: frames already on the render queue finish before the
            // writers are cancelled (they were appended to a cancelled writer).
            await drainRenders()
            writer?.cancelWriting(); cameraWriter?.cancelWriting()
            if let url {
                try? FileManager.default.removeItem(at: url); try? FileManager.default.removeItem(at: AOMStudioCameraFrames.url(for: url))
                // Behind any periodic sidecar write still running, so a
                // discarded take cannot leave its pointer/keystroke track.
                sidecarQueue.async {
                    try? FileManager.default.removeItem(at: AOMCursorTrack.sidecarURL(for: url))
                    AOMCursorJournal.remove(for: url)
                }
                RecordingRecovery.remove(url)
            }
            if announce { GestureHUD.shared.show(title: "Recording Discarded", detail: "") }
        }
    }

    // MARK: Sleep

    /// 9.2: holds the display and the Mac awake for the length of a take.
    /// Nothing did, so a long one that nobody touched could end with the
    /// display's sleep.
    private var awake: NSObjectProtocol?
    private var sleepObserver: NSObjectProtocol?

    private func stayAwake() {
        letSleep()
        awake = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleDisplaySleepDisabled], reason: "Recording the screen")
        // Heard where it is posted, not through the main queue: what closes
        // the movie needs that queue while this waits.
        sleepObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willSleepNotification, object: nil,
                                                                          queue: nil) { [weak self] _ in
            MainActor.assumeIsolated { self?.finishBeforeSleep() }
        }
    }

    private func letSleep() {
        if let awake { ProcessInfo.processInfo.endActivity(awake) }
        awake = nil
        if let sleepObserver { NSWorkspace.shared.notificationCenter.removeObserver(sleepObserver) }
        sleepObserver = nil
    }

    /// The lid was closed or Sleep chosen. macOS waits up to half a minute for
    /// this to return: the movie is closed first, and what was recorded is
    /// there after the wake instead of as fragments to recover.
    private func finishBeforeSleep() {
        guard isRecording, !isStopping else { return }
        interruption = "The Mac went to sleep."
        Task { _ = try? await stopRecording() }
        let end = Date().addingTimeInterval(20)
        while writer != nil, Date() < end { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05)) }
    }

    private func clearSession() {
        letSleep()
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
        activityEvents.removeAll(keepingCapacity: false)
        journal = nil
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
            catch { GestureHUD.shared.show(title: "Recording Interrupted", detail: error.localizedDescription, kind: .failure) }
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
                if !input.append(adjusted) {
                    let reason = self.writer?.error?.localizedDescription ?? "unknown"
                    recordingLog.error("Audio error: \(reason, privacy: .public)")
                }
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
        var camera: (image: CIImage, writer: AVAssetWriter, input: AVAssetWriterInput,
                     adaptor: AVAssetWriterInputPixelBufferAdaptor, pool: CVPixelBufferPool)?
        if let image = cameraImage, image.extent.width > 0, image.extent.height > 0,
           let cameraWriter, cameraWriter.status == .writing {
            if !cameraStarted { cameraWriter.startSession(atSourceTime: pts); cameraStarted = true }
            if let cameraInput, cameraInput.isReadyForMoreMediaData, let adaptor = cameraAdaptor, let pool = adaptor.pixelBufferPool {
                camera = (image, cameraWriter, cameraInput, adaptor, pool)
            }
        }
        guard let videoInput else { return }
        let wantsFirstImage = firstImage == nil && !firstImageRequested
        if wantsFirstImage { firstImageRequested = true }
        lastVideoTime = pts
        rendersInFlight += 1
        renderQueue.async { [weak self] in
            context.render(canvas, to: destination)
            // 7.27.1: readiness and the writer's state are checked again here,
            // just before the append; up to two frames are queued, and the
            // first one's append can leave the input not ready for the second.
            if let camera, camera.writer.status == .writing, camera.input.isReadyForMoreMediaData {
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
            let appended = writer.status == .writing && videoInput.isReadyForMoreMediaData
                && adaptor.append(destination, withPresentationTime: pts)
            let first = appended && wantsFirstImage ? context.createCGImage(canvas, from: canvas.extent) : nil
            AOMMain.async {
                guard let self else { return }
                self.rendersInFlight = max(0, self.rendersInFlight - 1)
                if let first, self.firstImage == nil { self.firstImage = first }
                else if wantsFirstImage, first == nil { self.firstImageRequested = false }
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
                       activity: activityEvents, pointerInVideo: recordsPointerPath ? capturesSystemPointer : nil)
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
        activityMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown, .scrollWheel]) { [weak self] event in
            MainActor.assumeIsolated { self?.recordActivity(event) }
        }
    }

    /// At most one mark of each kind every half second. Typing is a key
    /// without ⌘ or ⌃, placed at the caret when the app tells (read off the
    /// main thread), else at the pointer.
    private func recordActivity(_ event: NSEvent) {
        let kind: AOMActivityEvent.Kind = event.type == .scrollWheel ? .scrolling : .typing
        if kind == .typing, !event.modifierFlags.isDisjoint(with: [.command, .control]) { return }
        guard let time = recordingTime(), time - (lastActivityAt[kind] ?? -.infinity) >= 0.5 else { return }
        guard activityEvents.count < 60_000 else { inputEventsOverflowed = true; return }
        lastActivityAt[kind] = time
        let mouse = NSEvent.mouseLocation
        let pointer = CGPoint(x: mouse.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - mouse.y)
        let rect = recordingRect
        activityQueue.async { [weak self] in
            let caret = kind == .typing ? AOMAX.caretRect() : nil
            let place = caret.map { CGPoint(x: $0.midX, y: $0.midY) } ?? pointer
            let x = (place.x - rect.minX) / rect.width, y = (place.y - rect.minY) / rect.height
            guard (0...1).contains(x), (0...1).contains(y) else { return }
            AOMMain.async {
                // One serial queue keeps the marks in time order.
                guard let self, self.isRecording, (self.activityEvents.last?.time ?? 0) <= time else { return }
                self.activityEvents.append(AOMActivityEvent(time: time, x: x, y: y, kind: kind))
            }
        }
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
        if let activityMonitor { NSEvent.removeMonitor(activityMonitor); self.activityMonitor = nil }
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor); self.keyMonitor = nil }
        if let localKeyMonitor { NSEvent.removeMonitor(localKeyMonitor); self.localKeyMonitor = nil }
    }

    private func startCursorSampling() {
        stopCursorSampling()
        let writer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.keepJournal() }
        }
        writer.tolerance = 0.2
        RunLoop.main.add(writer, forMode: .common)
        journalTimer = writer
        // 9.2: only for what draws the pointer or its highlight afterwards.
        // Every take followed it 60 times a second and threw the path away.
        guard recordsPointerPath else { return }
        let sampler = Timer(timeInterval: AOMCursorSampler.recordingSpacing, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.sampleCursor() }
        }
        RunLoop.main.add(sampler, forMode: .common)
        cursorSampler = sampler
    }
    private func sampleCursor() {
        guard isRecording, !isPaused, let start = firstSampleTime else { return }
        let mouse = NSEvent.mouseLocation
        let sx = (mouse.x - recordingRect.minX) / recordingRect.width
        let sy = ((NSScreen.screens.first?.frame.maxY ?? 0) - mouse.y - recordingRect.minY) / recordingRect.height
        let seconds = CMTimeGetSeconds(CMTimeSubtract(CMTimeSubtract(CMClockGetTime(CMClockGetHostTimeClock()), pausedDuration), start))
        guard sx.isFinite, sy.isFinite, seconds.isFinite, seconds >= 0 else { return }
        cursorSamples.append(AOMCursorPoint(time: seconds, x: Double(min(1, max(0, sx))), y: Double(min(1, max(0, sy))), visible: (0...1).contains(sx) && (0...1).contains(sy)))
    }

    /// Adds what came since the last line, encoded and written off the main
    /// thread, for the recovery of a take that doesn't end by itself.
    private func keepJournal() {
        guard isRecording, let journal, let url = outputURL else { return }
        let points = cursorSamples.points
        let first = points.lastIndex { $0.time <= journaled.pointTime }.map { $0 + 1 } ?? 0
        let news = AOMCursorTrack(points: Array(points[first...]), clicks: Array(clickEvents[journaled.clicks...]),
                                  keystrokes: Array(keyEvents[journaled.keys...]), activity: Array(activityEvents[journaled.activity...]),
                                  pointerInVideo: recordsPointerPath ? capturesSystemPointer : nil)
        guard !news.points.isEmpty || clickEvents.count + keyEvents.count + activityEvents.count > journaled.clicks + journaled.keys + journaled.activity else { return }
        journaled = (points.last?.time ?? journaled.pointTime, clickEvents.count, keyEvents.count, activityEvents.count)
        sidecarQueue.async { [weak self] in
            let failure: String?
            do { try journal.add(news); failure = nil } catch { failure = error.localizedDescription }
            guard let failure else { return }
            AOMMain.async {
                guard let self, failure != self.loggedSidecarFailure else { return }
                self.loggedSidecarFailure = failure
                RecordingEventLog.record("sidecar-write-failed", file: url, detail: failure)
            }
        }
    }

    /// Writes the final input track after every periodic write, off main.
    private func writeFinalTrack(_ track: AOMCursorTrack, for url: URL) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            sidecarQueue.async {
                do {
                    try track.write(for: url)
                    AOMCursorJournal.remove(for: url)
                    continuation.resume()
                } catch { continuation.resume(throwing: error) }
            }
        }
    }
    private func stopCursorSampling() {
        cursorSampler?.invalidate(); cursorSampler = nil
        journalTimer?.invalidate(); journalTimer = nil
    }
    private func startTimer() {
        stopTimer()
        // 9.2: in every mode of the run loop. A menu of AOM's, a slider or a
        // scroll bar in use runs it in another one, and the movie stood still
        // for as long, with the sound going on.
        let frames = Timer(timeInterval: 1.0 / Double(CaptureSettings.recordingFPS), repeats: true) { [weak self] _ in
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
        RunLoop.main.add(frames, forMode: .common)
        timer = frames
    }
    private func stopTimer() { timer?.invalidate(); timer = nil }
    private static func makeFallbackThumbnail(size: CGSize) -> CGImage {
        let context = AOMBitmap.context(width: 400, height: 240)!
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
        alert.informativeText = "AOM found \(recordings.count) interrupted recording(s). Recover the saved video fragments, keep them for later, or move them to the Trash. The last few seconds may be unavailable."
        alert.addButton(withTitle: "Recover"); alert.addButton(withTitle: "Later"); alert.addButton(withTitle: "Discard")
        let response = alert.runModal()
        if response == .alertThirdButtonReturn {
            // 7.59 (line audit W09): the list holds paths, not file identities,
            // so Discard moves what is there now to the Trash, never deletes it.
            for url in recordings {
                do { try FileManager.default.trashItem(at: url, resultingItemURL: nil) } catch {
                    RecordingEventLog.record("discard-failed", file: url, detail: error.localizedDescription)
                    continue
                }
                RecordingRecovery.remove(url)
            }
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

// MARK: - Floating CleanShot X-style Recording Control Bar
