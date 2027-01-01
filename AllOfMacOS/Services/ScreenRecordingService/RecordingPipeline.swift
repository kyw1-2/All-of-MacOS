import AOMCore
import AVFoundation
import CoreImage
import CoreMedia
import Foundation
import os

private let pipelineLog = AOMApp.log("recording")

/// A recording's pictures and sound on their way into the movie, apart from
/// the main thread.
///
/// 9.2: each picture of the screen, each piece of sound and each picture of
/// the camera went through AOM's main thread, 100 to 200 a second. While that
/// was busy the sound came late and pictures were left out. Now the capture's
/// own queues hand them over here: sound is written where it arrives, and one
/// queue draws the movie by its own clock. A picture that didn't change isn't
/// drawn again, and one display that fills the movie isn't drawn at all: its
/// picture is the movie's.
final class RecordingPipeline: @unchecked Sendable {
    struct Movie {
        let writer: AVAssetWriter
        let video: AVAssetWriterInput
        let pictures: AVAssetWriterInputPixelBufferAdaptor
        var sound: AVAssetWriterInput?
        var microphone: AVAssetWriterInput?
    }

    /// The camera's own movie, a square of 640 pixels.
    struct Camera {
        let writer: AVAssetWriter
        let video: AVAssetWriterInput
        let pictures: AVAssetWriterInputPixelBufferAdaptor
        static let side: CGFloat = 640
    }

    /// Told on the main thread.
    enum News: Equatable {
        case elapsed(Int)
        case failed(String)
    }

    private struct State {
        var accepts = true
        var timer: DispatchSourceTimer?
        var fps = 1
        var interval: TimeInterval { pausedAt == nil ? 1 / Double(fps) : 1 }
        var pausedAt: CMTime?
        /// How long the take was paused until now.
        var paused = CMTime.zero
        var soundAfter = CMTime.zero
        /// The time of the first picture, once there is one.
        var started: CMTime?
        /// Where each display's picture goes, in the movie's pixels.
        var places: [ObjectIdentifier: CGRect] = [:]
        var screens: [ObjectIdentifier: CVPixelBuffer] = [:]
        var screenVersion = 0
        /// 9.6.2: what came during a pause. After Resume it is what a screen
        /// that stands still shows; one that changed sends a newer picture first.
        var waiting: [ObjectIdentifier: CVPixelBuffer] = [:]
        var waitingUntil: CMTime?
        /// A picture is in the movie, not only on its way there.
        var hasPictures = false
        var camera: CVPixelBuffer?
        var cameraVersion = 0
        var thumbnail: CGImage?
    }

    /// Where the capture hands over what it has.
    let screenQueue = DispatchQueue(label: "com.kyw.allofmacos.screen-recording", qos: .userInitiated)
    let soundQueue = DispatchQueue(label: "com.kyw.allofmacos.screen-recording-audio", qos: .userInitiated)
    private let drawing = DispatchQueue(label: "com.kyw.allofmacos.recording.render", qos: .userInitiated)
    private let state = AOMLocked(State())
    private let movie: Movie
    private let camera: Camera?
    private let size: CGSize
    private let clock: @Sendable () -> CMTime
    private let news: @MainActor (News) -> Void

    // On `drawing` only.
    private lazy var context = CIContext(options: [.cacheIntermediates: false])
    private var last: CMTime?
    private var drawn: (version: Int, picture: CVPixelBuffer)?
    private var cameraShown: (version: Int, at: CMTime)?
    private var elapsed = 0
    private var hasFailed = false

    init(movie: Movie, camera: Camera?, size: CGSize, clock: @escaping @Sendable () -> CMTime = { CMClockGetTime(CMClockGetHostTimeClock()) },
         news: @escaping @MainActor (News) -> Void) {
        self.movie = movie
        self.camera = camera
        self.size = size
        self.clock = clock
        self.news = news
    }

    // MARK: From the capture

    func expect(_ source: AnyObject, at place: CGRect) {
        state.withValue { $0.places[ObjectIdentifier(source)] = place }
    }

