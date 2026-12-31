import AOMCore
import AppKit
import PDFKit

/// 9.5: "Make Searchable". The words on a scanned PDF are read on this Mac and
/// laid over its pages, unseen. The scan stays; the new file is beside it.
@MainActor
enum SearchablePDF {
    static func isOne(_ url: URL) -> Bool { url.pathExtension.lowercased() == "pdf" }
    static let dpi = 200

    static func pick() {
        let panel = AOMFilePicker.open(multiple: true, types: [.pdf])
        panel.message = "Choose scanned PDFs. Their words are read on this Mac."
        panel.prompt = "Make Searchable"
        guard AOMOverlayActivation.runModal(panel) == .OK else { return }
        make(panel.urls)
    }

    static func make(_ files: [URL]) {
        for file in files.filter(isOne) { make(file) }
    }

    private static func make(_ file: URL) {
        let job = AOMJobs.shared.start(.convert, "Make \(file.lastPathComponent) Searchable", AOMJobProgress("Reading", unit: .items), isOnItsOwn: true)
        let line = job.line
        Task.detached(priority: .userInitiated) {
            let result: Result<(place: URL, read: Int), Error>
            do { result = .success(try await write(file, line)) } catch { result = .failure(error) }
            await MainActor.run {
                switch result {
                case .success(let made):
                    job.showInFinder([made.place], in: made.place.deletingLastPathComponent())
                    job.end(AOMJobEnd(.done, "Made \(made.place.lastPathComponent); \(made.read == 1 ? "1 page was" : "\(made.read) pages were") read"))
                case .failure(is CancellationError):
                    job.end(AOMJobEnd(.stopped, "Stopped; nothing was made"))
                case .failure(let error):
                    job.onRetry = { make(file) }
                    job.end(AOMJobEnd(.failed, error.localizedDescription))
                }
            }
        }
    }

    enum Failure: LocalizedError, Equatable {
        case hasWords, noWords, unreadable(Int)
        var errorDescription: String? {
            switch self {
            case .unreadable(let page): "Page \(page) can’t be read, so no copy was made."
            case .hasWords: "Every page can be searched already."
            case .noWords: "No words were found on its pages."
            }
        }
    }

    /// Pages with words of their own stay as they are.
    nonisolated static func write(_ file: URL, _ line: AOMJobLine? = nil,
                                  read: (CGImage) async throws -> [PDFTools.Line] = { image in
                                      try await TextRecognitionService.recognizeWithLayout(image).map { PDFTools.Line(text: $0.text, box: $0.box) }
                                  }) async throws -> (place: URL, read: Int) {
        let source = try PDFTools.open(file), count = source.pageCount
        let result = PDFDocument()
        var pages = 0, silent = 0
        for index in 0..<count {
            if line?.isStopped == true || Task.isCancelled { throw CancellationError() }
            line?.report(AOMJobProgress("Reading page \(index + 1)", done: Int64(index), total: Int64(count), unit: .items))
            // One that can't be read was left out of the copy without a word.
            guard let page = source.page(at: index) else { throw Failure.unreadable(index + 1) }
            var made: PDFPage?
            if !PDFTools.hasWords(page), let image = PDFTools.render(page, dpi: dpi) {
                let lines = try await read(image)
                if line?.isStopped == true || Task.isCancelled { throw CancellationError() }
                if lines.isEmpty { silent += 1 } else { made = PDFTools.page(page, with: lines) }
            }
            if made != nil { pages += 1 }
            guard let next = made ?? page.copy() as? PDFPage else { throw PDFTools.Failure.notWritten(file.lastPathComponent) }
            result.insert(next, at: result.pageCount)
        }
        guard pages > 0 else { throw silent > 0 ? Failure.noWords : Failure.hasWords }
        result.documentAttributes = source.documentAttributes
        var folder = file.deletingLastPathComponent()
        if !FileManager.default.isWritableFile(atPath: folder.path) {
            folder = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first ?? folder
        }
        let place = AOMPathPolicy.uniqueURL(folder.appendingPathComponent(file.deletingPathExtension().lastPathComponent + " searchable.pdf"))
        if line?.isStopped == true || Task.isCancelled { throw CancellationError() }
        try PDFTools.write(result, to: place) { PDFDocument(url: $0)?.pageCount == count }
        return (place, pages)
    }
}

