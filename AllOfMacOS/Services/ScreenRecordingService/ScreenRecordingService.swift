import AOMCore
import AppKit
import AVFoundation
import CoreMedia
import CoreGraphics
import CoreImage
import Carbon
import Darwin
import Foundation
@preconcurrency import ScreenCaptureKit
import SwiftUI

/// The movie grows during a take. Keep its inode live until cleanup, even
/// if another file replaces its name while the streams are stopping.
struct RecordingOutput {
    private let url: URL
    private let handle: FileHandle

    init?(_ url: URL) {
        let fd = Darwin.open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG else {
            Darwin.close(fd)
            return nil
        }
        self.url = url
        handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    }

    var isCurrent: Bool {
        var original = stat(), current = stat()
        return fstat(handle.fileDescriptor, &original) == 0 && lstat(url.path, &current) == 0
            && original.st_dev == current.st_dev && original.st_ino == current.st_ino
    }

    func discard() {
        if isCurrent { _ = unlink(url.path) }
    }

    func moveToTrash() -> Bool {
        isCurrent && (try? FileManager.default.trashItem(at: url, resultingItemURL: nil)) != nil
    }
}

/// Captures each intersecting display into a shared, pause-aware movie timeline.
@MainActor
final class ScreenRecordingService: NSObject, ObservableObject, SCStreamOutput, SCStreamDelegate {
    static let shared = ScreenRecordingService()
    @Published private(set) var isRecording = false
    @Published private(set) var isPaused = false
    @Published private(set) var elapsedSeconds = 0
    private var streams: [SCStream] = []
    private var movie: RecordingPipeline.Movie?
    private var cameraMovie: RecordingPipeline.Camera?
    private var pipeline: RecordingPipeline?
    /// The same for the capture's queues, which hand over what comes.
    private nonisolated let feed = AOMLocked<RecordingPipeline?>(nil)
    private var outputURL: URL?
    private var screenOutput: RecordingOutput?
    private var cameraOutput: RecordingOutput?
    private var recordingRect = CGRect.zero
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
    /// Free space required on the save volume before a take starts.
    nonisolated static let minimumFreeBytes: Int64 = 2_000_000_000
    /// A take that becomes a GIF stops here, in seconds.
    private nonisolated static let longestGIF = 120.0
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
    private var camera: RecordingCameraSource?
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

    private override init() { super.init() }

    /// A take's own files, the movie first. The journal of its pointer is
    /// written on `sidecarQueue`.
    nonisolated static func files(of movie: URL) -> [URL] {
        [movie, AOMStudioCameraFrames.url(for: movie), AOMCursorTrack.sidecarURL(for: movie)]
    }

    static func uniqueRecordingURL(in directory: URL, at date: Date = Date()) -> URL {
        let formatter = AOMFormatters.date("yyyy-MM-dd 'at' HH.mm.ss")
        let stem = "Screen Recording \(formatter.string(from: date))"
        return AOMPathPolicy.uniqueURL(directory.appendingPathComponent(stem).appendingPathExtension("mp4"), separator: "-") { movie in
            (files(of: movie) + [AOMCursorJournal.url(for: movie), AOMStudioSourceLink.url(for: movie)]).contains {
                FileManager.default.fileExists(atPath: $0.path) || AOMPathPolicy.isSymlink($0)
            }
        }
    }

    func toggleRecording(isCancelled: @escaping () -> Bool = { false },
                         onSaved: (@MainActor (CaptureHistoryEntry) -> Void)? = nil, completion: ((Bool) -> Void)? = nil) {
        guard !isCancelled() else { completion?(false); return }
        if isRecording {
            Self.finishTake({ try await self.stopRecording(onSaved: onSaved) }, completion: completion)
        } else {
            promptAndStartRecording(isCancelled: isCancelled, completion: completion)
        }
    }