    /// How long after Resume a newer picture is waited for.
    private static let resumePatience = CMTime(value: 1, timescale: 5)

    /// `at`: when the screen looked like this.
    func take(_ picture: CVPixelBuffer, from source: AnyObject, at time: CMTime? = nil) {
        let id = ObjectIdentifier(source)
        state.withValue { state in
            guard state.accepts, state.places[id] != nil else { return }
            let isFromPause = time.map { $0.isNumeric && $0 < state.soundAfter } ?? false
            if state.pausedAt != nil || isFromPause {
                state.waiting[id] = picture
                return
            }
            state.waiting[id] = nil
            state.screens[id] = picture
            state.screenVersion += 1
        }
    }

    func take(camera picture: CVPixelBuffer) {
        state.withValue {
            // The next one after a pause comes at once.
            guard $0.accepts, $0.pausedAt == nil else { return }
            $0.camera = picture
            $0.cameraVersion += 1
        }
    }

    /// On `soundQueue`.
    func take(_ sound: CMSampleBuffer, fromMicrophone: Bool) {
        let time = CMSampleBufferGetPresentationTimeStamp(sound)
        let paused = state.withValue { state -> CMTime? in
            guard state.accepts, state.pausedAt == nil, time >= state.soundAfter, let started = state.started,
                  CMTimeSubtract(time, state.paused) >= started else { return nil }
            return state.paused
        }
        guard let paused, let input = fromMicrophone ? movie.microphone : movie.sound, input.isReadyForMoreMediaData,
              let moved = Self.moved(sound, back: paused) else { return }
        if !input.append(moved) {
            pipelineLog.error("Audio error: \(self.movie.writer.error?.localizedDescription ?? "unknown", privacy: .public)")
        }
    }

    // MARK: The take

    func start(framesPerSecond: Int) {
        state.withValue {
            guard $0.accepts, $0.timer == nil else { return }
            $0.fps = max(1, framesPerSecond)
            let timer = DispatchSource.makeTimerSource(flags: .strict, queue: drawing)
            timer.schedule(deadline: .now(), repeating: $0.interval, leeway: .milliseconds(1))
            timer.setEventHandler { [weak self] in self?.draw() }
            $0.timer = timer
            timer.resume()
        }
    }

    var tickInterval: TimeInterval? { state.withValue { $0.timer == nil ? nil : $0.interval } }

    func pause() {
        state.withValue {
            guard $0.accepts, $0.pausedAt == nil else { return }
            $0.pausedAt = clock()
            // The writer can still fail while finishing a fragment.
            $0.timer?.schedule(deadline: .now() + 1, repeating: $0.interval, leeway: .milliseconds(100))
        }
    }

    func resume() {
        let now = clock()
        state.withValue {
            guard let began = $0.pausedAt else { return }
            $0.paused = CMTimeAdd($0.paused, CMTimeSubtract(now, began))
            $0.pausedAt = nil
            $0.soundAfter = now
            $0.waitingUntil = CMTimeAdd(now, Self.resumePatience)
            $0.timer?.schedule(deadline: .now(), repeating: $0.interval, leeway: .milliseconds(1))
        }
    }

    /// The take's time now; nil before the first picture and while paused.
    func time() -> Double? {
        let now = clock()
        return state.withValue { state -> Double? in
            guard state.accepts, state.pausedAt == nil, let started = state.started else { return nil }
            let seconds = CMTimeGetSeconds(CMTimeSubtract(CMTimeSubtract(now, state.paused), started))
            return seconds.isFinite && seconds >= 0 ? seconds : nil
        }
    }

    var hasPictures: Bool { state.value.hasPictures }
    /// The first picture, no larger than a card needs.
    var thumbnail: CGImage? { state.value.thumbnail }

    /// Nothing more is taken from here on.
    func close() {
        state.withValue {
            $0.accepts = false
            $0.timer?.cancel()
            $0.timer = nil
        }
    }

