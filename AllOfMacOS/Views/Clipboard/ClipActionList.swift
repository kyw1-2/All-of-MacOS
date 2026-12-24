import AOMCore
import AppKit
import SwiftUI

/// What is known of the clips that a list of actions, or the bar, is about.
/// It is compared in their place, so it keeps nothing of what they hold.
struct ClipSelectionSnapshot: Equatable {
    let clips: [ClipboardLibraryIntent]
    /// Of one: its kind. Of several: nil.
    let kind: ClipboardEntry.Kind?
    /// For the bar: the name of one, how many there are of several.
    let title: String
    let details: [String]
    /// One of them is a secret that isn't shown.
    let isConcealed: Bool
    /// The one is a secret, shown or not.
    let isSecret: Bool
    /// Each is text or a link.
    let areWords: Bool
    let haveFiles: Bool
    /// Text without a picture or a file: can float on the screen as a card.
    let canBeCard: Bool
    /// The words of its picture have been read.
    let hasImageText: Bool
    /// The pinboards and tags that all of them have.
    let boards: Set<UUID>
    let tags: Set<String>
    /// One of them is on a pinboard already.
    let isPinned: Bool
    let hasNote: Bool
    /// Nil when it isn't the same for all, or a day that was set earlier.
    let lifetime: ClipboardStore.Lifetime?

    var count: Int { clips.count }
    var isSingle: Bool { clips.count == 1 }
    var ids: Set<UUID> { Set(clips.map(\.id)) }

    /// `revealed`: the secrets that the shelf shows for now.
    @MainActor
    init?(_ entries: [ClipboardEntry], revealed: Set<UUID> = [], now: Date = Date()) {
        guard let first = entries.first else { return nil }
        let isSingle = entries.count == 1
        clips = entries.map(ClipboardLibraryIntent.init)
        kind = isSingle ? first.kind : nil
        isConcealed = entries.contains { ClipboardSecretDisplay.conceals($0, revealed: revealed) }
        isSecret = isSingle && ClipboardSecretDisplay.isSecret(first)
        areWords = entries.allSatisfy { $0.kind == .text || $0.kind == .link }
        haveFiles = entries.allSatisfy { !$0.fileURLs.isEmpty }
        canBeCard = isSingle && first.text != nil && !first.hasImageRepresentation && first.fileURLs.isEmpty
        hasImageText = isSingle && first.recognizedText?.isEmpty == false
        boards = entries.dropFirst().reduce(first.pinboardIDs) { $0.intersection($1.pinboardIDs) }
        isPinned = entries.contains { !$0.pinboardIDs.isEmpty }
        tags = entries.dropFirst().reduce(Self.keys(first)) { $0.isEmpty ? $0 : $0.intersection(Self.keys($1)) }
        hasNote = entries.contains(where: \.hasNote)
        let shared = ClipboardPanelState.lifetime(of: first)
        lifetime = entries.allSatisfy { ClipboardPanelState.lifetime(of: $0) == shared } ? shared : nil
        if isSingle {
            let name = ClipboardSecretDisplay.title(first).trimmingCharacters(in: .whitespacesAndNewlines)
            title = name.isEmpty ? "Selected item" : String(name.prefix(60))
            details = [Self.leaves(first, now: now), first.kind.displayName].compactMap { $0 }
        } else {
            title = ClipWords.items(entries.count)
            details = ClipboardEntry.Kind.allCases.compactMap { kind in
                let count = entries.reduce(0) { $0 + ($1.kind == kind ? 1 : 0) }
                return count == 0 ? nil : "\(count.formatted()) \(kind.rawValue)\(count == 1 || kind == .text ? "" : "s")"
            }
        }
    }

    private static func keys(_ entry: ClipboardEntry) -> Set<String> { Set(entry.tagList.map(ClipboardTags.key)) }

    /// When it goes by itself, which is worth knowing before it is used.
    private static func leaves(_ entry: ClipboardEntry, now: Date) -> String? {
        if entry.pastesOnce { return "Leaves after one paste" }
        guard let expiry = entry.expiresAt else { return nil }
        let isToday = Calendar.current.isDate(expiry, inSameDayAs: now)
        return "Leaves " + (isToday ? expiry.formatted(date: .omitted, time: .shortened)
                                    : expiry.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))
    }

    /// The clips as they are now, or nil when one of them changed since.
    @MainActor
    func current(_ find: @MainActor (UUID) -> ClipboardEntry?) -> [ClipboardEntry]? {
        let now = clips.compactMap { $0.resolve(find($0.id), matchingBoards: true) }
        return now.count == clips.count ? now : nil
    }
}