    static func finishTake(_ stop: @escaping @MainActor () async throws -> URL?, completion: ((Bool) -> Void)?) {
        Task { @MainActor in
            do {
                let saved = try await stop()
                completion?(saved != nil)
            } catch { completion?(false) }
        }
    }

    /// Says what is missing before an area is drawn, not after.
    private func isReady() -> Bool {
        guard let step = RecordingStep.missing().first else { return true }
        GestureHUD.shared.show(title: step.title, detail: step.detail, kind: .failure)
        return false
    }

    /// 9.3.1: while the last take is finished (its layers are drawn, for a long
    /// one that takes minutes) Record did nothing and didn't say why.
    private func isFree() -> Bool {
        guard isStopping else { return true }
        GestureHUD.shared.show(title: "Still Finishing the Last Recording", detail: "Record again when it is saved.", kind: .busy)
        return false
    }

    func recordFullscreenUnderPointer(completion: ((Bool) -> Void)? = nil) {
        guard !isRecording, !isStarting, isFree(), !SelectionOverlayController.isActive, isReady() else { completion?(false); return }
        isStarting = true
        Task {
            do {
                let content = try await ScreenCaptureService.recordingContent()
                isStarting = false
                guard let display = ScreenCaptureService.displayUnderPointer(in: content.displays)
                        ?? content.displays.first else { throw CaptureError.noDisplays }
                try await startRecording(globalRect: display.frame)
                completion?(isRecording)
            } catch {
                isStarting = false
                GestureHUD.shared.show(title: "Recording Failed", detail: error.localizedDescription, kind: .failure)
                completion?(false)
            }
        }
    }

