import AVFoundation
import Speech

@MainActor
public protocol DictationSpeechSession {
    func start(input: AVAudioInputNode, format: AVAudioFormat) async throws
    func finish()
    func cancel()
}

public enum DictationError: LocalizedError {
    case microphone, speech, noInput, inputChanged

    public var errorDescription: String? {
        switch self {
        case .microphone: "Allow microphone access to dictate."
        case .speech: "On-device recognition is unavailable for this language."
        case .noInput: "The Mac has no available microphone input."
        case .inputChanged: "The microphone changed while dictating. Start dictation again."
        }
    }
}

enum DictationTap {
    static func frames(prepared: AVAudioFormat, current: AVAudioFormat) throws -> AVAudioFrameCount {
        guard current.isEqual(prepared) else { throw DictationError.inputChanged }
        guard current.channelCount > 0,
              let frames = AVAudioFrameCount(exactly: (current.sampleRate / 50).rounded(.down)), frames > 0 else {
            throw DictationError.noInput
        }
        return frames
    }
}

@MainActor
public final class LegacyDictationSpeech: DictationSpeechSession {
    private let recognizer: SFSpeechRecognizer
    private let request = SFSpeechAudioBufferRecognitionRequest()
    private let update: (String, Bool) -> Void
    private let fail: (Error) -> Void
    private var task: SFSpeechRecognitionTask?

    public init(locale: Locale, vocabulary: [String], update: @escaping (String, Bool) -> Void,
         fail: @escaping (Error) -> Void) throws {
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.supportsOnDeviceRecognition,
              recognizer.isAvailable else { throw DictationError.speech }
        self.recognizer = recognizer
        self.update = update
        self.fail = fail
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        request.contextualStrings = vocabulary
        request.taskHint = .dictation
    }

    public func start(input: AVAudioInputNode, format: AVAudioFormat) async throws {
        let request = request
        let frames = try DictationTap.frames(prepared: format, current: input.outputFormat(forBus: 0))
        input.installTap(onBus: 0, bufferSize: frames, format: format) { buffer, _ in
            request.append(buffer)
        }
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            Task { @MainActor in
                if let result { self?.update(result.bestTranscription.formattedString, result.isFinal) }
                if let error, result?.isFinal != true { self?.fail(error) }
            }
        }
    }

    public func finish() { request.endAudio() }
    public func cancel() { task?.cancel(); task = nil }
}

@available(macOS 26, *)
@MainActor
public final class AnalyzerDictationSpeech: DictationSpeechSession {
    private let analyzer: SpeechAnalyzer
    private let transcriber: SpeechTranscriber
    private let analyzerFormat: AVAudioFormat
    private let update: (String, Bool) -> Void
    private let fail: (Error) -> Void
    private var continuation: AsyncStream<AnalyzerInput>.Continuation?
    private var collector: Task<Void, Never>?
    /// What was said for certain, as one text.
    private var finalized = ""

    public static func prepare(locale: Locale, vocabulary: [String], update: @escaping (String, Bool) -> Void,
                        fail: @escaping (Error) -> Void) async throws -> AnalyzerDictationSpeech {
        guard let supported = await SpeechTranscriber.supportedLocale(equivalentTo: locale) else { throw DictationError.speech }
        let transcriber = SpeechTranscriber(locale: supported, transcriptionOptions: [], reportingOptions: [.volatileResults], attributeOptions: [])
        if let installation = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            // 9.3.1: on its own. Letting go of the shortcut ends the dictation
            // but not the download, which began again with each press and was
            // never there for someone who doesn't hold a key for minutes.
            let download = Task { try await installation.downloadAndInstall() }
            try await download.value
        }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else { throw DictationError.speech }
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        if !vocabulary.isEmpty {
            let context = AnalysisContext()
            context.contextualStrings[.general] = vocabulary
            try await analyzer.setContext(context)
        }
        try await analyzer.prepareToAnalyze(in: format)
        return AnalyzerDictationSpeech(analyzer: analyzer, transcriber: transcriber, format: format, update: update, fail: fail)
    }

    private init(analyzer: SpeechAnalyzer, transcriber: SpeechTranscriber, format: AVAudioFormat,
                 update: @escaping (String, Bool) -> Void, fail: @escaping (Error) -> Void) {
        self.analyzer = analyzer
        self.transcriber = transcriber
        analyzerFormat = format
        self.update = update
        self.fail = fail
    }

    public func start(input: AVAudioInputNode, format: AVAudioFormat) async throws {
        guard let converter = AVAudioConverter(from: format, to: analyzerFormat) else { throw DictationError.noInput }
        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream(bufferingPolicy: .bufferingNewest(250))
        self.continuation = continuation
        try await analyzer.start(inputSequence: stream)
        try Task.checkCancellation()
        let outputFormat = analyzerFormat
        // The input may have changed during start, before its notification arrives.
        let frames = try DictationTap.frames(prepared: format, current: input.outputFormat(forBus: 0))
        input.installTap(onBus: 0, bufferSize: frames, format: format) { buffer, _ in
            let capacity = AVAudioFrameCount(ceil(Double(buffer.frameLength) * outputFormat.sampleRate / format.sampleRate)) + 32
            guard let output = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: capacity) else { return }
            var supplied = false
            var error: NSError?
            let status = converter.convert(to: output, error: &error) { _, inputStatus in
                inputStatus.pointee = supplied ? .noDataNow : .haveData
                if supplied { return nil }
                supplied = true
                return buffer
            }
            if status != .error, output.frameLength > 0 { continuation.yield(AnalyzerInput(buffer: output)) }
        }
        collector = Task { [weak self, transcriber] in
            do {
                for try await result in transcriber.results {
                    guard let self, !Task.isCancelled else { return }
                    let text = String(result.text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
                    let whole = self.finalized.isEmpty || text.isEmpty ? self.finalized + text : self.finalized + " " + text
                    if result.isFinal { self.finalized = whole }
                    self.update(whole, false)
                }
                guard !Task.isCancelled, let self else { return }
                self.update(self.finalized, true)
            } catch {
                if !Task.isCancelled { self?.fail(error) }
            }
        }
    }

    public func finish() {
        continuation?.finish()
        continuation = nil
        Task { [weak self, analyzer] in
            do { try await analyzer.finalizeAndFinishThroughEndOfInput() }
            catch { self?.fail(error) }
        }
    }

    public func cancel() {
        collector?.cancel()
        continuation?.finish()
        continuation = nil
        Task { [analyzer] in await analyzer.cancelAndFinishNow() }
    }
}
