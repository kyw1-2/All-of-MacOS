import AOMCore
import AppKit
import SwiftUI

/// The command palette, after Raycast's root search and Action Panel: one
/// field that is focused on open, ↑↓ (or ⌃N ⌃P) to move, ↩ for the primary
/// action, ⌘↩ for the first secondary, ⇧↩ for the second, ⌘K (or Actions)
/// for every action of the row,
/// Esc to back out one level. With an empty query results are grouped by
/// kind; while searching they are one ranked list with the calculator and a
/// matched quicklink pinned on top and web and file searches as fallbacks
/// at the bottom. Shortcut hints are the user's real bindings.
///
/// 3.4 sources: the calculator (AOMCalculator), quicklinks ("g cats"), the
/// menus of the app that was in front before the palette opened, Chrome and
/// Safari bookmarks, Copy Link to Current Item, recent files and the latest
/// download and screenshot. They load when the palette opens and stop when
/// it closes.
struct QuickCommandPalette: View {
    @Binding var isPresented: Bool
    /// 6.5: in AOM's window (previews) or the launcher panel (everywhere else).
    var host: Host = .window
    /// 6.11: the screen to open on (nil: the root search).
    var initialRoute: PaletteRoute? = nil
    /// 7.2: a launcher hotkey's row to run as soon as the rows are built.
    var runItem: PaletteHotkey? = nil
    /// 7.31 (7.24 §3): text the launcher opens with — the menu bar panel's
    /// "Search “q” in the launcher" row hands its query over.
    var initialQuery: String? = nil
    @EnvironmentObject var appState: AppState
    /// The stores its rows come from. None is observed here (survey 11-1):
    /// `PaletteRowWatcher` follows them all, puts what changed together in one
    /// redraw and rests while the launcher is hidden. Observed as well, each
    /// change drew the launcher twice, for 90 seconds after it had closed.
    @StateObject var models = PaletteModels()
    var session: PaletteSession { models.session }
    var recentFiles: PaletteRecentFiles { models.recentFiles }
    var screens: PaletteRouteModels { models.screens }
    var data: PaletteLauncherData { models.data }
    var clipboardStore: ClipboardStore { .shared }
    var captureHistory: CaptureHistory { .shared }
    var quicklinks: PaletteQuicklinkStore { .shared }
    var aliasStore: LauncherAliasStore { .shared }
    var quickKeys: LauncherQuickKeyStore { .shared }
    var brew: HomebrewModel { .shared }
    var vpn: VPNModel { .shared }
    var hotkeys: PaletteHotkeyStore { .shared }
    var schedule: PaletteSchedule { .shared }
    var contacts: PaletteContacts { .shared }
    @Environment(\.openSettings) var openSettings
    /// Resolve the user's selected theme once for each active surface.
    @ObservedObject var launcherLook = AOMLauncherAppearance.shared
    var launcherSelection: Color { launcherLook.shown.selection }

