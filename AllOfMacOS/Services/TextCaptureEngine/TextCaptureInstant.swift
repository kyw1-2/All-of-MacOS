import AOMCore
import Foundation
import CoreGraphics
import VisionKit

/// Low-latency interactive path: choose one recognizer and copy its result.
/// Geometry consumers keep using TextRecognitionEngine's detailed pipeline.
enum TextCaptureInstant {
    /// VisionKit accepts a different set of locale identifiers than Vision.
    /// Match the primary language first: adding English as a fallback must
    /// not send an unsupported primary script to an English-only analyzer.
    static func nativeLocales(options: TextRecognitionOptions, languages: [String],
                              supported: [String]) -> [String]? {
        guard options.engine != .vision,
              options.engine == .liveText || (options.usesLanguageCorrection && options.customWords.isEmpty),
              let primary = languages.first else { return nil }
        func match(_ language: String) -> String? {
            // Never substitute a different explicitly requested script.
            if supported.contains(language) { return language }
            func expanded(_ code: String) -> Locale.Language {
                Locale.Language(identifier: Locale.Language(identifier: code).maximalIdentifier)
            }
            let tag = expanded(language)
            let candidates = supported.filter {
                let other = expanded($0)
                return other.languageCode == tag.languageCode && other.script == tag.script
            }
            return candidates.first { expanded($0).region == tag.region } ?? candidates.first
        }
        guard let first = match(primary) else { return nil }
        var result = [first]
        for language in languages.dropFirst() {
            if let code = match(language), !result.contains(code) { result.append(code) }
        }
        return result
    }

    /// Exactly one native attempt and, only when needed, the local Vision
    /// fallback. Cancellation after the analyzer's deadline is not a retry.
    static func read<Value>(locales: [String]?, liveText: ([String]) async -> Value?,
                            vision: () async throws -> Value) async throws -> Value {
        try Task.checkCancellation()
        if let locales, let result = await liveText(locales) {
            try Task.checkCancellation()
            return result
        }
        try Task.checkCancellation()
        return try await vision()
    }

    static func recognize(_ image: CGImage, options: TextRecognitionOptions) async throws -> TextRecognitionResult {
        try await TextRecognitionService.recognizeInstant(image, options: options)
    }

    /// Only the shared OCR service invokes this after acquiring a worker slot.
    static func recognizeUncached(_ image: CGImage, options: TextRecognitionOptions) async throws -> TextRecognitionResult {
        try Task.checkCancellation()
        let size = CGSize(width: image.width, height: image.height)
        guard image.width >= 2, image.height >= 2 else { return .empty(size) }
        let priority = TextCaptureLanguages.priorityList(selected: options.languages,
                                                         automatic: options.languages.isEmpty)
        let languages = TextRecognitionEngine.fastLanguages(priority)
        let preferred = options.instantPreferredLanguages ?? (options.languages.isEmpty ? Locale.preferredLanguages : options.languages)
        let nativeLanguages = TextRecognitionEngine.fastLanguages(preferred.isEmpty ? Array(priority.prefix(1)) : preferred)
        let supported = options.engine != .vision && ImageAnalyzer.isSupported
            ? ImageAnalyzer.supportedTextRecognitionLanguages : []
        return try await read(locales: nativeLocales(options: options, languages: nativeLanguages, supported: supported)) {
            await liveResult(image, locales: $0, options: options)
        } vision: {
            try await visionResult(image, languages: languages, options: options, size: size)
        }
    }

    private static func visionResult(_ image: CGImage, languages: [String], options: TextRecognitionOptions,
                                     size: CGSize) async throws -> TextRecognitionResult {
        // No token boxes, upscaling, script voting, or crop re-reads are needed
        // to copy text. Those remain available through precision mode.
        let observations = try await TextRecognitionEngine.recognizeObservations(
            image, languages: languages, autoDetect: true,
            correction: options.usesLanguageCorrection, customWords: options.customWords)
        let lines = observations.compactMap { observation -> TextLayoutLine? in
            guard let candidate = observation.topCandidates(1).first else { return nil }
            let box = observation.boundingBox
            return TextLayoutLine(text: candidate.string,
                box: CGRect(x: box.minX * size.width, y: (1 - box.maxY) * size.height,
                            width: box.width * size.width, height: box.height * size.height),
                confidence: observation.confidence)
        }
        let text = TextLayoutAssembler.assemble(lines, options: .init(
            keepsLineBreaks: options.keepsLineBreaks,
            joinsHyphenatedWords: options.joinsHyphenatedWords, detectsColumns: options.detectsColumns))
        return .init(text: text, lines: lines, imageSize: size,
                     detectedLanguage: TextRecognitionEngine.dominantLanguage(text),
                     passCount: 1, usedLiveText: false, upscale: 1, inverted: false,
                     liveTextTranscript: nil)
    }