/// How the page and the shelf say how many there are and what became of them.
enum ClipWords {
    static func items(_ count: Int) -> String { count == 1 ? "1 item" : "\(count.formatted()) items" }

    static func delete(_ count: Int) -> String { count == 1 ? "Delete Item" : "Delete \(count.formatted()) Items" }

    /// `moved`: with one pinboard for each item, it left the one it was on.
    static func pinned(_ count: Int, to board: String, moved: Bool) -> String {
        (moved ? "Moved " : "Pinned ") + (count == 1 ? "to \(board)" : "\(items(count)) to \(board)")
    }

    /// `deleted`: older than the history limit, with nowhere else to be.
    static func unpinned(_ count: Int, from board: String, deleted: Int) -> String {
        let text = "Unpinned " + (count == 1 ? "from \(board)" : "\(items(count)) from \(board)")
        guard deleted > 0 else { return text }
        if count == 1 { return text + ". It was older than the history limit, so it was deleted" }
        return text + (deleted == 1 ? ". One was older than the history limit, so it was deleted"
                                    : ". \(deleted.formatted()) were older than the history limit, so they were deleted")
    }
}

/// 9.3 (U2): what can be done to clips, said once, as for captures. The bar,
/// the right-click menu, "…", the symbols on a row and a card, the keys and
/// VoiceOver of the Clipboard page and of the ⇧⌘V shelf are made from it.
@MainActor
struct ClipActionList {
    /// How a clip leaves.
    enum Form: Equatable {
        /// With its formatting, and through the recipe that the app it goes to has.
        case full
        case plain
        /// With its formatting and without that recipe.
        case original
        case rewritten(ClipboardRewrite)
    }

    /// Another list the clip is in: a pinboard, or the history.
    struct Place: Equatable {
        let board: UUID?
        let title: String
    }

    /// What takes back what was done. `isDeletion`: the shelf has ⌘Z for it.
    struct Undo {
        var isDeletion = false
        let run: @MainActor () -> Void
    }

    /// What only the page or the shelf can do.
    struct Page {
        /// Into the app the shelf was opened over.
        var paste: (@MainActor ([ClipboardEntry], Form) -> Void)?
        var pasteTitle: String?
        let copy: @MainActor ([ClipboardEntry], Form) -> Void
        /// Shows it large. Nil where it is shown beside the list.
        var look: (@MainActor (ClipboardEntry) -> Void)?
        var lookKey: SwiftUI.KeyboardShortcut?
        var places: [Place] = []
        var show: (@MainActor (ClipboardEntry, Place) -> Void)?
        let edit: @MainActor (ClipboardEntry) -> Void
        let share: @MainActor ([Any]) -> Void
        /// In the browser, or files in the apps they belong to.
        let open: @MainActor (ClipboardEntry) -> Void
        let rename: @MainActor (ClipboardEntry) -> Void
        /// Takes it into a selection of several, or out of it.
        var choose: (@MainActor (ClipboardEntry) -> Void)?
        var removeBackground: (@MainActor (ClipboardEntry) -> Void)?
        /// Shows a secret for now, or hides it again.
        var reveal: (@MainActor (ClipboardEntry, Bool) -> Void)?
        let newPinboard: @MainActor ([ClipboardEntry]) -> Void
        let delete: @MainActor ([ClipboardEntry]) -> Void
        let say: @MainActor (String, AOMTone, Undo?) -> Void
    }

    let store: ClipboardStore
    let clips: ClipSelectionSnapshot
    /// Several are being picked and this is one of them.
    var isPicked = false
    let page: Page
    /// The clips as they are now, or nil when they changed since the list was
    /// made: a menu can stay open over an edit, a search or a deletion.
    let live: @MainActor () -> [ClipboardEntry]?

    /// The two at the end of a row and at the foot of a card.
    static let row: Set<AOMVerb> = [.copy, .pinboards]

    var actions: [AOMBarAction] { AOMBarAction.list { action($0) } }
    func actions(only verbs: Set<AOMVerb>) -> [AOMBarAction] { AOMBarAction.list(only: verbs) { action($0) } }

