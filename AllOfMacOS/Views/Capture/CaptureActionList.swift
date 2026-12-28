import AOMCore
import AppKit
import SwiftUI

/// 9.3 (U2): what can be done to captures, said once. The bar, the right-click
/// menu, "…", the buttons over a picture, the keys and VoiceOver all ask here.
@MainActor
struct CaptureActionList {
    /// What only the page can do.
    struct Page {
        let copy: @MainActor ([CaptureHistoryEntry]) -> Void
        let save: @MainActor ([CaptureHistoryEntry]) -> Void
        /// Shows it large on the page. Nil where that is what the page does.
        var look: (@MainActor (CaptureHistoryEntry) -> Void)?
        /// Takes it into a selection of several, or out of it. Nil likewise.
        var choose: (@MainActor (CaptureHistoryEntry) -> Void)?
        var remove: (@MainActor ([CaptureHistoryEntry]) -> Void)?
        let say: @MainActor (String, AOMTone) -> Void
        /// For a window that is there for one capture: asked when something
        /// begins, and told whether it was done.
        var ending: (@MainActor () -> (Bool) -> Void)?
    }

    /// What was known of them when the list was made.
    let captures: CaptureSelectionSnapshot
    /// Several are being picked and this is one of them.
    var isPicked = false
    /// The page looked for a recording's file, and it is gone.
    var isGone = false
    /// The page is still at the last copy or file it was asked for.
    var isCopying = false
    var isSaving = false
    let page: Page
    /// The captures as they are now, or nil when they changed since the list
    /// was made: a menu can stay open over an edit, a search or a removal.
    let live: @MainActor () -> [CaptureHistoryEntry]?

    /// The buttons over a picture under the pointer.
    static let plate: Set<AOMVerb> = [.copy, .annotate, .editRecording, .save, .pinToScreen, .quickLook, .showInFinder]
    /// The two at the end of a row, and what a double-click or ↩ does.
    static let row: Set<AOMVerb> = [.copy, .annotate, .editRecording]
    static let edit: Set<AOMVerb> = [.annotate, .editRecording]

    var actions: [AOMBarAction] { AOMBarAction.list { action($0) } }
    func actions(only verbs: Set<AOMVerb>) -> [AOMBarAction] { AOMBarAction.list(only: verbs) { action($0) } }

    private func action(_ verb: AOMVerb) -> AOMBarAction? {
        let single = captures.single, isMissing = captures.missingRecording || isGone
        switch verb {
        case .copy:
            return all(verb, isCopying ? "Copying…" : nil, isEnabled: !isCopying && !isMissing) { page.copy($0) }
        case .copyAsSteps:
            // 9.11: several pictures as one, numbered in the order they were taken.
            guard single == nil, captures.recordings == 0 else { return nil }
            return all(verb, help: "One picture with each step numbered, oldest first") { PictureSteps.copy(captures: $0) }
        case .annotate, .editRecording:
            guard single?.recording == (verb == .editRecording) else { return nil }
            return one(verb, isEnabled: !isMissing, help: single?.recording == true ? "Trim it and choose its size (Return)" : "Open it in the editor (Return)") { entry in
                let end = page.ending?()
                let isOpen = CapturePreviewActions.edit(entry)
                end?(isOpen)
            }
        case .save:
            guard captures.unsaved > 0 else { return nil }
            return all(verb, isSaving ? "Saving…" : single == nil ? "Save \(captures.unsaved.formatted())" : nil, isEnabled: !isSaving,
                       help: single == nil ? "Save those that have no file yet" : nil) { page.save($0) }
        case .saveAs:
            return isMissing ? nil : one(verb) { CapturePreviewActions.saveAs($0, completion: page.ending?() ?? { _ in }) }
        case .pinToScreen:
            guard single?.recording == false else { return nil }
            return one(verb) { entry in
                let end = page.ending?()
                PinnedScreenshotController.shared.pin(entry: entry, url: entry.currentCaptureURL)
                page.say("Pinned to the screen", .success)
                end?(true)
            }
        case .share:
            return all(verb, isEnabled: !isMissing) { CapturePreviewActions.share($0) }
        case .quickLook:
            return page.look.flatMap { look in one(verb) { look($0) } }
        case .openInWindow:
            return page.ending == nil ? one(verb) { QuickAccessExpandedPreview.shared.open(entry: $0) } : nil
        case .showInFinder:
            return withFiles(verb) { NSWorkspace.shared.activateFileViewerSelecting($0) }
        case .keep:
            // Of several nothing is ever let go: the older ones among them
            // would be past the limits and gone.
            if single == nil, captures.allKept { return all(verb, isEnabled: false, isOn: true) { _ in } }
            return all(verb, isOn: captures.allKept) { entries in
                let isKept = entries.count == 1 && entries[0].isPinned
                if isKept { CaptureHistory.shared.togglePin(entries[0]) } else { CaptureHistory.shared.keepInHistory(Set(entries.map(\.id))) }
                page.say(isKept ? "No longer kept in history" : entries.count == 1 ? "Kept in history" : "Kept \(entries.count) captures in history", .success)
            }
        case .reopen:
            return one(verb) { CaptureCoordinator.shared.restoreToQuickAccess($0) }
        case .choose:
            return page.choose.flatMap { choose in one(verb, isPicked ? "Deselect" : nil) { choose($0) } }
        case .copyFile:
            // Copy on a recording copies its file already.
            guard captures.recordings == 0 else { return nil }
            return withFiles(verb) { files in
                let isCopied = files.count == 1 ? ScreenCaptureService.shared.copyFileToClipboard(files[0]) : FilesFileActions.copyFiles(files)
                page.say(isCopied ? (files.count == 1 ? "File copied" : "\(files.count) files copied") : "Couldn't copy the file", isCopied ? .success : .danger)
            }
        case .copyPath:
            return withFiles(verb) { files in
                AOMPlainText.write(files.map(\.path).joined(separator: "\n"))
                page.say(files.count == 1 ? "Path copied" : "\(files.count) paths copied", .success)
            }
        case .copyTable:
            // 9.4: the cells of the table in the picture.
            guard single?.recording == false else { return nil }
            return one(verb, isEnabled: !isMissing, help: "Opens the table in the picture as cells") { CaptureActions.copyTable(of: $0) }
        case .runScript:
            // 9.4: the launcher's own scripts that take a word, with its file.
            guard captures.single != nil, captures.allSaved else { return nil }
            return AOMBarAction(verb, choices: CaptureScripts.offered().map { script in
                .choice(script.title, id: script.id, help: script.description) { [live] in
                    guard let entry = live()?.first else { return }
                    guard let file = entry.currentCaptureURL else {
                        return page.say("The capture's file is missing or could not be verified.", .warning)
                    }
                    CaptureScripts.run(script, on: file)
                }
            })
        case .removeFromHistory:
            return page.remove.map { remove in
                all(verb, single == nil ? "Remove \(captures.count.formatted()) from History…" : nil) { remove($0) }
            }
        default:
            return nil
        }
    }