/// 9.5: "Copy Without Location": photos and films ready to be pasted into a
/// message or a mail, without where they were taken. The originals stay as
/// they are; what else is among the files is copied as it is.
@MainActor
enum PhotoLocation {
    static func isOne(_ url: URL) -> Bool { LocationRemover.kind(of: url) != nil }

    static func pick() {
        let panel = AOMFilePicker.open(multiple: true, types: [.image, .movie])
        panel.message = "Choose photos and films. Copies without their location go to the clipboard."
        panel.prompt = "Copy Without Location"
        guard AOMOverlayActivation.runModal(panel) == .OK else { return }
        copy(panel.urls)
    }

    static func copy(_ files: [URL]) {
        guard !files.isEmpty else { return }
        let job = AOMJobs.shared.start(.convert, files.count == 1 ? "Copy \(files[0].lastPathComponent) Without Location" : "Copy \(files.count) Files Without Location",
                                       AOMJobProgress("Copying", total: Int64(files.count), unit: .files), isOnItsOwn: true)
        let line = job.line
        Task.detached(priority: .userInitiated) {
            let made = await copies(of: files, line)
            await MainActor.run {
                if line.isStopped { job.end(AOMJobEnd(.stopped, "Stopped; the clipboard is as it was")); return }
                // One that kept its location must not go out unnoticed.
                guard !made.files.isEmpty, FilesFileActions.copyFiles(made.files) else {
                    job.end(AOMJobEnd(.failed, made.failures.first?.reason ?? "The files couldn’t be put on the clipboard"))
                    return
                }
                let said = !made.failures.isEmpty ? "Copied \(AOMJobUnit.files.count(Int64(made.files.count))); \(made.failures.count) left out"
                    : made.cleaned == 0 ? "Copied; none of them told a place"
                    : "Copied; the location is out of \(made.cleaned == 1 ? "1 file" : "\(made.cleaned) files")"
                job.end(AOMJobEnd(made.failures.isEmpty ? .done : .failed, said, failures: made.failures))
                if made.failures.isEmpty { AOMExtraNotice.say("Ready to Paste", made.cleaned == 0 ? "No location in it" : "Without location", symbol: "location.slash", key: "photoLocation") }
            }
        }
    }

    /// In a folder that macOS empties by itself.
    nonisolated static func copies(of files: [URL], _ line: AOMJobLine? = nil) async -> (files: [URL], cleaned: Int, failures: [AOMJobFailure]) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("AOM Without Location/\(UUID().uuidString)", isDirectory: true)
        var ready: [URL] = [], cleaned = 0, failures: [AOMJobFailure] = []
        for (index, file) in files.enumerated() where line?.isStopped != true {
            line?.report(AOMJobProgress("Copying", done: Int64(index), total: Int64(files.count), unit: .files, detail: file.lastPathComponent))
            do {
                guard try await LocationRemover.hasLocation(file) else { ready.append(file); continue }
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let place = AOMPathPolicy.uniqueURL(folder.appendingPathComponent(file.lastPathComponent))
                try await LocationRemover.copy(file, to: place)
                ready.append(place)
                cleaned += 1
            } catch { failures.append(AOMJobFailure(file.lastPathComponent, error.localizedDescription)) }
        }
        return (ready, cleaned, failures)
    }
}

/// The Finder's Services menu (Info.plist, NSServices).
extension AppDelegate {
    @objc func copyWithoutLocation(_ pasteboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        let files = files(on: pasteboard)
        guard files.contains(where: { LocationRemover.kind(of: $0) != nil }) else { error.pointee = "Select one or more photos or films."; return }
        Task { @MainActor in PhotoLocation.copy(files) }
    }
}