    private func action(_ verb: AOMVerb) -> AOMBarAction? {
        let isOpen = !clips.isConcealed
        switch verb {
        case .paste:
            return page.paste.map { paste in all(verb, page.pasteTitle, key: .init(.return, modifiers: [])) { paste($0, .full) } }
        case .pastePlain:
            // Of several, what has no words goes as it is.
            guard let paste = page.paste, !clips.isSingle || clips.areWords || clips.canBeCard || clips.haveFiles else { return nil }
            return all(verb, key: .init(.return, modifiers: ClipboardPreferences.shared.plainModifier.eventModifiers)) { paste($0, .plain) }
        case .pasteAs:
            guard let paste = page.paste, !clips.isSingle || clips.areWords && isOpen else { return nil }
            return choices(verb, recipes { paste($0, .rewritten($1)) }
                + [line("Original", id: "original", startsGroup: true, help: "As it is, without the recipe set for this app") { paste($0, .original) }])
        case .copy:
            return all(verb) { page.copy($0, .full) }
        case .copyPlain:
            return clips.areWords ? all(verb) { page.copy($0, .plain) } : nil
        case .addToStack:
            return all(verb) { entries in
                guard !PresetManager.isUIPreview else { return }
                // Not a copy, and no request to collect what is copied later.
                let shelf = ClipboardPanelController.shared
                shelf.state.queueSelection(entries.map(\.id))
                shelf.showStack(startCollecting: false)
            }
        case .edit:
            return isOpen && clips.kind != .image && clips.kind != .file ? one(verb) { page.edit($0) } : nil
        case .annotate:
            return isOpen && clips.kind == .image ? one(verb) { page.edit($0) } : nil
        case .share:
            return isOpen ? all(verb) { page.share($0.flatMap(Self.shared)) } : nil
        case .quickLook:
            return isOpen ? page.look.flatMap { look in one(verb, key: page.lookKey) { look($0) } } : nil
        case .showIn:
            guard clips.isSingle, let show = page.show else { return nil }
            return choices(verb, page.places.map { place in
                line(place.title, id: place.board?.uuidString ?? "history", symbol: place.board == nil ? "clock.arrow.circlepath" : "pin") {
                    if let entry = $0.first { show(entry, place) }
                }
            })
        case .openLink:
            guard isOpen, clips.kind == .link || clips.haveFiles else { return nil }
            return one(verb, clips.kind == .link ? nil : AOMVerb.open.title) { page.open($0) }
        case .showInFinder:
            return isOpen && clips.haveFiles ? all(verb) { entries in
                if !PresetManager.isUIPreview { NSWorkspace.shared.activateFileViewerSelecting(entries.flatMap(\.fileURLs)) }
            } : nil
        case .pinboards:
            return choices(verb, pinboards)
        case .pinAsCard:
            return isOpen && clips.canBeCard ? one(verb) { ReferenceCardController.shared.pin(entry: $0) } : nil
        case .tags:
            return isOpen ? choices(verb, tags) : nil
        case .clearNote:
            guard isOpen, clips.hasNote else { return nil }
            return all(verb) { entries in
                let before = store.clearNotes(entries.map(\.id))
                page.say(before.count == 1 ? "Note cleared" : "\(before.count) notes cleared", .success, Undo { store.restoreNotes(before) })
            }
        case .rename:
            return one(verb) { page.rename($0) }
        case .duplicate:
            return one(verb) { if store.duplicate(entryID: $0.id) != nil { page.say("Duplicated", .success, nil) } }
        case .expire:
            return choices(verb, ClipboardStore.Lifetime.allCases.map { lifetime in
                line(lifetime.title, isOn: clips.lifetime == lifetime) { entries in
                    store.setLifetime(lifetime, entryIDs: entries.map(\.id))
                    page.say(ClipboardPanelState.lifetimeStatus(lifetime, count: entries.count), .success, nil)
                }
            })
        case .showSecret:
            guard clips.isSecret, let reveal = page.reveal else { return nil }
            // Nothing is hidden while Settings don't ask for it.
            guard clips.isConcealed || ClipboardPreferences.shared.concealSecrets else { return nil }
            let shows = clips.isConcealed
            return one(verb, shows ? nil : "Hide Secret") { reveal($0, shows) }
        case .choose:
            return page.choose.flatMap { choose in one(verb, isPicked ? "Deselect" : nil) { choose($0) } }
        case .extractText:
            guard isOpen, clips.kind == .image else { return nil }
            var extract = one(verb, help: clips.hasImageText ? "Copy the words in the picture" : "No words were found in the picture") { entry in
                do {
                    try store.copyRecognizedText(entryID: entry.id)
                    page.say("Image text copied", .success, nil)
                } catch { page.say(error.localizedDescription, .danger, nil) }
            }
            extract?.isEnabled = clips.hasImageText
            return extract
        case .removeBackground:
            guard isOpen, clips.kind == .image, let remove = page.removeBackground else { return nil }
            return one(verb) { remove($0) }
        case .copyAs:
            // The shelf rewrites what it pastes.
            guard isOpen, clips.areWords, page.paste == nil else { return nil }
            return choices(verb, recipes { page.copy($0, .rewritten($1)) })
        case .delete:
            return all(verb, clips.isSingle ? nil : ClipWords.delete(clips.count)) { page.delete($0) }
        default:
            return nil
        }
    }

