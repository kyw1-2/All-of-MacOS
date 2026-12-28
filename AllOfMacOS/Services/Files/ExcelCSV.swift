import AOMCore
import AppKit
import UniformTypeIdentifiers

/// 9.11: "Make a Copy for Excel". A CSV whose Korean is broken in Excel, as a
/// copy beside it that Excel reads. The original is never written to.
@MainActor
enum ExcelCSV {
    nonisolated static let extensions: Set<String> = ["csv", "tsv"]
    nonisolated static func isOne(_ url: URL) -> Bool { extensions.contains(url.pathExtension.lowercased()) }

    static func pick() {
        let panel = AOMFilePicker.open(multiple: true, types: [.commaSeparatedText, .tabSeparatedText])
        panel.message = "Choose CSV files whose words are broken in Excel. The originals stay as they are."
        panel.prompt = "Make a Copy"
        guard AOMOverlayActivation.runModal(panel) == .OK else { return }
        make(panel.urls)
    }

    static func make(_ files: [URL]) {
        let files = files.filter(isOne)
        guard !files.isEmpty else { return }
        let what = files.count == 1 ? files[0].lastPathComponent : "\(files.count) CSV Files"
        let job = AOMJobs.shared.start(.convert, "Copy \(what) for Excel", AOMJobProgress("Reading", total: Int64(files.count), unit: .files), isOnItsOwn: true)
        let work = Task { @MainActor in
            var made: [URL] = [], fine = 0, failures: [AOMJobFailure] = [], other: URL?, asked = false
            for (index, file) in files.enumerated() {
                job.line.report(AOMJobProgress("Reading", done: Int64(index), total: Int64(files.count), unit: .files, detail: file.lastPathComponent))
                do {
                    let outcome: ExcelCSVCopy.Outcome
                    do { outcome = try await ExcelCSVCopy.makeCopy(of: file) } catch ExcelCSVCopy.Failure.cannotWrite {
                        // A disk that can only be read: asked once for all of them.
                        if !asked { asked = true; other = askForFolder() }
                        guard let other else { throw ExcelCSVCopy.Failure.cannotWrite }
                        outcome = try await ExcelCSVCopy.makeCopy(of: file, in: other)
                    }
                    switch outcome {
                    case .alreadyCompatible: fine += 1
                    case .created(let url, _): made.append(url)
                    }
                } catch ExcelCSVCopy.Failure.cancelled { break } catch is CancellationError { break } catch {
                    failures.append(AOMJobFailure(file.lastPathComponent, error.localizedDescription))
                }
            }
            if let first = made.first { job.showInFinder(made, in: first.deletingLastPathComponent()) }
            if Task.isCancelled {
                job.end(AOMJobEnd(.stopped, made.isEmpty ? "Stopped; nothing was made" : "Stopped after \(made.count) of \(files.count)"))
                return
            }
            let end = end(made: made.count, fine: fine, failures: failures)
            job.end(end)
            if failures.isEmpty {
                AOMExtraNotice.say(made.isEmpty ? "Opens as It Is" : "Ready for Excel", made.count == 1 ? made[0].lastPathComponent : end.summary,
                                   symbol: "tablecells", key: "excelCSV")
            }
        }
        job.onStop = { work.cancel() }
    }

    private static func askForFolder() -> URL? {
        let panel = AOMFilePicker.open(files: false, folders: true, multiple: false, createsFolders: true,
                                       message: "AOM can’t save beside the original. Choose a folder for the copy.", prompt: "Save Here")
        return AOMOverlayActivation.runModal(panel) == .OK ? panel.url : nil
    }

    /// Pure: "Made 2 copies; 1 opens as it is".
    nonisolated static func end(made: Int, fine: Int, failures: [AOMJobFailure]) -> AOMJobEnd {
        guard made + fine > 0 else {
            return AOMJobEnd(.failed, failures.count == 1 ? failures[0].reason : "No copy was made", failures: failures)
        }
        let words = [made > 0 ? "Made \(made) cop\(made == 1 ? "y" : "ies")" : nil,
                     fine > 0 ? (fine == 1 && made == 0 ? "Excel opens it as it is" : "\(fine) open\(fine == 1 ? "s" : "") as \(fine == 1 ? "it is" : "they are")") : nil,
                     failures.isEmpty ? nil : "\(failures.count) left out"].compactMap { $0 }.joined(separator: "; ")
        return AOMJobEnd(failures.isEmpty ? .done : .failed, words, failures: failures)
    }
}