    @State var query = ""
    @State var searchScope: SearchScope = .all
    @State var selectedID: String?
    @State var actionTarget: ActionTarget?
    @State var sendingClip: LauncherClipboardSend?
    var showsActions: Bool { actionTarget != nil }
    @State var rootPreviewVisible = false
    @State var actionIndex = 0
    @State var actionQuery = ""
    @FocusState var isActionSearchFocused: Bool
    @FocusState var isAliasFieldFocused: Bool
    @State var inlineActionEditor: InlineActionEditor?
    @State var holdsInlineCapture = false
    /// 9.0-f: compact mode (on by default) and whether ↓ opened it early.
    @AppStorage(AOMLauncherCompact.key) var compactLauncher = true
    @State var compactOpened = false
    @ObservedObject var launcherFavorites = LauncherFavorites.shared
    @State var editingQuicklinks = false
    @State var editingLinkRouter = false
    /// Bumped when a suggestion is forgotten, so the list redraws.
    @State var refreshToken = 0
    /// Bumped when a source of rows changes (clipboard, captures, menus,
    /// files, Keep Awake, the preset): the cached results are rebuilt.
    @State var generation = 0
    /// Bumped as well when the rows kept from letter to letter are among them.
    @State var fixedGeneration = 0
    @State var appeared = false
    @StateObject var resultsCache = PaletteResultsCache()
    @FocusState var isFieldFocused: Bool
    /// 6.7: the screens pushed over the root search, the question one of
    /// them asks, and what they load.
    @State var navigation = PaletteNavigation()
    @State var confirmation: PaletteConfirmation?
    /// The selected row to give back once a popped screen's query is restored.
    @State var pendingSelection: String?
    /// 7.12 (Codex 30-app spec): saved file searches and free times.
    @ObservedObject var savedSearches = PaletteSavedSearches.shared
    @ObservedObject var availability = PaletteAvailability.shared
    /// 7.2 (report 05 §3-E): Clipboard History's kind filter (⇥ cycles it).
    @State var clipboardFilter: ClipboardEntry.Kind?
    /// ⌥ held for a moment: the first nine rows show ⌥1…⌥9 (9.0-f: ⌘0–⌘5 pick a scope).
    @State var showsQuickRunHints = false
    @State var commandDownTicket = 0
    /// 7.0: the conversation is drawn by its own views; the palette redraws
    /// only when its rows change (a question, an answer, a model), not per token.
    var ai: PaletteAIChat { PaletteAIChat.shared }
    @State var aiSignature = ""

    enum Host: Equatable { case window, launcher }

    struct PaletteAction {
        /// 6.7: what the launcher does around the action. `.close` (the
        /// default) hides the panel first; `.stay` runs it in place (a
        /// quicklink that waits for its search, a quit that keeps the list);
        /// `.push` opens one of the launcher's screens.
        enum Effect: Equatable {
            case close, stay, push(PaletteRoute)
            // A move means a specific neighbor, not whichever row takes
            // its place between opening Actions and pressing Return.
            case editFavorite(LauncherFavorites.Edit, revision: UInt)
        }

        let title: String
        var symbol: String? = nil
        var effect: Effect = .close
        /// Drawn in red (Force Quit, Move to Trash, Empty Trash).
        var isDestructive = false
        var panelGroup: LauncherActionPanel.Group? = nil
        var inlineEditor: LauncherActionPanel.Editor? = nil
        /// Explicitly opt in at the copy/reveal implementation. Titles, symbols
        /// and a lack of destructive styling are not permission to promote it.
        enum QuickRole: String { case copy, reveal }
        var quickRole: QuickRole? = nil
        /// Set only at trusted navigation sites; no inference from a title,
        /// row ID or the absence of destructive styling.
        var opensOnHangulCommit = false
        /// False for one that only opens an editor or puts the cursor back:
        /// the footer said "Edit Quicklinks: done" before anything was (9.3.1).
        var saysDone = true
        let run: () -> Void
    }

    /// Where a row goes while searching.
    enum Placement: Equatable {
        /// Ranked with the rest by how well its title matches.
        case ranked
        /// Always first: the calculator's answer, a matched quicklink.
        case pinned
        /// Always last: search the web or the disk for the text.
        case fallback
    }

    /// A row ID is not an authorization to act on its successor. The larger
    /// cases are boxed only on library rows, never on every search result.
    enum SourceIntent: Equatable {
        case latest(PaletteLatestFile)
        indirect case clipboard(ClipboardLibraryIntent, shareable: Bool = false)
        indirect case sending(LauncherClipboardSend)
        indirect case capture(CaptureReadingKey)
    }

    struct PaletteItem: Identifiable {
        let id: String
        let title: String
        let subtitle: String
        /// Only AOM's own catalog copy can end in an alternate search name.
        /// User content (clips, files, accounts, etc.) is never parsed as copy.
        var usesCatalogCaption = false

        /// Keep the complete subtitle in the search index. Don't append the
        /// Korean alias to every English result, but keep it when typing Korean.
        func visibleSubtitle(for query: String) -> String {
            guard usesCatalogCaption,
                  let divider = subtitle.range(of: " · ", options: .backwards),
                  divider.lowerBound != subtitle.startIndex else { return subtitle }
            let hangul: (Unicode.Scalar) -> Bool = { TextSelectionClassifier.isHangul($0.value) }
            guard subtitle[divider.upperBound...].unicodeScalars.contains(where: hangul),
                  !query.unicodeScalars.contains(where: hangul) else { return subtitle }
            return String(subtitle[..<divider.lowerBound])
        }

