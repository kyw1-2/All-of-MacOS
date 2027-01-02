import AOMCore
import SwiftUI

/// 9.3 (U2): what can be done to files, said once, as for captures, clips and
/// automations. The shelf on the Files page, the floating shelf and the recent
/// files make their buttons, right-click menu, "…", keys and VoiceOver actions
/// from it.
@MainActor
struct FileActionList {
    /// What the screen does in its own way. Nil: it doesn't offer it.
    struct Page {
        var open: @MainActor ([URL]) -> Void = { FilesFileActions.open($0) }
        var quickLook: (@MainActor ([URL]) -> Void)?
        var share: @MainActor ([URL]) -> Void = { AOMShare.show($0) }
        var airDrop: (@MainActor () -> Void)?
        var makeZip: (@MainActor () -> Void)?
        var compress: (@MainActor ([URL]) -> Void)?
        var moveTo: (@MainActor () -> Void)?
        var copyTo: (@MainActor () -> Void)?
        /// The tools that take what is chosen: Convert, Compare, Extract Files.
        var opensTools = false
        /// 9.7: can they be handed in together. Offered for files that are gone
        /// as well, as that is what it says.
        var check: (title: String?, run: @MainActor () -> Void)?
        /// 9.8: one file to come back to at a time.
        var reminds = false
        var pin: (isPinned: Bool, run: @MainActor () -> Void)?
        /// "Remove from Shelf…" asks first.
        var remove: (title: String, run: @MainActor () -> Void)?
        var trash: (@MainActor () -> Void)?
        /// What was done, or why it wasn't.
        var say: @MainActor (String, AOMTone) -> Void
    }

    let urls: [URL]
    /// All of them are where they were, as far as is known: it is looked up
    /// again before anything is done.
    var exist = true
    /// Of `urls`, for Compare. Nil: not known, so it isn't offered for them.
    var folders: Set<URL> = []
    let page: Page
    /// The files as they are now, or nil when the list has changed under an
    /// open menu.
    let live: @MainActor () -> [URL]?

    var actions: [AOMBarAction] { AOMBarAction.list { action($0) } }
    func actions(only verbs: Set<AOMVerb>) -> [AOMBarAction] { AOMBarAction.list(only: verbs) { action($0) } }

    private func action(_ verb: AOMVerb) -> AOMBarAction? {
        guard !urls.isEmpty else { return nil }
        switch verb {
        case .open: return there(verb) { page.open($0) }
        case .copy: return there(verb, several("Copy")) { copy($0) }
        case .copyAsSteps:
            return urls.count > 1 && urls.allSatisfy(PictureSteps.isOne) ? there(verb) { PictureSteps.copy(files: $0) } : nil
        case .share: return there(verb) { page.share($0) }
        case .airDrop: return exist ? page.airDrop.map { run in all(verb) { _ in run() } } : nil
        case .makeZip: return exist ? page.makeZip.map { run in all(verb) { _ in run() } } : nil
        case .forWindows: return exist ? AOMBarAction(verb, choices: forWindows) : nil
        case .forExcel: return exist && urls.allSatisfy(ExcelCSV.isOne) ? there(verb) { ExcelCSV.make($0) } : nil
        case .asMarkdown: return exist && urls.allSatisfy(HangulDocument.isOne) ? AOMBarAction(verb, choices: asMarkdown) : nil
        case .withoutLocation: return exist && urls.contains(where: PhotoLocation.isOne) ? there(verb) { PhotoLocation.copy($0) } : nil
        case .searchable: return exist && urls.allSatisfy(SearchablePDF.isOne) ? there(verb) { SearchablePDF.make($0) } : nil
        case .convert:
            let media = page.opensTools ? urls.filter { MediaConverter.kind(of: $0) != nil } : []
            return media.isEmpty ? nil : there(verb) { now in AOMFileToolsLauncher.convertMedia(now.filter(media.contains)) }
        case .fitSize:
            let files = page.opensTools ? urls.filter { FitToSize.kind(of: $0) != nil } : []
            return files.isEmpty ? nil : there(verb) { now in AOMFileToolsLauncher.fitToSize(now.filter(files.contains)) }
        case .compare: return page.opensTools ? compare : nil
        // Not through `withLive`, which leaves out the files that are gone.
        case .checkSubmission: return page.check.map { AOMBarAction(verb, $0.title, run: $0.run) }
        case .remindMe:
            guard page.reminds, exist, urls.count == 1, !folders.contains(urls[0]) else { return nil }
            return AOMBarAction(verb, choices: FileReminders.choices(for: urls[0]))
        case .quickLook: return page.quickLook.flatMap { look in there(verb) { look($0) } }
        case .downloadSource:
            return urls.count == 1 && !folders.contains(urls[0]) ? there(verb) { if let file = $0.first { DownloadSourceWindow.show(file) } } : nil
        case .showInFinder: return there(verb) { FilesFileActions.reveal($0) }
        case .pin: return page.pin.map { pin in all(verb, pin.isPinned ? "Unpin" : nil) { _ in pin.run() } }
        case .copyPath: return all(verb, urls.count == 1 ? nil : "Copy Paths") { copyPaths($0, as: .path) }
        case .copyPathAs: return AOMBarAction(verb, choices: pathForms)
        case .linkedItems: return AOMBarAction(verb, choices: linkedItems)
        case .moveTo: return exist ? page.moveTo.map { run in all(verb) { _ in run() } } : nil
        case .copyTo: return exist ? page.copyTo.map { run in all(verb) { _ in run() } } : nil
        case .compress: return exist ? page.compress.map { run in all(verb) { run($0) } } : nil
        case .extractFiles: return page.opensTools ? extract : nil
        case .removeFromShelf: return page.remove.map { remove in all(verb, remove.title) { _ in remove.run() } }
        case .moveToTrash: return exist ? page.trash.map { run in all(verb) { _ in run() } } : nil
        default: return nil
        }
    }