    func promptAndStartRecording(isCancelled: @escaping () -> Bool = { false }, completion: ((Bool) -> Void)? = nil) {
        guard !isRecording, !isStarting, isFree(), !SelectionOverlayController.isActive, isReady() else {
            completion?(false); return
        }
        SelectionOverlayController { [weak self] rect in
            guard let self, let selected = rect, selected.width >= 30, selected.height >= 30 else {
                completion?(false); return
            }
            Task { @MainActor in
                guard !isCancelled(), !self.isRecording, !self.isStarting, !self.isStopping else {
                    completion?(false); return
                }
                do {
                    try await self.startRecording(globalRect: selected)
                    completion?(self.isRecording)
                } catch {
                    GestureHUD.shared.show(title: "Recording Failed", detail: error.localizedDescription, kind: .failure)
                    completion?(false)
                }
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
        let content = try await ScreenCaptureService.recordingContent()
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
        guard writer.canAdd(video) else { throw CaptureError.captureFailed("Can't configure the video encoder.") }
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
            guard writer.canAdd(track) else { throw CaptureError.captureFailed("Can't configure the audio encoder.") }
            writer.add(track)
            return track
        }
        var systemTrack: AVAssetWriterInput?
        var micTrack: AVAssetWriterInput?
        if wantsComputer { systemTrack = try audioTrack() }
        if wantsMic { micTrack = try audioTrack() }
        guard writer.startWriting() else { throw writer.error ?? CaptureError.captureFailed("Couldn't start recording.") }
        let movie = RecordingPipeline.Movie(writer: writer, video: video, pictures: adaptor, sound: systemTrack, microphone: micTrack)
        screenOutput = RecordingOutput(url)
        self.movie = movie
        outputURL = url; recordingRect = globalRect; recordedScale = effectiveScale
        isPaused = false; elapsedSeconds = 0
        cursorSamples.removeAll(); clickEvents.removeAll(); keyEvents.removeAll()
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
                guard cameraWriter.canAdd(cameraInput) else { throw CaptureError.captureFailed("Can't save editable camera track.") }
                cameraWriter.add(cameraInput)
                let cameraAdaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: cameraInput, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 640, kCVPixelBufferHeightKey as String: 640, kCVPixelBufferIOSurfacePropertiesKey as String: [:]])
                guard cameraWriter.startWriting() else { throw cameraWriter.error ?? CaptureError.captureFailed("Can't start camera track.") }
                cameraOutput = RecordingOutput(cameraURL)
                cameraMovie = RecordingPipeline.Camera(writer: cameraWriter, video: cameraInput, pictures: cameraAdaptor)
            }
            let pipeline = RecordingPipeline(movie: movie, camera: cameraMovie, size: CGSize(width: width, height: height)) { [weak self] in self?.heard($0) }
            self.pipeline = pipeline
            feed.value = pipeline
            if CaptureSettings.recordingCameraOverlay {
                let camera = RecordingCameraSource()
                camera.onFrame = { pipeline.take(camera: $0) }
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
                // One display that fills the movie gives it its pictures as
                // they are: cut to the even size the encoder takes.
                let fills = displays.count == 1 && piece == globalRect
                let source = fills ? CGRect(x: piece.minX, y: piece.minY, width: CGFloat(width) / effectiveScale, height: CGFloat(height) / effectiveScale) : piece
                config.sourceRect = source.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
                config.width = fills ? width : max(2, Int(piece.width * effectiveScale))
                config.height = fills ? height : max(2, Int(piece.height * effectiveScale))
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
                // The movie takes the pictures as they are and holds a few.
                config.queueDepth = 8; config.pixelFormat = kCVPixelFormatType_32BGRA
                config.colorSpaceName = CGColorSpace.sRGB
                config.captureResolution = .best
                config.capturesAudio = wantsComputer && index == 0
                config.sampleRate = 48_000; config.channelCount = 2
                config.excludesCurrentProcessAudio = true
                let stream = SCStream(filter: filter, configuration: config, delegate: self)
                try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: pipeline.screenQueue)
                if index == 0 {
                    if wantsComputer { try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: pipeline.soundQueue) }
                    if wantsMic, #available(macOS 15.0, *) {
                        try stream.addStreamOutput(self, type: .microphone, sampleHandlerQueue: pipeline.soundQueue)
                    }
                }
                streams.append(stream)
                pipeline.expect(stream, at: fills ? CGRect(x: 0, y: 0, width: width, height: height)
                    : CGRect(x: (piece.minX - globalRect.minX) * effectiveScale, y: (globalRect.maxY - piece.maxY) * effectiveScale,
                             width: piece.width * effectiveScale, height: piece.height * effectiveScale))
                try await stream.startCapture()
                // A previously started display can disappear while this one starts.
                if let interruption { throw CaptureError.captureFailed(interruption) }
            }
            isRecording = true
            stayAwake()
            RecordingFocus.engage()
            startCursorSampling()
            startClickMonitoring()
            // A picture each tick of its own clock, menus and sliders or not.
            pipeline.start(framesPerSecond: CaptureSettings.recordingFPS); ScreenRecordingBarController.shared.show(for: globalRect)
            if ownApp != nil {
                ScreenRecordingBarController.shared.showRegionBorder(globalRect)
            }
            GestureHUD.shared.show(title: "Recording Started", detail: "\(Int(globalRect.width)) × \(Int(globalRect.height))")
        } catch {
            for stream in streams { try? await stream.stopCapture() }
            await pipeline?.finish() // 7.27.1: no append racing the cancel
            writer.cancelWriting()
            if let cameraMovie {
                cameraMovie.writer.cancelWriting()
                cameraOutput?.discard()
            }
            (screenOutput ?? RecordingOutput(url))?.discard()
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
            pipeline?.resume()
            isPaused = false
            startCursorSampling()
            if recordsPointerPath { sampleCursor() }
        } else {
            pipeline?.pause()
            isPaused = true
            stopCursorSampling()
            keepJournal()
        }
    }

    func stopRecording(onSaved: (@MainActor (CaptureHistoryEntry) -> Void)? = nil) async throws -> URL? {
        guard isRecording, !isStopping else { return nil }
        isStopping = true
        CaptureCoordinator.shared.beginMovieSave()
        var committed = false
        defer {
            isStopping = false
            if !committed { CaptureCoordinator.shared.endMovieSave(nil) }
        }
        isRecording = false; pipeline?.close(); stopCursorSampling(); stopOverlays()
        RecordingFocus.release()
        let bubblePlacement = RecordingCameraBubble.shared.placement(recording: recordingRect)
        RecordingCameraBubble.shared.hide()
        ScreenRecordingBarController.shared.hide()
        for stream in streams { try? await stream.stopCapture() }
        streams.removeAll()
        HUDPresenter.shared.setCaptureSuppressed(false, source: .recording)
        // After the last frame, so the icons coming back are never recorded.
        RecordingDesktopIcons.shared.restore()
        await pipeline?.finish()
        guard let movie, let url = outputURL else { clearSession(); return nil }
        let writer = movie.writer
        movie.video.markAsFinished(); movie.sound?.markAsFinished(); movie.microphone?.markAsFinished()
        let hasFrames = pipeline?.hasPictures == true
        let needsMix = movie.sound != nil && movie.microphone != nil
        let thumb = pipeline?.thumbnail ?? Self.makeFallbackThumbnail(size: recordingRect.size)
        let rect = recordingRect; let scale = recordedScale; let points = cursorSamples.points
        let telemetry = currentTrack(points: points)
        let takeJournal = journal
        // One that couldn't be opened as it began is looked up by its name, as before 9.17.
        let screenFile = screenOutput ?? RecordingOutput(url), cameraFile = cameraOutput
        let overflowed = inputEventsOverflowed
        let interruption = self.interruption
        let cameraWriter = cameraMovie?.writer
        cameraMovie?.video.markAsFinished()
        // Without a picture there is nothing to close: neither movie has begun.
        if cameraWriter?.status == .writing { if hasFrames { await cameraWriter?.finishWriting() } else { cameraWriter?.cancelWriting() } }
        let wantsGIF = outputGIF; let animationFPS = gifFPS
        let wantsRipples = CaptureSettings.recordingClickIndicators
        if writer.status == .writing { if hasFrames { await writer.finishWriting() } else { writer.cancelWriting() } }
        clearSession()
        guard hasFrames else {
            // 9.3.1: it ended before the first picture. The empty file was kept
            // and offered for recovery at each launch, which could never work.
            let reason = interruption ?? "It ended before the screen gave a picture."
            screenFile?.discard()
            cameraFile?.discard()
            sidecarQueue.async { takeJournal?.removeOwnedFile() }
            RecordingRecovery.remove(url)
            RecordingEventLog.record("empty", file: url, detail: reason)
            GestureHUD.shared.show(title: "Nothing Was Recorded", detail: reason, kind: .failure)
            throw CaptureError.captureFailed("Nothing was recorded. \(reason)")
        }
        guard writer.status == .completed else {
            // Preserve fragments and the journal for the recovery flow.
            let reason = interruption ?? writer.error?.localizedDescription ?? "The movie could not be finalized."
            RecordingEventLog.record("interrupted", file: url, detail: reason)
            GestureHUD.shared.show(title: "Recording Interrupted",
                                   detail: "\(reason) Saved fragments are available for recovery when AOM next opens.", kind: .failure)
            throw writer.error ?? CaptureError.captureFailed("The recording could not finalize. Its fragments have been retained.")
        }
        if needsMix {
            do { try await RecordingExportService.mixRecordedAudio(in: url) }
            catch let error as AOMFileSlot.Failure {
                // A different movie must not receive this take's keys or camera.
                GestureHUD.shared.show(title: "Recording Changed", detail: error.localizedDescription, kind: .failure)
                throw error
            }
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
        do { try await writeFinalTrack(telemetry, for: url, journal: takeJournal) }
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
        let entry = CaptureHistory.shared.add(result, url: presentation), isKept = CaptureSettings.historyCapacity > 0
        // 7.59 (line audit W09): the take leaves the recovery list only after
        // the history index that now lists it has been written.
        // 9.6.2: and lists it for certain. On a full disk it was in neither.
        CaptureHistory.afterPendingWrites { isListed in
            if isListed(entry.id) || !isKept { Task { @MainActor in RecordingRecovery.remove(url) } }
        }
        committed = true
        CaptureCoordinator.shared.endMovieSave(entry)
        CaptureCoordinator.shared.showRecordingOverlay(for: entry)
        let outcome = Self.stopOutcome(interruption: interruption, warnings: warnings, file: presentation.lastPathComponent)
        if wantsGIF {
            GestureHUD.shared.show(title: "Creating GIF", detail: "The MP4 source has been saved.")
            do {
                let duration = try await RecordingExportService.duration(for: url)
                // 9.3.1: a take stopped at the limit is a little longer, and
                // with the main thread busy it was too long to export.
                let gif = try await RecordingExportService.gif(source: url, start: 0, end: min(duration, Self.longestGIF), fps: animationFPS,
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
        onSaved?(entry)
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

    /// CleanShot's Restart: record the same area again with the same options,
    /// without re-selecting it. 9.6.2: the take before goes to the Trash; one
    /// wrong click had it deleted, also when no new one could start.
    func restartRecording() {
        guard isRecording, !isStopping else { return }
        let rect = recordingRect
        // Focus and hidden desktop icons carry over into the new take.
        var previous = ""
        cancelRecording(announce: false, releasesFocus: false, restoresDesktopIcons: false, toTrash: true) {
            previous = $0 ? "The take before is in the Trash." : "The previous recording was kept for recovery."
        }
        Task { @MainActor in
            for _ in 0..<80 where isStopping { try? await Task.sleep(for: .milliseconds(50)) }
            do {
                guard !isStopping else { throw CaptureError.captureFailed("macOS is still closing the last take. Record again in a moment.") }
                try await startRecording(globalRect: rect)
                if isRecording { GestureHUD.shared.show(title: "Recording Restarted", detail: previous) }
            } catch {
                GestureHUD.shared.show(title: "Recording could not restart", detail: "\(error.localizedDescription) \(previous)", kind: .failure)
            }
            // No new take: give back what the first one changed.
            if !isRecording {
                RecordingFocus.release()
                RecordingDesktopIcons.shared.restore()
            }
        }
    }

    enum Cancellation { case discard, finish, keep, trash }

    nonisolated static func cancellation(toTrash: Bool, hasPictures: Bool, status: AVAssetWriter.Status?) -> Cancellation {
        guard toTrash, hasPictures else { return .discard }
        if status == .writing { return .finish }
        return status == .completed ? .trash : .keep
    }

    func cancelRecording(announce: Bool = true, releasesFocus: Bool = true, restoresDesktopIcons: Bool = true,
                         toTrash: Bool = false, onTrash: ((Bool) -> Void)? = nil) {
        guard isRecording, !isStopping else { return }
        isStopping = true; isRecording = false
        if releasesFocus { RecordingFocus.release() }
        if restoresDesktopIcons { RecordingDesktopIcons.shared.restore() }
        RecordingCameraBubble.shared.hide()
        pipeline?.close(); stopCursorSampling(); stopOverlays(); ScreenRecordingBarController.shared.hide()
        let activeStreams = streams; let old = movie, oldCamera = cameraMovie; let writer = movie?.writer; let cameraWriter = cameraMovie?.writer; let url = outputURL
        let pipeline = pipeline
        let takeJournal = journal
        let screenFile = screenOutput ?? url.flatMap(RecordingOutput.init), cameraFile = cameraOutput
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
            await pipeline?.finish()
            let action = Self.cancellation(toTrash: toTrash, hasPictures: pipeline?.hasPictures == true, status: writer?.status)
            if action != .discard {
                if action == .finish {
                    old?.video.markAsFinished(); old?.sound?.markAsFinished(); old?.microphone?.markAsFinished()
                    await writer?.finishWriting()
                }
                if cameraWriter?.status == .writing {
                    oldCamera?.video.markAsFinished()
                    await cameraWriter?.finishWriting()
                }
                await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in sidecarQueue.async { done.resume() } }
                guard let url, writer?.status == .completed else { onTrash?(false); return }
                // A disk without a Trash keeps it where it is, and in the list of takes to recover.
                if screenFile?.moveToTrash() == true {
                    _ = cameraFile?.moveToTrash()
                    sidecarQueue.async { takeJournal?.removeOwnedFile() }
                    RecordingRecovery.remove(url)
                    onTrash?(true)
                } else { onTrash?(false) }
                return
            }
            writer?.cancelWriting(); cameraWriter?.cancelWriting()
            if let url {
                screenFile?.discard()
                cameraFile?.discard()
                // Behind any periodic sidecar write still running, so a
                // discarded take cannot leave its pointer/keystroke track.
                sidecarQueue.async { takeJournal?.removeOwnedFile() }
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
        while movie != nil, Date() < end { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05)) }
    }

    private func clearSession() {
        letSleep()
        stopOverlays(); stopCursorSampling()
        streams.removeAll()
        feed.value = nil; pipeline = nil; movie = nil; cameraMovie = nil
        screenOutput = nil; cameraOutput = nil
        outputURL = nil; isPaused = false
        cursorSamples.removeAll()
        // 7.27: up to 120,000 input events stayed until the next recording.
        clickEvents.removeAll(keepingCapacity: false); keyEvents.removeAll(keepingCapacity: false)
        activityEvents.removeAll(keepingCapacity: false)
        journal = nil
    }

    nonisolated func stream(_ stream: SCStream, didStopWithError error: Error) {
        let reason = error.localizedDescription
        Task { @MainActor [weak self] in
            guard let self, self.streams.contains(where: { $0 === stream }), !self.isStopping,
                  self.isStarting || self.isRecording else { return }
            // Permission revoked, display gone…: the take is saved but must
            // not be announced as a normal stop.
            self.interruption = "macOS stopped the screen capture: \(reason)."
            guard self.isRecording else { return }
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
        guard let pipeline = feed.value else { return }
        if type == .screen {
            if let picture = CMSampleBufferGetImageBuffer(buffer) { pipeline.take(picture, from: stream, at: CMSampleBufferGetPresentationTimeStamp(buffer)) }
        } else if #available(macOS 15.0, *), type == .microphone {
            pipeline.take(buffer, fromMicrophone: true)
        } else {
            pipeline.take(buffer, fromMicrophone: false)
        }
    }

    private func heard(_ news: RecordingPipeline.News) {
        guard isRecording, !isStopping else { return }
        switch news {
        case .elapsed(let seconds):
            elapsedSeconds = seconds
            if outputGIF, Double(seconds) >= Self.longestGIF { Task { _ = try? await stopRecording() } }
        case .failed(let reason):
            // Stop and say why; the fragments stay recoverable.
            interruption = "The movie writer failed: \(reason)."
            Task { _ = try? await stopRecording() }
        }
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
        // 9.6.2: only keys for the window that is in the recording. All Keys
        // took what was typed on another display along.
        guard Self.isTyped(in: Self.frontWindow(), recording: recordingRect) else { return }
        // By default only shortcuts and navigation keys are shown, so ordinary
        // typed text is not copied into the overlay; "All Keys" opts in.
        // Password fields (Secure Input) are always excluded above.
        // 9.2: ⌘C reads "⌘C", not "⌘ㅊ", while Korean is on.
        let isShortcut = !event.modifierFlags.isDisjoint(with: [.command, .control, .option])
        guard let label = Self.keystrokeLabel(keyCode: event.keyCode, flags: event.modifierFlags,
                                              characters: isShortcut ? AOMKeyLetter.of(event) : event.charactersIgnoringModifiers,
                                              allKeys: CaptureSettings.recordingKeystrokesAllKeys,
                                              shortcutModifiers: Self.modifierFlags(CaptureSettings.recordingKeystrokeModifiers)) else { return }
        guard let time = recordingTime() else { return }
        guard keyEvents.count < 60_000 else { inputEventsOverflowed = true; return }
        keyEvents.append(AOMKeystrokeEvent(time: time, label: label))
    }

    /// Pure: keys go to the front app's window; without one (the desktop) to
    /// what is seen everywhere.
    nonisolated static func isTyped(in window: CGRect?, recording area: CGRect) -> Bool {
        window.map { !$0.intersection(area).isEmpty } ?? true
    }

    /// Where the front app's first window is, top-left origin.
    private static func frontWindow() -> CGRect? {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return nil }
        if let focused = AOMAX.element(AOMAX.app(pid), kAXFocusedWindowAttribute), let frame = AOMAX.frame(of: focused) { return frame }
        return OnScreenWindow.current().first { $0.pid == pid && $0.layer == 0 && $0.alpha > 0 }?.bounds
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
        isRecording && !isPaused ? pipeline?.time() : nil
    }

    private func startClickMonitoring() {
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        // 9.3.1: noted as it is heard. In a task of its own it had the time and
        // the place of the pointer a little later.
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] event in
            MainActor.assumeIsolated { self?.recordClick(event) }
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
        let rect = recordingRect, take = outputURL
        activityQueue.async { [weak self] in
            let caret = kind == .typing ? AOMAX.caretRect() : nil
            let place = caret.map { CGPoint(x: $0.midX, y: $0.midY) } ?? pointer
            let x = (place.x - rect.minX) / rect.width, y = (place.y - rect.minY) / rect.height
            guard (0...1).contains(x), (0...1).contains(y) else { return }
            AOMMain.async {
                // One serial queue keeps the marks in time order.
                guard let self, self.isRecording, self.outputURL == take, (self.activityEvents.last?.time ?? 0) <= time else { return }
                self.activityEvents.append(AOMActivityEvent(time: time, x: x, y: y, kind: kind))
                if self.isPaused { self.keepJournal() }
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
        camera?.stop(); camera = nil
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
            MainActor.assumeIsolated { self?.sampleCursor() }
        }
        RunLoop.main.add(sampler, forMode: .common)
        cursorSampler = sampler
    }
    private func sampleCursor() {
        guard let seconds = recordingTime() else { return }
        let mouse = NSEvent.mouseLocation
        let sx = (mouse.x - recordingRect.minX) / recordingRect.width
        let sy = ((NSScreen.screens.first?.frame.maxY ?? 0) - mouse.y - recordingRect.minY) / recordingRect.height
        guard sx.isFinite, sy.isFinite else { return }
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
    private func writeFinalTrack(_ track: AOMCursorTrack, for url: URL, journal: AOMCursorJournal?) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            sidecarQueue.async {
                do {
                    try track.write(for: url, replacingExisting: false)
                    journal?.removeOwnedFile()
                    continuation.resume()
                } catch { continuation.resume(throwing: error) }
            }
        }
    }
    private func stopCursorSampling() {
        cursorSampler?.invalidate(); cursorSampler = nil
        journalTimer?.invalidate(); journalTimer = nil
    }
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
        let response = AOMOverlayActivation.runModal(alert)
        if response == .alertThirdButtonReturn {
            // 7.59 (line audit W09): the list holds paths, not file identities,
            // so Discard moves what is there now to the Trash, never deletes it.
            for url in recordings {
                do { try FileManager.default.trashItem(at: url, resultingItemURL: nil) } catch {
                    RecordingEventLog.record("discard-failed", file: url, detail: error.localizedDescription)
                    continue
                }
                // 9.3.1: with its camera, pointer and keys, which were left behind.
                for file in Self.files(of: url).dropFirst() + [AOMCursorJournal.url(for: url)] where FileManager.default.fileExists(atPath: file.path) {
                    try? FileManager.default.trashItem(at: file, resultingItemURL: nil)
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