    private func all(_ verb: AOMVerb, _ title: String? = nil, isEnabled: Bool = true, isOn: Bool? = nil, help: String? = nil,
                     _ work: @escaping @MainActor ([CaptureHistoryEntry]) -> Void) -> AOMBarAction {
        var action = AOMBarAction(verb, title, isOn: isOn, help: help) { [live] in
            if let entries = live() { work(entries) }
        }
        action.isEnabled = isEnabled
        return action
    }

    /// What is done to one capture at a time.
    private func one(_ verb: AOMVerb, _ title: String? = nil, isEnabled: Bool = true, help: String? = nil,
                     _ work: @escaping @MainActor (CaptureHistoryEntry) -> Void) -> AOMBarAction? {
        guard captures.single != nil else { return nil }
        return all(verb, title, isEnabled: isEnabled, help: help) { entries in if let entry = entries.first { work(entry) } }
    }

    /// Where each has its file. It is looked for again when it is wanted.
    private func withFiles(_ verb: AOMVerb, _ work: @escaping @MainActor ([URL]) -> Void) -> AOMBarAction? {
        guard captures.allSaved else { return nil }
        return all(verb) { entries in
            let files = entries.compactMap(\.currentCaptureURL)
            guard files.count == entries.count else {
                return page.say(entries.count == 1 ? "The capture's file is missing or could not be verified."
                                : "Some of the files are missing or could not be verified.", .warning)
            }
            work(files)
        }
    }
}

/// Sharing that was asked for in a menu, in the bar or by a key: there is no
/// button for the list of services to hang on, so it opens at the pointer, or
/// at the foot of the window when the pointer isn't over it.
@MainActor
enum AOMShare {
    private static var picker: NSSharingServicePicker?

    /// `window`: a panel that AppKit doesn't count among the app's own.
    static func show(_ items: [Any], in window: NSWindow? = nil) {
        guard !items.isEmpty else { return }
        // After the menu that asked has closed.
        DispatchQueue.main.async {
            guard let window = window ?? NSApp.keyWindow ?? NSApp.mainWindow, let view = window.contentView else { return }
            let pointer = view.convert(window.mouseLocationOutsideOfEventStream, from: nil)
            let foot = CGPoint(x: view.bounds.midX, y: view.isFlipped ? view.bounds.maxY - AOMSize.actionBarHeight : AOMSize.actionBarHeight)
            let picker = NSSharingServicePicker(items: items)
            self.picker = picker
            picker.show(relativeTo: CGRect(origin: view.bounds.contains(pointer) ? pointer : foot, size: CGSize(width: 1, height: 1)),
                        of: view, preferredEdge: view.isFlipped ? .minY : .maxY)
            // 9.3.1: a capture without a file is shared as its full picture,
            // which stayed with the list of services until the next sharing.
            DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [weak picker] in
                MainActor.assumeIsolated { if self.picker === picker { self.picker = nil } }
            }
        }
    }
}