        let icon: String
        let section: Section
        /// Listed under Suggestions (an empty palette's most used rows),
        /// keeping its own section's colour.
        var isSuggestion = false
        var shortcut: String?
        let primary: PaletteAction
        /// ⌘↩ runs the first, ⇧↩ the second; all of them are in the Actions panel (⌘K).
        private(set) var secondaries: [PaletteAction]
        var keywords: String = "" { didSet { searchText = SearchText() } }
        var placement: Placement = .ranked
        /// Short trailing text: a folder, a time, a profile.
        var accessory: String?
        /// The one its list uses now: a check mark before `accessory`.
        private(set) var isChosen = false

        /// Marks the row in `word` when it is the chosen one. 9.2 (re-review
        /// 07-32): the check mark went by the word itself, so a folder named
        /// "Current" would have had it too.
        func chosen(_ on: Bool, as word: String = "Current") -> Self {
            guard on else { return self }
            var copy = self
            copy.accessory = word
            copy.isChosen = true
            return copy
        }
        /// An app or file icon instead of the symbol. 9.2: one that is macOS's
        /// for `iconPath` is fetched when the row is drawn. A list of 500
        /// processes or all installed apps fetched every icon before its first
        /// row showed, and again with each letter from a cache.
        var image: NSImage? { ownImage ?? iconPath.map(AOMIconCache.file) }
        private var ownImage: NSImage?
        /// The app or file whose icon the row shows.
        var iconPath: String?
        var sourceIntent: SourceIntent?
        var latestFile: PaletteLatestFile? {
            guard case .latest(let file)? = sourceIntent else { return nil }
            return file
        }
        var actionSubject: String { latestFile != nil && !subtitle.isEmpty ? subtitle : title }
        /// Shown but unavailable (a disabled menu item).
        var isDimmed = false
        /// 5.0: a destination's own mark (pages, Settings categories).
        var identity: AOMIdentity?
        /// 6.7: the header a launcher screen groups its rows under.
        var group: String?
        /// 6.7: names typed for this row ("killapps", "앱 삭제"); an exact
        /// alias ranks with a title prefix.
        var aliases: [String] = [] { didSet { searchText = SearchText() } }
        var userAlias: String?
        /// The row's words as a search compares them, shared by its copies.
        private var searchText = SearchText()
        fileprivate var folded: FoldedText { searchText.folded(self) }
        /// 9.0-f: the Quick Key that put this row first, shown as a keycap.
        var quickKey: String?
        /// 6.7: a checklist row (the uninstall review): ticked or not.
        var checked: Bool?
        /// 7.2: an emoji drawn as the row's badge.
        var glyph: String?
        /// 8.15 (E17): the file Quick Look shows for this row (⌘Y, Space).
        var previewURL: URL?
        /// Text for non-library rows only. A clip hands off its identity
        /// instead of putting the payload in the cached action or route.
        var sendText: String?
        var canSend: Bool {
            if case .clipboard(_, let shareable)? = sourceIntent { return shareable }
            return sendText?.isEmpty == false
        }
        /// 7.2: the row can get a launcher hotkey of its own (⌘K › Set Hotkey…).
        var hotkeyable = false

        /// Opens a launcher screen rather than running something.
        var pushes: Bool {
            if case .push = primary.effect { return true }
            return false
        }

        /// The palette stays a launcher, not a context menu. App rows keep
        /// their whole fixed list (6.5: Hide, Quit, Force Quit, Uninstall).
        static let secondaryLimit = 3

