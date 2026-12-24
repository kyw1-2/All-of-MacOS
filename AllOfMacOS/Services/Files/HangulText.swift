import AOMCore
import AppKit
import UniformTypeIdentifiers

/// 9.4 (new feature 4): "HWP to Text". A Hangul document as Markdown on the
/// clipboard or in a file beside it, from the file lists, the launcher and the
/// Files page's Tools menu; and `AllOfMacOS read` for a terminal and an agent.
@MainActor
enum HangulText {
    static var types: [UTType] { HangulDocument.extensions.sorted().compactMap { UTType(filenameExtension: $0) } }

    static func pick() {
        let panel = AOMFilePicker.open(multiple: true, types: types)
        panel.message = "Choose Hangul documents to copy as Markdown."
        panel.prompt = "Copy as Markdown"
        guard AOMOverlayActivation.runModal(panel) == .OK else { return }
        copy(panel.urls)
    }

    static func copy(_ files: [URL]) {
        read(files, "Copy", isCopy: true) { read, job in
            let text = read.count == 1 ? read[0].document.markdown
                : read.map { "# \($0.file.lastPathComponent)\n\n\($0.document.markdown)" }.joined(separator: "\n")
            let board = NSPasteboard.general
            board.clearContents()
            return board.setString(text, forType: .string) ? [] : [AOMJobFailure("Clipboard", "The text couldn't be put there")]
        }
    }

    /// A .md beside each document, never over one that is there.
    static func save(_ files: [URL]) {
        read(files, "Save", isCopy: false) { read, job in
            var made: [URL] = [], failures: [AOMJobFailure] = []
            for (file, document) in read {
                let place = AOMPathPolicy.uniqueURL(file.deletingPathExtension().appendingPathExtension("md"))
                do {
                    try Data(document.markdown.utf8).write(to: place, options: .withoutOverwriting)
                    made.append(place)
                } catch { failures.append(AOMJobFailure(file.lastPathComponent, error.localizedDescription)) }
            }
            if let first = made.first { job.showInFinder(made, in: first.deletingLastPathComponent()) }
            return failures
        }
    }

    private typealias Read = (file: URL, document: HangulDocument)

    private static func read(_ files: [URL], _ verb: String, isCopy: Bool, then finish: @escaping @MainActor ([Read], AOMJob) -> [AOMJobFailure]) {
        let files = files.filter(HangulDocument.isOne)
        guard !files.isEmpty else { return }
        let what = files.count == 1 ? files[0].lastPathComponent : "\(files.count) Documents"
        let job = AOMJobs.shared.start(.convert, "\(verb) \(what) as Markdown", AOMJobProgress("Reading", total: Int64(files.count), unit: .files), isOnItsOwn: true)
        let line = job.line
        Task.detached(priority: .userInitiated) {
            var read: [Read] = [], failures: [AOMJobFailure] = []
            for (index, file) in files.enumerated() where !line.isStopped {
                do { read.append((file, try autoreleasepool { try HangulDocument.read(file) })) } catch {
                    failures.append(AOMJobFailure(file.lastPathComponent, error.localizedDescription))
                }
                line.report(AOMJobProgress("Reading", done: Int64(index + 1), total: Int64(files.count), unit: .files))
            }
            let (all, failed) = (read, failures)
            await MainActor.run {
                guard !line.isStopped else {
                    job.end(AOMJobEnd(.stopped, "Stopped; nothing was \(isCopy ? "copied" : "saved")"))
                    return
                }
                let more = all.isEmpty ? [] : finish(all, job)
                job.end(end(all.map(\.document), of: files.count, isCopy: isCopy, failures: failed + more))
            }
        }
    }

    /// Pure: "Copied as Markdown, 12 tables. Left out: 3 pictures".
    nonisolated static func end(_ documents: [HangulDocument], of count: Int, isCopy: Bool, failures: [AOMJobFailure]) -> AOMJobEnd {
        let verb = isCopy ? "Copied" : "Saved"
        guard !documents.isEmpty, failures.isEmpty || documents.count + failures.count == count else {
            return AOMJobEnd(.failed, failures.count == 1 ? failures[0].reason : "Nothing was \(verb.lowercased())", failures: failures)
        }
        var sum = HangulDocument(), tables = 0
        for document in documents {
            tables += document.tables
            sum.equations += document.equations
            sum.pictures += document.pictures
        }
        var words = count == 1 ? "\(verb) as Markdown" : "\(verb) \(documents.count) of \(count) documents as Markdown"
        if count > 1, documents.count == count { words = "\(verb) \(count) documents as Markdown" }
        if tables > 0 { words += ", \(tables) table\(tables == 1 ? "" : "s")" }
        if let left = sum.leftOut { words += ". " + left }
        return AOMJobEnd(.done, words, failures: failures)
    }
}

/// `AllOfMacOS read <file>…`: Hangul documents as Markdown on standard output.
/// Nothing of AOM is begun for it.
enum HangulReadCommand {
    static let word = "read"

    static func run(_ arguments: [String]) -> Never {
        signal(SIGPIPE, SIG_IGN)
        let (text, problems) = answer(arguments)
        FileHandle.standardError.write(Data(problems.map { "aom read: \($0)\n" }.joined().utf8))
        try? FileHandle.standardOutput.write(contentsOf: Data(text.utf8))
        exit(problems.isEmpty ? 0 : 1)
    }

    static func answer(_ arguments: [String], in folder: String = FileManager.default.currentDirectoryPath) -> (text: String, problems: [String]) {
        guard !arguments.isEmpty else { return ("", ["Name one or more .hwp or .hwpx files."]) }
        var parts: [String] = [], problems: [String] = []
        for argument in arguments {
            let file = URL(fileURLWithPath: argument, relativeTo: URL(fileURLWithPath: folder, isDirectory: true))
            do {
                let text = try HangulDocument.read(file).markdown
                parts.append(arguments.count == 1 ? text : "# \(file.lastPathComponent)\n\n\(text)")
            } catch { problems.append("\(argument): \(error.localizedDescription)") }
        }
        return (parts.joined(separator: "\n"), problems)
    }

    /// The line for a shell's settings that makes `aom` a word there.
    static func alias(executable: String = Bundle.main.executablePath ?? "") -> String {
        "alias aom=\(AgentLimitsCommand.quoted(AgentLimitsCommand.quoted(executable)))"
    }
}
