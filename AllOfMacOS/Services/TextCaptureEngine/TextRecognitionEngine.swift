import AOMCore
import Foundation
import CoreGraphics
import CoreImage
import Vision
import VisionKit
import NaturalLanguage
import os

// The Capture Text recognition pipeline.
//
// TextSniper 1.12 (see the REA spec) hands Vision every supported language
// with the user's primary language first, and switches to VisionKit Live
// Text for Chinese/Japanese/Korean. Measured on this OS, Vision's accurate
// recogniser still reads essentially one script family per pass — the first
// language decides — so a single pass garbles mixed Korean/Japanese/Chinese
// lines. AOM therefore runs:
//
//   1. a discovery pass with automatic language detection,
//   2. one pass per script group present (Hangul, Japanese, Chinese, Latin…),
//   3. an inverted pass for light-on-dark captures, all on an adaptively
//      upscaled image when the text is small,
//   4. VisionKit Live Text concurrently,
//
// and fuses them token by token: each pass votes with its confidence weighted
// by how plausible the token's script is for that pass, and Live Text votes
// for the alternatives its transcript contains. Geometry from the Vision
// passes then drives reading order, columns and paragraph re-flow.

enum TextRecognitionEngine {
    enum EngineError: LocalizedError {
        case requestFailed(String)
        var errorDescription: String? {
            switch self { case .requestFailed(let reason): return "Text recognition failed: \(reason)" }
        }
    }

    /// Full pipeline: passes, fusion, layout and post-processing.
    static func recognize(_ image: CGImage, options: TextRecognitionOptions) async throws -> TextRecognitionResult {
        try Task.checkCancellation()
        let size = CGSize(width: image.width, height: image.height)
        guard image.width >= 2, image.height >= 2 else { return .empty(size) }
        let priority = options.languages.isEmpty
            ? TextCaptureLanguages.priorityList(selected: [], automatic: true)
            : TextCaptureLanguages.priorityList(selected: options.languages, automatic: false)

        if options.prefersSpeed, options.engine != .liveText,
           let fast = try await fastRecognize(image, priority: priority, options: options) {
            return fast
        }

        var working = image
        var scale: CGFloat = 1
        var passes: [OCRPass] = []
        let useVision = options.engine != .liveText || !ImageAnalyzer.isSupported
        let useLiveText = options.engine != .vision && ImageAnalyzer.isSupported

        // Discovery pass (automatic detection), then decide on upscaling.
        var discovery = try await visionPass(working, label: "auto", group: nil, languages: priority,
                                             autoDetect: true, options: options)
        if options.preprocesses, let factor = upscaleFactor(for: discovery, imageHeight: image.height),
           let upscaled = TextCaptureImageTools.upscale(image, by: factor) {
            working = upscaled
            scale = factor
            discovery = try await visionPass(working, label: "auto×\(Int(factor))", group: nil,
                                             languages: priority, autoDetect: true, options: options)
        }
        passes.append(discovery)

        // Live Text in parallel with the script passes.
        let liveTask: Task<String?, Never>? = useLiveText ? Task.detached(priority: .userInitiated) { [working] in
            await liveTextTranscript(working, locales: priority)
        } : nil

        defer { liveTask?.cancel() }
        var inverted = false
        var extra: [(label: String, group: TextScriptGroup?, image: CGImage, languages: [String], auto: Bool)] = []
        if options.preprocesses, TextCaptureImageTools.meanLuminance(working) < 0.45,
           let negative = TextCaptureImageTools.invert(working) {
            inverted = true
            extra.append(("inverted", nil, negative, priority, true))
        }
        var groups = TextScriptGroup.groups(forScripts: TextScriptClassifier.histogram(discovery.text), priority: priority)
        for code in priority.prefix(2) {
            let g = TextScriptGroup.group(forLanguage: code)
            if !groups.contains(g) { groups.append(g) }
        }
        var ranGroups: [TextScriptGroup] = []
        if useVision {
            for g in groups.prefix(options.maximumScriptPasses) {
                ranGroups.append(g)
                extra.append((g.rawValue, g, working, TextCaptureLanguages.passLanguages(for: g, priority: priority), false))
            }
            passes += try await runPasses(extra, options: options)
        }

        let transcript = await withTaskCancellationHandler {
            await liveTask?.value?.trimmingCharacters(in: .whitespacesAndNewlines)
        } onCancel: { liveTask?.cancel() }
        try Task.checkCancellation()
        let liveLines = (transcript ?? "").components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }

        // Scripts only Live Text noticed get their own pass too.
        if useVision, let transcript, !transcript.isEmpty {
            let missing = TextScriptGroup.groups(forScripts: TextScriptClassifier.histogram(transcript), priority: priority)
                .filter { !ranGroups.contains($0) }
                .prefix(max(0, options.maximumScriptPasses + 1 - ranGroups.count))
            if !missing.isEmpty {
                passes += try await runPasses(missing.map {
                    ($0.rawValue, $0, working, TextCaptureLanguages.passLanguages(for: $0, priority: priority), false)
                }, options: options)
            }
        }

        // Fuse in working pixels, then report in original pixels.
        // Mixed-script disagreements are settled by Live Text re-reading
        // just the disputed region, where it no longer has to guess the script.
        var hints: [(region: CGRect, text: String)] = []
        let slots = passes.count > 1 ? TextRecognitionFusion.slots(passes, liveTextLines: liveLines) : nil
        if useLiveText, let slots {
            let disputes = TextRecognitionFusion.disputedRegions(slots)
            // 7.27: the (up to six) re-reads run side by side, kept in order.
            let rereads = await withTaskGroup(of: (Int, String?).self) { group -> [Int: String] in
                for (index, region) in disputes.enumerated() {
                    guard let crop = TextCaptureImageTools.crop(working, to: region) else { continue }
                    group.addTask { (index, await liveTextTranscript(crop, locales: priority)) }
                }
                var found: [Int: String] = [:]
                for await (index, text) in group { if let text, !text.isEmpty { found[index] = text } }
                return found
            }
            for (index, region) in disputes.enumerated() {
                if let reread = rereads[index] { hints.append((region, reread)) }
            }
        }
#if DEBUG
        if ProcessInfo.processInfo.environment["AOM_OCR_DEBUG"] != nil {
            let observations = passes.reduce(0) { $0 + $1.observations.count }
            print("[OCR] passes=\(passes.count) observations=\(observations) live=\(transcript != nil) hints=\(hints.count)")
        }
#endif
        let fusedWorking = TextRecognitionFusion.fuse(passes, slots: slots, liveTextLines: liveLines, regionHints: hints)
        let fused = fusedWorking.map { line -> TextLayoutLine in
            var l = line
            l.box = CGRect(x: line.box.minX / scale, y: line.box.minY / scale,
                           width: line.box.width / scale, height: line.box.height / scale)
            return l
        }
        let layout = TextLayoutOptions(keepsLineBreaks: options.keepsLineBreaks,
                                       joinsHyphenatedWords: options.joinsHyphenatedWords,
                                       detectsColumns: options.detectsColumns)
        var text = TextLayoutAssembler.assemble(fused, options: layout)
        var usedLiveText = false
        if !liveLines.isEmpty {
            let liveText = postProcessTranscript(liveLines, options: options)
            let liveCount = liveText.filter { !$0.isWhitespace }.count
            let fusedCount = text.filter { !$0.isWhitespace }.count
            if options.engine == .liveText || fusedCount == 0
                || (liveCount >= 8 && Double(fusedCount) < 0.6 * Double(liveCount)) {
                text = liveText
                usedLiveText = true
            }
        }
        return TextRecognitionResult(text: text, lines: fused, imageSize: size,
                                     detectedLanguage: dominantLanguage(text), passCount: passes.count,
                                     usedLiveText: usedLiveText, upscale: scale, inverted: inverted,
                                     liveTextTranscript: transcript)
    }

    /// Text-only post-processing for a Live Text transcript.
    static func postProcessTranscript(_ lines: [String], options: TextRecognitionOptions) -> String {
        let text: String
        if options.keepsLineBreaks {
            text = (options.joinsHyphenatedWords ? TextHyphenation.joinPreservingLines(lines) : lines)
                .joined(separator: "\n")
        } else {
            text = TextPostProcessor.reflow(lines, joinsHyphenatedWords: options.joinsHyphenatedWords)
        }
        return TextPostProcessor.finalize(text)
    }

    // MARK: Fast path

    /// The user's own languages (plus English) for the instant pass. Handing
    /// Vision every supported language only adds model work; the first
    /// language decides the script anyway.
    static func fastLanguages(_ priority: [String], limit: Int = 3) -> [String] {
        var head = Array(priority.prefix(limit))
        if !head.contains("en-US"), TextCaptureLanguages.supported.contains("en-US") { head.append("en-US") }
        return head
    }

    /// Whether one pass is trustworthy enough to skip voting: text was found,
    /// confidence is reasonable, and every script it contains is one the
    /// pass's lead language reads natively (Latin is read by every model).
    static func fastPassIsAcceptable(_ pass: OCRPass, leadGroup: TextScriptGroup, priority: [String]) -> Bool {
        let usable = pass.observations.filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }
        guard !usable.isEmpty else { return false }
        // Weighted by text length: a stray icon glyph read as "88" must not
        // push a whole page of clean text into the slow voting pipeline.
        let lengths = usable.map { Float(max(1, $0.text.count)) }
        let total = lengths.reduce(0, +)
        let mean = zip(usable, lengths).map { $0.0.confidence * $0.1 }.reduce(0, +) / total
        guard mean >= 0.35 else { return false }
        let groups = TextScriptGroup.groups(forScripts: TextScriptClassifier.histogram(pass.text), priority: priority)
        return groups.allSatisfy { $0 == leadGroup || $0 == .latin }
    }

    /// Whether a pass found nothing in a picture large enough for it: a small
    /// one is worth a second look at a larger size.
    static func seesNothing(_ pass: OCRPass, imageHeight: Int) -> Bool {
        pass.observations.isEmpty && upscaleFactor(for: pass, imageHeight: imageHeight) == nil
    }

    /// One accurate pass (two when the text is tiny). Returns nil when the
    /// full multi-pass pipeline should decide instead.
    static func fastRecognize(_ image: CGImage, priority: [String],
                              options: TextRecognitionOptions) async throws -> TextRecognitionResult? {
        let languages = fastLanguages(priority)
        guard let lead = languages.first else { return nil }
        var leadGroup = TextScriptGroup.group(forLanguage: lead)
        var passLanguages = languages
        var pass = try await visionPass(image, label: "fast", group: nil, languages: languages,
                                        autoDetect: true, options: options, places: false)
        if options.trustsNothingFound, seesNothing(pass, imageHeight: image.height) {
            // Light text on dark is the one thing that pass misses.
            guard options.preprocesses, TextCaptureImageTools.meanLuminance(image) < 0.45,
                  let negative = TextCaptureImageTools.invert(image) else { return .empty(CGSize(width: image.width, height: image.height)) }
            let inverted = try await visionPass(negative, label: "fast inverted", group: nil, languages: languages,
                                                autoDetect: true, options: options, places: false)
            return inverted.observations.isEmpty ? .empty(CGSize(width: image.width, height: image.height)) : nil
        }
        // One non-Latin script that the lead language does not read (Korean
        // text under an English-first system) gets a single re-read led by
        // that script's language — still two passes, not a dozen.
        if !fastPassIsAcceptable(pass, leadGroup: leadGroup, priority: priority) {
            let scripts = TextScriptGroup.groups(forScripts: TextScriptClassifier.histogram(pass.text), priority: priority)
                .filter { $0 != .latin }
            // Only scripts with no Han ambiguity: a Japanese/Chinese guess can
            // swallow Hangul, so those always get the voting pipeline.
            let unambiguous: Set<TextScriptGroup> = [.hangul, .cyrillic, .thai, .arabic, .devanagari]
            if scripts.count == 1, let group = scripts.first, group != leadGroup, unambiguous.contains(group) {
                var relead = TextCaptureLanguages.passLanguages(for: group, priority: priority)
                relead = Array(relead.prefix(3))
                if !relead.contains("en-US"), TextCaptureLanguages.supported.contains("en-US") { relead.append("en-US") }
                let reread = try await visionPass(image, label: "fast-\(group.rawValue)", group: group,
                                                  languages: relead, autoDetect: true, options: options, places: false)
                if fastPassIsAcceptable(reread, leadGroup: group, priority: priority) {
                    pass = reread
                    leadGroup = group
                    passLanguages = relead
                }
            }
        }
        var passCount = pass.label == "fast" ? 1 : 2
        var scale: CGFloat = 1
        // Tiny UI text (1× displays, small fonts) gets one upscaled re-read.
        let median = TextLayoutAssembler.median(pass.observations.map(\.box.height))
        if options.preprocesses, !pass.observations.isEmpty, median < 14 {
            let factor = min(3, max(2, (28 / max(median, 6)).rounded(.up)))
            if let upscaled = TextCaptureImageTools.upscale(image, by: factor) {
                let reread = try await visionPass(upscaled, label: "fast×\(Int(factor))", group: nil,
                                                  languages: passLanguages, autoDetect: true, options: options, places: false)
                passCount += 1
                if fastPassIsAcceptable(reread, leadGroup: leadGroup, priority: priority) {
                    pass = reread
                    scale = factor
                }
            }
        }
        guard fastPassIsAcceptable(pass, leadGroup: leadGroup, priority: priority) else { return nil }
        let lines = TextRecognitionFusion.fuse([pass]).map { line -> TextLayoutLine in
            var l = line
            l.box = CGRect(x: line.box.minX / scale, y: line.box.minY / scale,
                           width: line.box.width / scale, height: line.box.height / scale)
            return l
        }
        let layout = TextLayoutOptions(keepsLineBreaks: options.keepsLineBreaks,
                                       joinsHyphenatedWords: options.joinsHyphenatedWords,
                                       detectsColumns: options.detectsColumns)
        let text = TextLayoutAssembler.assemble(lines, options: layout)
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return TextRecognitionResult(text: text, lines: lines,
                                     imageSize: CGSize(width: image.width, height: image.height),
                                     detectedLanguage: dominantLanguage(text), passCount: passCount,
                                     usedLiveText: false, upscale: scale, inverted: false,
                                     liveTextTranscript: nil)
    }

    /// Loads Vision's accurate text model off the main thread as a capture
    /// starts, so it is there by the time the selection ends. At most once in
    /// ten minutes.
    static func prewarm() {
        let now = ProcessInfo.processInfo.systemUptime
        guard warmedAt.withLock({ last in
            guard now - last > 600 else { return false }
            last = now
            return true
        }) else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            _ = TextCaptureLanguages.supported
            guard let context = AOMBitmap.context(width: 64, height: 32) else { return }
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 64, height: 32))
            guard let image = context.makeImage() else { return }
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.revision = VNRecognizeTextRequest.currentRevision
            request.recognitionLanguages = fastLanguages(TextCaptureLanguages.priorityList(selected: [], automatic: true))
            try? VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        }
    }

    private static let warmedAt = OSAllocatedUnfairLock(initialState: -Double.infinity)

    /// Upscale when the discovered text is small: Vision's accurate model is
    /// trained on text roughly 20–40 px tall.
    static func upscaleFactor(for pass: OCRPass, imageHeight: Int) -> CGFloat? {
        let heights = pass.observations.map(\.box.height)
        let median = TextLayoutAssembler.median(heights)
        if heights.isEmpty {
            return imageHeight < 120 ? (imageHeight < 40 ? 4 : 2) : nil
        }
        guard median < 20 else { return nil }
        return min(4, max(2, (30 / max(median, 6)).rounded(.up)))
    }

    static func dominantLanguage(_ text: String) -> String? {
        guard text.count >= 2 else { return nil }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(String(text.prefix(2000)))
        return recognizer.dominantLanguage?.rawValue
    }

    private static func runPasses(_ specs: [(label: String, group: TextScriptGroup?, image: CGImage, languages: [String], auto: Bool)],
                                  options: TextRecognitionOptions) async throws -> [OCRPass] {
        try await withThrowingTaskGroup(of: (Int, OCRPass).self) { group in
            for (index, spec) in specs.enumerated() {
                group.addTask {
                    (index, try await visionPass(spec.image, label: spec.label, group: spec.group,
                                                 languages: spec.languages, autoDetect: spec.auto, options: options))
                }
            }
            var results: [(Int, OCRPass)] = []
            for try await result in group { results.append(result) }
            return results.sorted { $0.0 < $1.0 }.map(\.1)
        }
    }

    // MARK: Vision

    /// `places`: where each word is, which only comparing several passes has a
    /// use for (9.2: the instant pass measured every word for nothing).
    static func visionPass(_ image: CGImage, label: String, group: TextScriptGroup?, languages: [String],
                           autoDetect: Bool, options: TextRecognitionOptions, places: Bool = true) async throws -> OCRPass {
        let observations = try await recognizeObservations(image, languages: languages, autoDetect: autoDetect,
                                                           correction: options.usesLanguageCorrection,
                                                           customWords: options.customWords,
                                                           qos: options.isBackground ? .utility : .userInitiated)
        let width = CGFloat(image.width), height = CGFloat(image.height)
        func pixels(_ r: CGRect) -> CGRect {
            CGRect(x: r.minX * width, y: (1 - r.maxY) * height, width: r.width * width, height: r.height * height)
        }
        let mapped: [OCRPassObservation] = observations.compactMap { observation in
            guard let candidate = observation.topCandidates(1).first else { return nil }
            let string = candidate.string
            let box = pixels(observation.boundingBox)
            guard places else { return OCRPassObservation(text: string, box: box, confidence: observation.confidence, tokens: []) }
            let ranges = TextRecognitionFusion.tokenRanges(string)
            let measured: [CGRect?] = ranges.map { range in
                guard let rect = (try? candidate.boundingBox(for: range))?.boundingBox,
                      rect.width > 0, rect.height > 0 else { return nil }
                return pixels(rect)
            }
            let boxes = TextRecognitionFusion.layoutTokens(text: string, ranges: ranges, measured: measured, lineBox: box)
            let tokens = zip(ranges, boxes).map { range, rect in
                OCRToken(text: String(string[range]), box: rect,
                         leadingSpace: range.lowerBound > string.startIndex
                            && string[string.index(before: range.lowerBound)].isWhitespace)
            }
            return OCRPassObservation(text: string, box: box, confidence: observation.confidence, tokens: tokens)
        }
        return OCRPass(label: label, group: group, observations: mapped)
    }

    /// One accurate, latest-revision VNRecognizeTextRequest.
    static func recognizeObservations(_ image: CGImage, languages: [String], autoDetect: Bool,
                                      correction: Bool, customWords: [String],
                                      qos: DispatchQoS.QoSClass = .userInitiated) async throws
        -> [VNRecognizedTextObservation] {
        func pass(_ langs: [String]) async throws -> [VNRecognizedTextObservation] {
            try Task.checkCancellation()
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.revision = VNRecognizeTextRequest.currentRevision
            let supported = Set(TextCaptureLanguages.supported)
            let usable = langs.filter { supported.contains($0) }
            if !usable.isEmpty { request.recognitionLanguages = usable }
            request.automaticallyDetectsLanguage = autoDetect
            request.usesLanguageCorrection = correction
            if correction, !customWords.isEmpty { request.customWords = customWords }
            return try await runVision(qos: qos, cancel: { request.cancel() }) {
                try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
                return request.results ?? []
            }
        }
        do { return try await pass(languages) }
        catch is CancellationError { throw CancellationError() }
        catch {
            // Older revisions may reject a language combination.
            return try await pass(Array(languages.prefix(1)))
        }
    }

    /// A Dispatch queue does not inherit task cancellation. Skip queued work,
    /// cancel an active Vision request and discard any result racing with Stop.
    static func runVision<T>(qos: DispatchQoS.QoSClass, cancel: @escaping () -> Void,
                             perform: @escaping () throws -> T) async throws -> T {
        try Task.checkCancellation()
        let stopped = AOMLocked(false)
        let result: Result<T, Error> = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: qos).async {
                    continuation.resume(returning: Result {
                        if stopped.value { throw CancellationError() }
                        return try perform()
                    })
                }
            }
        } onCancel: {
            stopped.value = true
            cancel()
        }
        try Task.checkCancellation()
        return try result.mapError { EngineError.requestFailed($0.localizedDescription) }.get()
    }

    // MARK: VisionKit

    /// Live Text transcript, or nil when unavailable or past the caller’s deadline.
    static func liveTextTranscript(_ image: CGImage, locales: [String], timeout: Double = 10) async -> String? {
        guard ImageAnalyzer.isSupported else { return nil }
        let supported = Set(ImageAnalyzer.supportedTextRecognitionLanguages)
        var configuration = ImageAnalyzer.Configuration(.text)
        let usable = locales.filter { supported.contains($0) }
        if !usable.isEmpty { configuration.locales = usable }
        let requestConfiguration = configuration
        return await TextAnalysisDeadline<String>.run(seconds: timeout) {
            let analyzer = ImageAnalyzer()
            return try? await analyzer.analyze(image, orientation: .up, configuration: requestConfiguration).transcript
        }
    }

    // MARK: Barcodes

    /// Every symbology Vision supports (QR, Aztec, PDF417, EAN, Code 128…).
    static func detectBarcodes(_ image: CGImage, symbologies: [VNBarcodeSymbology]? = nil) async throws -> [TextCaptureBarcode] {
        let request = VNDetectBarcodesRequest()
        request.revision = VNDetectBarcodesRequest.currentRevision
        if let symbologies { request.symbologies = symbologies }
        return try await runVision(qos: .userInitiated, cancel: { request.cancel() }) {
            try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
            var seen = Set<String>()
            return (request.results ?? []).compactMap { observation -> TextCaptureBarcode? in
                guard let payload = observation.payloadStringValue, !payload.isEmpty,
                      seen.insert(payload).inserted else { return nil }
                return TextCaptureBarcode(payload: payload, symbology: observation.symbology.rawValue)
            }
        }
    }
}