    private func several(_ word: String) -> String? { urls.count == 1 ? nil : "\(word) \(FileWords.items(urls.count))" }

    private func all(_ verb: AOMVerb, _ title: String? = nil, _ perform: @escaping @MainActor ([URL]) -> Void) -> AOMBarAction {
        AOMBarAction(verb, title) { withLive(perform) }
    }

    private func withLive(_ perform: @MainActor ([URL]) -> Void) {
        guard let now = live() else { return page.say("The files changed. Choose them again.", .neutral) }
        perform(now)
    }

    /// Only for files that are there.
    private func there(_ verb: AOMVerb, _ title: String? = nil, _ perform: @escaping @MainActor ([URL]) -> Void) -> AOMBarAction? {
        exist ? all(verb, title, perform) : nil
    }

    private func copy(_ now: [URL]) {
        page.say(FilesFileActions.copyFiles(now) ? (now.count == 1 ? "Copied “\(now[0].lastPathComponent)”" : "Copied \(FileWords.items(now.count))")
            : "Couldn't copy the files.", .neutral)
    }

    private func copyPaths(_ now: [URL], as form: FileReferenceFormat) {
        FilesFileActions.copyPaths(now, as: form)
        page.say(FileWords.copied(form, count: now.count), .neutral)
    }

    private var pathForms: [AOMBarAction] {
        FileReferenceFormat.allCases.filter { $0 != .path }.map { form in
            // 9.3.1: says so too when the files changed under the open menu.
            .choice(form.title, help: form.example) { withLive { copyPaths($0, as: form) } }
        }
    }

    /// 9.4: what a Windows PC shows as it is here.
    private var forWindows: [AOMBarAction] {
        func line(_ title: String, _ symbol: String, _ help: String, _ run: @escaping @MainActor ([URL]) -> Void) -> AOMBarAction {
            .choice(title, symbol: symbol, help: help) { [live] in if let now = live() { run(now) } }
        }
        return [line("Make ZIP", "doc.zipper", "Korean names open whole on Windows, without the Mac's hidden files") { WindowsFiles.makeZip($0) },
                line("Fix Korean Names", "character.cursor.ibeam", "Names that show letter by letter elsewhere, put together again") { WindowsFiles.fixNames($0) }]
    }

    /// 9.4: a Hangul document's words and tables.
    private var asMarkdown: [AOMBarAction] {
        [.choice("Copy as Markdown", symbol: "doc.on.doc", help: "Words and tables, for a note or an AI") { withLive { HangulText.copy($0) } },
         .choice("Save as Markdown", symbol: "square.and.arrow.down", help: "A .md file beside the document") { withLive { HangulText.save($0) } }]
    }

    private var linkedItems: [AOMBarAction] {
        guard urls.count == 1 else { return [] }
        return FileWords.links(of: urls[0])
    }

    /// Two that can be compared.
    private var compare: AOMBarAction? {
        guard urls.count == 2, exist else { return nil }
        let pdfs = urls.filter { $0.pathExtension.lowercased() == "pdf" }
        let areFolders = urls.filter(folders.contains).count
        if pdfs.count == 2 { return there(.compare, "Compare the Two PDFs") { AOMFileToolsLauncher.comparePDFs($0) } }
        if areFolders == 2 { return there(.compare, "Compare the Two Folders") { AOMFileToolsLauncher.compareFolders($0) } }
        guard pdfs.isEmpty, areFolders == 0 else { return nil }
        return there(.compare, "Compare the Two Files") { AOMFileToolsLauncher.compareFiles($0) }
    }

    private var extract: AOMBarAction? {
        let archives = urls.filter { $0.pathExtension.lowercased() == "zip" || AOMArchive.isArchive($0) }
        guard archives.count == 1, let archive = archives.first else { return nil }
        return there(.extractFiles) { now in
            guard now.contains(archive) else { return }
            if archive.pathExtension.lowercased() == "zip" { AOMFileToolsLauncher.openZip(archive) } else { AOMFileToolsLauncher.archives(archive) }
        }
    }
}

/// How the file lists say how many there are and what became of them.
@MainActor
enum FileWords {
    nonisolated static func items(_ count: Int) -> String { count == 1 ? "1 item" : "\(count.formatted()) items" }

    /// "Copied as File URL", "Copied 3 paths quoted for Terminal".
    nonisolated static func copied(_ form: FileReferenceFormat, count: Int) -> String {
        let what = count == 1 ? "Copied" : "Copied \(count) paths"
        switch form {
        case .path: return count == 1 ? "Copied the path" : "Copied \(count) paths"
        case .shellQuoted: return "\(what) quoted for Terminal"
        default: return "\(what) as \(form.title)"
        }
    }

    /// What a file is linked to (Hookmark's Related). Nothing without links.
    static func links(of url: URL) -> [AOMBarAction] {
        let linked = ItemLinks.shared.linked(to: url)
        guard !linked.isEmpty else { return [] }
        return linked.map { item in
            .choice(item.title, id: "\(item.id)", symbol: LinkedItemsView.symbol(item)) { ItemLinks.shared.open(item) }
        } + [.choice("All Linked Items…", startsGroup: true) { ItemLinks.shared.showRelated(toFile: url) }]
    }
}