    /// After it, nothing is on its way into the movie any more.
    func finish() async {
        close()
        for queue in [drawing, soundQueue] {
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in queue.async { done.resume() } }
        }
        drawing.async { [self] in
            drawn = nil
            context.clearCaches()
        }
        state.withValue { $0.screens = [:]; $0.waiting = [:]; $0.camera = nil }
    }

    // MARK: Drawing

    private struct Step {
        var time: CMTime
        var places: [ObjectIdentifier: CGRect]
        var screens: [ObjectIdentifier: CVPixelBuffer]
        var version: Int
        var camera: CVPixelBuffer?
        var cameraVersion: Int
    }

    private func draw() {
        // A full disk or an encoder that gave up used to end the movie while
        // the bar went on counting.
        if movie.writer.status == .failed {
            guard !hasFailed else { return }
            hasFailed = true
            tell(.failed(movie.writer.error?.localizedDescription ?? "unknown error"))
            return
        }
        let now = clock()
        guard movie.writer.status == .writing, let step = state.withValue({ state -> Step? in
            if let until = state.waitingUntil, state.pausedAt == nil, now >= until {
                state.waitingUntil = nil
                if !state.waiting.isEmpty {
                    state.screens.merge(state.waiting) { $1 }
                    state.waiting = [:]
                    state.screenVersion += 1
                }
            }
            guard state.accepts, state.pausedAt == nil, !state.places.isEmpty, state.screens.count == state.places.count else { return nil }
            return Step(time: CMTimeSubtract(now, state.paused), places: state.places, screens: state.screens, version: state.screenVersion,
                        camera: state.camera, cameraVersion: state.cameraVersion)
        }) else { return }
        if last == nil, state.value.started == nil {
            movie.writer.startSession(atSourceTime: step.time)
            if let camera, camera.writer.status == .writing { camera.writer.startSession(atSourceTime: step.time) }
            state.withValue { $0.started = step.time }
        }
        if let last, step.time <= last { return }
        if movie.video.isReadyForMoreMediaData, let picture = picture(for: step),
           movie.pictures.append(picture, withPresentationTime: step.time) {
            last = step.time
            if !hasPictures { state.withValue { $0.hasPictures = true } }
            if thumbnail == nil {
                let small = small(picture)
                state.withValue { $0.thumbnail = small }
            }
        }
        drawCamera(step)
        if let started = state.value.started {
            let seconds = Int(max(0, CMTimeGetSeconds(CMTimeSubtract(step.time, started))))
            if seconds != elapsed {
                elapsed = seconds
                tell(.elapsed(seconds))
            }
        }
    }

    private func tell(_ what: News) {
        let news = news
        AOMMain.async { news(what) }
    }

    private func picture(for step: Step) -> CVPixelBuffer? {
        if let drawn, drawn.version == step.version { return drawn.picture }
        if let whole = Self.whole(of: step.screens, places: step.places, size: size) {
            // The capture gives sRGB numbers and tags them so; what AOM draws
            // has no tags, and a movie has to look the same either way.
            CVBufferRemoveAllAttachments(whole)
            drawn = (step.version, whole)
            return whole
        }
        guard let picture = Self.buffer(from: movie.pictures) else { return nil }
        context.render(canvas(step), to: picture)
        drawn = (step.version, picture)
        return picture
    }

    /// Pure: the one picture that is the movie's own size and lies all over it.
    static func whole(of screens: [ObjectIdentifier: CVPixelBuffer], places: [ObjectIdentifier: CGRect], size: CGSize) -> CVPixelBuffer? {
        guard places.count == 1, screens.count == 1, let (id, picture) = screens.first, places[id] == CGRect(origin: .zero, size: size),
              CVPixelBufferGetWidth(picture) == Int(size.width), CVPixelBufferGetHeight(picture) == Int(size.height),
              CVPixelBufferGetPixelFormatType(picture) == kCVPixelFormatType_32BGRA else { return nil }
        return picture
    }

    private func canvas(_ step: Step) -> CIImage {
        let bounds = CGRect(origin: .zero, size: size)
        var canvas = CIImage(color: .black).cropped(to: bounds)
        for (id, buffer) in step.screens {
            guard let place = step.places[id] else { continue }
            let image = CIImage(cvPixelBuffer: buffer)
            let fitted = image.transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY))
                .transformed(by: CGAffineTransform(scaleX: place.width / image.extent.width, y: place.height / image.extent.height))
                .transformed(by: CGAffineTransform(translationX: place.minX, y: place.minY))
            canvas = fitted.cropped(to: place).composited(over: canvas)
        }
        // Camera and shortcuts remain independent editable tracks.
        return canvas.cropped(to: bounds)
    }

    /// A new picture of the camera, or the same one after a while: a camera
    /// that stands still is not one that went.
    private func drawCamera(_ step: Step) {
        guard let camera, let picture = step.camera, camera.writer.status == .writing, camera.video.isReadyForMoreMediaData else { return }
        if let shown = cameraShown {
            guard step.time > shown.at, shown.version != step.cameraVersion || CMTimeGetSeconds(CMTimeSubtract(step.time, shown.at)) >= 0.2 else { return }
        }
        guard let square = Self.buffer(from: camera.pictures) else { return }
        let image = CIImage(cvPixelBuffer: picture), side = Camera.side
        guard image.extent.width > 0, image.extent.height > 0 else { return }
        let factor = max(side / image.extent.width, side / image.extent.height)
        let scaled = image.transformed(by: CGAffineTransform(scaleX: factor, y: factor))
        let centered = scaled.transformed(by: CGAffineTransform(translationX: side / 2 - scaled.extent.midX, y: side / 2 - scaled.extent.midY))
            .cropped(to: CGRect(x: 0, y: 0, width: side, height: side))
        context.render(centered, to: square)
        if camera.pictures.append(square, withPresentationTime: step.time) { cameraShown = (step.cameraVersion, step.time) }
    }

    private static func buffer(from adaptor: AVAssetWriterInputPixelBufferAdaptor) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        guard let pool = adaptor.pixelBufferPool,
              CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &buffer) == kCVReturnSuccess else { return nil }
        return buffer
    }

    /// 9.2: a card shows 480 pixels of it; the picture was kept, and written
    /// into the history, at the size of the display.
    private func small(_ picture: CVPixelBuffer) -> CGImage? {
        let image = CIImage(cvPixelBuffer: picture)
        let factor = min(1, 960 / max(image.extent.width, image.extent.height, 1))
        let scaled = image.transformed(by: CGAffineTransform(scaleX: factor, y: factor))
        return context.createCGImage(scaled, from: scaled.extent.integral)
    }

    static func moved(_ buffer: CMSampleBuffer, back offset: CMTime) -> CMSampleBuffer? {
        var count = 0
        guard CMSampleBufferGetSampleTimingInfoArray(buffer, entryCount: 0, arrayToFill: nil, entriesNeededOut: &count) == noErr else { return nil }
        var timing = Array(repeating: CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: .invalid, decodeTimeStamp: .invalid), count: count)
        guard CMSampleBufferGetSampleTimingInfoArray(buffer, entryCount: count, arrayToFill: &timing, entriesNeededOut: &count) == noErr else { return nil }
        for index in timing.indices {
            timing[index].presentationTimeStamp = CMTimeSubtract(timing[index].presentationTimeStamp, offset)
            if timing[index].decodeTimeStamp.isValid { timing[index].decodeTimeStamp = CMTimeSubtract(timing[index].decodeTimeStamp, offset) }
        }
        var result: CMSampleBuffer?
        guard CMSampleBufferCreateCopyWithNewTiming(allocator: kCFAllocatorDefault, sampleBuffer: buffer, sampleTimingEntryCount: count,
                                                    sampleTimingArray: &timing, sampleBufferOut: &result) == noErr else { return nil }
        return result
    }
}