    // MARK: The short lists

    private var pinboards: [AOMBarAction] {
        let boards = store.boards.map { board in
            let isOn = clips.boards.contains(board.id)
            let moves = !isOn && clips.isPinned && store.settings.onePinboardPerItem
            return line(moves ? "Move to \(board.name)" : board.name, id: board.id.uuidString,
                        image: PasteClipboardPalette.swatch(board.color, selected: false), isOn: isOn) { entries in
                // Another window can have renamed it, or taken it away.
                guard store.boards.contains(where: { $0.id == board.id && $0.name == board.name }) else { return }
                Self.setPinned(!isOn, entries, on: board, in: store, say: page.say)
            }
        }
        return boards + [line("New Pinboard…", id: "new", symbol: "plus", startsGroup: true) { page.newPinboard($0) }]
    }

    /// On the pinboard, or off it. A drag onto its tab comes here too.
    static func setPinned(_ isOn: Bool, _ entries: [ClipboardEntry], on board: ClipboardPinboard, in store: ClipboardStore,
                          say: @MainActor (String, AOMTone, Undo?) -> Void) {
        let ids = Set(entries.map(\.id)), before = Dictionary(entries.map { ($0.id, $0.pinboardIDs) }) { first, _ in first }
        let back = Undo { store.restorePinboards(before) }
        guard isOn else {
            let (deleted, receipt) = store.unpin(entryIDs: ids, boardID: board.id)
            let undo = receipt.map { receipt in Undo(isDeletion: true) { _ = store.undoDeletion(receipt) } }
            return say(ClipWords.unpinned(ids.count, from: board.name, deleted: deleted), .success, undo ?? back)
        }
        let moved = store.settings.onePinboardPerItem && entries.contains { !$0.pinboardIDs.isEmpty }
        guard store.pin(entryIDs: ids, boardID: board.id) > 0 else { return }
        say(ClipWords.pinned(ids.count, to: board.name, moved: moved), .success, back)
    }

    private var tags: [AOMBarAction] {
        let known = store.tagCounts.prefix(Self.tagLimit).map { tag, _ in
            let isOn = clips.tags.contains(ClipboardTags.key(tag))
            return line(tag, id: "tag." + ClipboardTags.key(tag), isOn: isOn) { entries in
                let ids = entries.map(\.id)
                let before = isOn ? store.removeTag(tag, from: ids) : store.addTags([tag], to: ids)
                page.say(isOn ? "Removed the tag \(tag)" : "Tagged \(tag)", .success, Undo { store.restoreTags(before) })
            }
        }
        return known + [line("Add Tags…", id: "add", symbol: "plus", startsGroup: true) { entries in
            let tags = ClipTagsQuestion.ask(for: entries.count)
            guard !tags.isEmpty else { return }
            let before = store.addTags(tags, to: entries.map(\.id))
            page.say("Tagged \(tags.joined(separator: ", "))", .success, Undo { store.restoreTags(before) })
        }]
    }

    /// The ones used most; the rest are found by typing them.
    static let tagLimit = 12

    /// AOM's own, then the person's. One with a mistake in it is listed and
    /// can't be chosen.
    private func recipes(_ use: @escaping @MainActor ([ClipboardEntry], ClipboardRewrite) -> Void) -> [AOMBarAction] {
        let saved = PasteRecipeStore.shared
        let own = saved.recipes.filter(\.isEnabled).enumerated().map { index, recipe in
            let problem = saved.problem(in: recipe)
            var own = line(recipe.name, id: recipe.id.uuidString, startsGroup: index == 0,
                           help: problem.map { "Can't be used: \($0.localizedDescription)" } ?? recipe.note) { use($0, .recipe(recipe)) }
            own.isEnabled = problem == nil
            return own
        }
        return ClipboardRecipe.allCases.map { recipe in line(recipe.title, id: recipe.id, help: recipe.help) { use($0, .builtIn(recipe)) } }
            + own + [AOMBarAction.choice("Edit Recipes…", id: "edit", startsGroup: true) {
                AppDelegate.current?.showMainWindow(on: .clipboard)
                saved.showsStudio = true
            }]
    }