    private static func liveResult(_ image: CGImage, locales: [String],
                                   options: TextRecognitionOptions) async -> TextRecognitionResult? {
        // Do not load every supported locale into the interactive Live Text model.
        guard let transcript = await TextRecognitionEngine.liveTextTranscript(
            image, locales: locales, timeout: 2),
              !transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return transcriptResult(transcript, size: CGSize(width: image.width, height: image.height), options: options)
    }

    static func transcriptResult(_ transcript: String, size: CGSize,
                                 options: TextRecognitionOptions) -> TextRecognitionResult? {
        let lines = transcript.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let text = TextRecognitionEngine.postProcessTranscript(lines, options: options)
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return .init(text: text, lines: [], imageSize: size,
                     detectedLanguage: TextRecognitionEngine.dominantLanguage(text),
                     passCount: 0, usedLiveText: true, upscale: 1, inverted: false,
                     liveTextTranscript: transcript)
    }
}

/// VisionKit analysis can ignore cancellation after the deadline has returned
/// to its caller. Keep these actual operations bounded, not just their
/// waiting continuations. Live Text is optional; full recognition still has
/// its Vision passes when all analyzer slots are busy.
final class TextAnalysisAdmission: @unchecked Sendable {
    static let shared = TextAnalysisAdmission(limit: 6)

    private let active = AOMLocked(0)
    private let limit: Int

    init(limit: Int) { self.limit = max(0, limit) }

    func acquire() -> Bool {
        active.withValue {
            guard $0 < limit else { return false }
            $0 += 1
            return true
        }
    }

    func release() { active.withValue { $0 -= 1 } }
    var count: Int { active.value }
}

/// A structured task group waits for losing children even after cancelAll().
/// OS analysis can ignore cancellation, so use a one-shot continuation instead.
/// A late result cannot resume the caller twice or write to the clipboard.
final class TextAnalysisDeadline<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Value?, Never>?
    private var finished = false
    private var tasks: [Task<Void, Never>] = []

    private func install(_ continuation: CheckedContinuation<Value?, Never>) -> Bool {
        lock.lock()
        if finished {
            lock.unlock()
            continuation.resume(returning: nil)
            return false
        }
        self.continuation = continuation
        lock.unlock()
        return true
    }

    private func register(_ task: Task<Void, Never>) {
        lock.lock()
        if finished { lock.unlock(); task.cancel(); return }
        tasks.append(task)
        lock.unlock()
    }

    private func finish(_ result: Value?) {
        lock.lock()
        guard !finished else { lock.unlock(); return }
        finished = true
        let continuation = self.continuation
        self.continuation = nil
        let pending = tasks
        tasks.removeAll()
        lock.unlock()
        pending.forEach { $0.cancel() }
        continuation?.resume(returning: result)
    }

    private var isWaiting: Bool {
        lock.lock(); defer { lock.unlock() }
        return !finished
    }

    static func run(seconds: Double, admission: TextAnalysisAdmission = .shared,
                    operation: @escaping @Sendable () async -> Value?) async -> Value? {
        guard seconds.isFinite, seconds >= 0, !Task.isCancelled else { return nil }
        let state = TextAnalysisDeadline<Value>()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard state.install(continuation) else { return }
                guard admission.acquire() else { state.finish(nil); return }
                state.register(Task.detached(priority: .userInitiated) {
                    guard !Task.isCancelled, state.isWaiting else { admission.release(); return }
                    let result = await operation()
                    admission.release()
                    state.finish(result)
                })
                state.register(Task.detached {
                    // Cap the conversion even for longer caller-supplied deadlines.
                    do { try await Task.sleep(for: .seconds(min(seconds, 300))) }
                    catch { return }
                    state.finish(nil)
                })
            }
        } onCancel: { state.finish(nil) }
    }
}