        init(id: String, title: String, subtitle: String, icon: String, section: Section,
             shortcut: String? = nil, primary: PaletteAction, secondaries: [PaletteAction] = [],
             placement: Placement = .ranked, accessory: String? = nil, image: NSImage? = nil, iconPath: String? = nil,
             isDimmed: Bool = false, secondaryLimit: Int = PaletteItem.secondaryLimit) {
            self.id = id
            self.title = title
            self.subtitle = subtitle
            self.icon = icon
            self.section = section
            self.shortcut = shortcut
            self.primary = primary
            self.secondaries = Array(secondaries.prefix(secondaryLimit))
            self.placement = placement
            // 7.18 (D32): a dimmed row says why on the row itself, not only
            // in the footer once it is selected.
            self.accessory = accessory
            ownImage = image
            self.iconPath = iconPath
            self.isDimmed = isDimmed
            if isDimmed, accessory == nil { self.accessory = disabledLabel }
        }

        /// A new key binding must never turn a saved-search deletion or a
        /// bulk clear into a one-keystroke shortcut.
        var shiftReturnAction: PaletteAction? {
            guard secondaries.indices.contains(1), !secondaries[1].isDestructive else { return nil }
            return secondaries[1]
        }

        /// 9.3.1: a row that is being read or asks for something typed says so;
        /// "Comparing…" and "Type a keyword above" were called unavailable.
        var disabledLabel: String {
            if id.hasPrefix("kill.") || id.hasPrefix("proc.") { return "Protected" }
            return ["Wait", "Waiting"].contains(primary.title) ? "Waiting" : "Unavailable"
        }

        /// The primary action first, then the secondaries.
        var actions: [PaletteAction] { [primary] + secondaries }
    }

    /// Text in lower case, composed, as UTF-8.
    fileprivate static func folded(_ text: String) -> [UInt8] {
        Array(text.precomposedStringWithCanonicalMapping.lowercased().utf8)
    }

    fileprivate struct FoldedText {
        let title: [UInt8]
        let subtitle: [UInt8]
        let keywords: [UInt8]
        let aliases: [[UInt8]]
    }

    /// Folded at the first search that looks at the row, then kept with it
    /// (9.2, re-review 07-5): each letter typed lowercased the title, subtitle
    /// and keywords of some 500 rows again.
    private final class SearchText {
        private var kept: FoldedText?

        func folded(_ item: PaletteItem) -> FoldedText {
            if let kept { return kept }
            let text = FoldedText(title: QuickCommandPalette.folded(item.title), subtitle: QuickCommandPalette.folded(item.subtitle),
                                  keywords: QuickCommandPalette.folded(item.keywords),
                                  aliases: item.aliases.map(QuickCommandPalette.folded))
            kept = text
            return text
        }
    }

    enum Section: String, CaseIterable {
        /// 7.2: the empty launcher's earlier searches (report 05 §3-D).
        case recent = "Recent searches"
        /// 7.2: the next events today, once Calendar access was given.
        case events = "Up next"
        case calculator = "Calculator"
        case emoji = "Emoji"
        case quicklinks = "Quicklinks"
        case commands = "Commands"
        case automations = "Automations"
        case clipboard = "Clipboard"
        case captures = "Recent captures"
        case recentFiles = "Recent files"
        case navigation = "Go to"
        // Listed only while searching, like Raycast's root search.
        case applications = "Applications"
        case menuItems = "Menu items"
        case snippets = "Snippets"
        case scripts = "Script commands"
        case contacts = "Contacts"
        case bookmarks = "Bookmarks"
        case files = "Files"
        case fallback = "Search with"

        /// 7.36 (Web Interface Guidelines: title-style headings, as System
        /// Settings sets its groups): the header as shown. The raw value stays
        /// the word a search matches.
        var title: String {
            switch self {
            case .recent: return "Recent Searches"
            case .events: return "Up Next"
            case .captures: return "Recent Captures"
            case .recentFiles: return "Recent Files"
            case .navigation: return "Go To"
            case .menuItems: return "Menu Items"
            case .scripts: return "Script Commands"
            case .fallback: return "Search With"
            default: return rawValue
            }
        }

        /// 7.36 (§15): the empty launcher leads with what was used lately —
        /// searches, the event about to start, clips, captures and files —
        /// then the commands.
        static let emptyOrder: [Section] = {
            let lead: [Section] = [.recent, .events, .clipboard, .captures, .recentFiles]
            return lead + allCases.filter { !lead.contains($0) }
        }()
    }