    // MARK: Building blocks

    private func all(_ verb: AOMVerb, _ title: String? = nil, key: SwiftUI.KeyboardShortcut? = nil, help: String? = nil,
                     _ work: @escaping @MainActor ([ClipboardEntry]) -> Void) -> AOMBarAction {
        AOMBarAction(verb, title, key: key, help: help) { [live] in
            if let entries = live() { work(entries) }
        }
    }

    /// What is done to one clip at a time.
    private func one(_ verb: AOMVerb, _ title: String? = nil, key: SwiftUI.KeyboardShortcut? = nil, help: String? = nil,
                     _ work: @escaping @MainActor (ClipboardEntry) -> Void) -> AOMBarAction? {
        guard clips.isSingle else { return nil }
        return all(verb, title, key: key, help: help) { entries in if let entry = entries.first { work(entry) } }
    }

    private func line(_ title: String, id: String? = nil, symbol: String = "", image: NSImage? = nil, isOn: Bool? = nil,
                      startsGroup: Bool = false, help: String? = nil,
                      _ work: @escaping @MainActor ([ClipboardEntry]) -> Void) -> AOMBarAction {
        .choice(title, id: id, symbol: symbol, image: image, isOn: isOn, startsGroup: startsGroup, help: help) { [live] in
            if let entries = live() { work(entries) }
        }
    }

    private func choices(_ verb: AOMVerb, _ lines: [AOMBarAction]) -> AOMBarAction? { AOMBarAction(verb, choices: lines) }

    /// Files as files, a picture as a picture, the rest as words.
    static func shared(_ entry: ClipboardEntry) -> [Any] {
        if !entry.fileURLs.isEmpty { return entry.fileURLs }
        if entry.kind == .image, let image = entry.imageData.flatMap(NSImage.init(data:)) { return [image] }
        if let url = ClipActionList.link(entry) { return [url] }
        return [entry.text ?? entry.title]
    }

    /// The address of a link that a browser opens.
    static func link(_ entry: ClipboardEntry) -> URL? {
        guard entry.kind == .link, let text = entry.text,
              let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return nil }
        return url
    }
}

/// What a clip is edited in: a picture in the annotation editor, a color in
/// the color panel, words in the text window of the page or of the shelf.
@MainActor
enum ClipEditing {
    case picture(CaptureHistoryEntry, ClipboardImageEdit)
    case color(String)
    case words(ClipboardEditorRequest)

    init?(_ entry: ClipboardEntry, in store: ClipboardStore) {
        switch entry.kind {
        case .image:
            guard let data = entry.imageData, !data.isEmpty, let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
            self = .picture(CaptureHistoryEntry(image: image, kind: .area, capturedAt: entry.createdAt, windowTitle: entry.title, fileURL: nil),
                            ClipboardImageEdit(entryID: entry.id, expectedVersion: entry.contentVersion, store: store))
        case .color:
            guard let text = entry.text else { return nil }
            self = .color(text)
        case .text, .link:
            guard let text = entry.text else { return nil }
            self = .words(ClipboardEditorRequest(operation: .editEntry(entry.id), title: "Edit Content", text: text))
        case .file:
            return nil
        }
    }

    /// `words`: shows the text window.
    func open(_ entry: ClipboardEntry, in store: ClipboardStore, words: (ClipboardEditorRequest) -> Void) {
        switch self {
        case .picture(let capture, let edit):
            AnnotationEditorController.shared.open(capture: capture, url: nil, historyEdit: edit)
        case .color(let hex):
            let id = entry.id
            ClipboardColorEditor.shared.show(hex: hex) { [weak store] value in store?.editText(entryID: id, text: value) }
        case .words(let request):
            words(request)
        }
    }
}

/// 8.17 (U02): "receipt, refund" adds two tags. The page and the shelf ask alike.
@MainActor
enum ClipTagsQuestion {
    static func ask(for count: Int) -> [String] {
        let alert = NSAlert()
        alert.messageText = count == 1 ? "Add Tags" : "Add Tags to \(ClipWords.items(count))"
        alert.informativeText = "Separate tags with commas. # is optional."
        let field = NSTextField(string: "")
        field.placeholderString = "receipt, refund"
        field.frame = NSRect(x: 0, y: 0, width: 260, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: "Add")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        guard AOMOverlayActivation.runModal(alert) == .alertFirstButtonReturn else { return [] }
        return ClipboardTags.parse(field.stringValue)
    }
}