    /// Pure search and keyboard decisions, split from the view so they are
    /// testable without a window: with an empty (or blank) query the ranked
    /// rows are grouped by section in declaration order; otherwise pinned
    /// rows come first, then one ranked list — title prefix, then title,
    /// then subtitle, then section name, then a fuzzy title match — stable
    /// within a rank, then the fallbacks.
    enum PaletteSearch {
        enum EscapeOutcome: Equatable {
            /// The query has content: clear it and keep the palette open.
            case clearQuery
            /// The query is empty: dismiss the palette.
            case close
            /// 6.7: on a launcher screen, back to the one below (its search
            /// and selection come back), whatever is typed here.
            case pop
        }

        static func trimmedQuery(_ query: String) -> String {
            query.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        /// Esc backs out one level: clear the query first, then close.
        static func escapeOutcome(query: String) -> EscapeOutcome {
            escapeOutcome(query: query, depth: 0)
        }

        /// Esc on a pushed screen pops it (Raycast); at the root it clears
        /// the query, then closes.
        static func escapeOutcome(query: String, depth: Int) -> EscapeOutcome {
            if depth > 0 { return .pop }
            return trimmedQuery(query).isEmpty ? .close : .clearQuery
        }

        /// Lower rank sorts first; nil means the item does not match.
        static func rank(of item: PaletteItem, matching query: String, matchingSection: Bool = true) -> Int? {
            Matcher(query).match(item, matchingSection: matchingSection)?.rank
        }

        /// Normalize the query once, including Korean initial consonants.
        /// Keep the fuzzy score for the tie-breaker instead of scoring twice.
        struct Matcher {
            let needle: [UInt8]
            let allowAliasPrefix: Bool
            let aliasNeedle: String
            let fuzzy: PaletteFuzzy.Query?
            let words: [[UInt8]]
            let sections: Set<Section>

            init(_ text: String) {
                let folded = QuickCommandPalette.folded(text)
                needle = folded
                allowAliasPrefix = text.lowercased().count >= 3
                aliasNeedle = LauncherAliasStore.canonical(text)
                fuzzy = PaletteFuzzy.Query(text)
                words = text.split(whereSeparator: \.isWhitespace).map { QuickCommandPalette.folded(String($0)) }
                sections = Set(Section.allCases.filter { Self.contains(QuickCommandPalette.folded($0.rawValue), folded) })
            }

            private static func contains(_ text: [UInt8], _ part: [UInt8]) -> Bool {
                guard !part.isEmpty, part.count <= text.count else { return part.isEmpty }
                return text.withUnsafeBytes { text in
                    part.withUnsafeBytes { part in memmem(text.baseAddress!, text.count, part.baseAddress!, part.count) != nil }
                }
            }

            func match(_ item: PaletteItem, matchingSection: Bool) -> (rank: Int, closeness: Int)? {
                if item.userAlias == aliasNeedle, !item.isDimmed { return (-1, 0) }
                let text = item.folded
                if text.title.starts(with: needle) { return (0, 0) }
                var aliasPrefix = false
                for alias in text.aliases {
                    if alias == needle { return (0, 0) }
                    if allowAliasPrefix && alias.starts(with: needle) { aliasPrefix = true }
                }
                if aliasPrefix { return (2, 0) }
                if Self.contains(text.title, needle) { return (1, 0) }
                if Self.contains(text.subtitle, needle) { return (2, 0) }
                if !text.keywords.isEmpty, words.allSatisfy({ word in
                    Self.contains(text.title, word) || Self.contains(text.subtitle, word) || Self.contains(text.keywords, word)
                }) { return (2, 0) }
                if matchingSection, sections.contains(item.section) { return (3, 0) }
                guard let fuzzy else { return nil }
                // 9.16: an app by the consonants of its Korean name ("ㄱㅅㄱ").
                let names = item.section == .applications ? [item.title] + item.aliases : [item.title]
                guard let score = names.compactMap({ PaletteFuzzy.score(fuzzy, text: $0) }).max(),
                      score >= PaletteFuzzy.subsequenceFloor + 40 else { return nil }
                return (4, -score)
            }
        }

        /// `knowledge`: what ⌘K learnt from use. With an empty query up to
        /// five most-used rows move into Suggestions; while searching the
        /// row picked for this exact query comes first (Alfred), and rows of
        /// the same match quality order by use (Raycast).
        static func results(for items: [PaletteItem], query: String,
                            knowledge: PaletteKnowledge = PaletteKnowledge(), now: Date = Date()) -> [PaletteItem] {
            let trimmed = trimmedQuery(query)
            // Keep the rows (including action closures) in one array. Only
            // offsets and small sort keys move until the final order is known.
            guard !trimmed.isEmpty else {
                let ranked = items.indices.filter { items[$0].placement == .ranked }
                let suggested = knowledge.suggestions(among: ranked.map { items[$0].id }, limit: 5, now: now)
                var result: [PaletteItem] = []
                result.reserveCapacity(ranked.count)
                for id in suggested {
                    guard let i = ranked.first(where: { items[$0].id == id }) else { continue }
                    var row = items[i]
                    row.isSuggestion = true
                    result.append(row)
                }
                var sections: [Section: [Int]] = [:]
                for i in ranked where !suggested.contains(items[i].id) {
                    sections[items[i].section, default: []].append(i)
                }
                for section in Section.emptyOrder {
                    for i in sections[section] ?? [] { result.append(items[i]) }
                }
                return result
            }

            let matcher = Matcher(trimmed)
            var pinned: [Int] = [], fallback: [Int] = []
            for i in items.indices {
                switch items[i].placement {
                case .pinned: pinned.append(i)
                case .fallback: fallback.append(i)
                case .ranked: break
                }
            }
            func matched(_ matcher: Matcher) -> [(rank: Int, closeness: Int, use: Double, index: Int)] {
                items.indices.compactMap { i in
                    guard items[i].placement == .ranked, let match = matcher.match(items[i], matchingSection: true) else { return nil }
                    return (match.rank, match.closeness, -knowledge.decayedScore(items[i].id, now: now), i)
                }
            }
            var hits = matched(matcher)
            // 9.16: nothing at all, so perhaps typed with the other input source on.
            // An answer above the list ("5 usd in krw") was typed as meant.
            if hits.isEmpty, pinned.isEmpty, let other = HangulLayoutConverter.otherLayout(trimmed) { hits = matched(Matcher(other)) }
            hits.sort { $0 < $1 }
            if let first = hits.first, items[first.index].userAlias != matcher.aliasNeedle,
               let pick = knowledge.pick(for: trimmed), let i = hits.firstIndex(where: { items[$0.index].id == pick }), i > 0 {
                hits.insert(hits.remove(at: i), at: 0)
            }
            var result: [PaletteItem] = []
            result.reserveCapacity(pinned.count + hits.count + fallback.count)
            for i in pinned { result.append(items[i]) }
            for hit in hits { result.append(items[hit.index]) }
            for i in fallback { result.append(items[i]) }
            return result
        }

        /// Even a group's nonmatching first row establishes its position.
        static func filtered(_ items: [PaletteItem], query: String) -> [PaletteItem] {
            let trimmed = trimmedQuery(query)
            guard !trimmed.isEmpty else { return items }
            return HangulLayoutConverter.found(trimmed) { filtered(items, by: Matcher($0)) }
        }

        private static func filtered(_ items: [PaletteItem], by matcher: Matcher) -> [PaletteItem] {
            var groups: [String: Int] = [:]
            var hits: [(group: Int, rank: Int, index: Int)] = []
            for i in items.indices {
                let group = items[i].group ?? ""
                let position: Int
                if let known = groups[group] { position = known }
                else { position = groups.count; groups[group] = position }
                if let level = matcher.match(items[i], matchingSection: false)?.rank {
                    hits.append((position, level, i))
                }
            }
            hits.sort { $0 < $1 }
            return hits.map { items[$0.index] }
        }
    }
}
