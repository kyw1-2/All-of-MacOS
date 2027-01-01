import AOMCore
import AppKit
import Combine

/// 8.17 (U01): the person's own paste recipes and the apps that get one by
/// themselves. Recipes hold steps and patterns, never clip content, so the
/// file is plain JSON beside the clipboard history. A file from before 8.17
/// does not exist: the six built-ins are always there.
@MainActor
final class PasteRecipeStore: ObservableObject {
    static let shared = PasteRecipeStore()

    @Published private(set) var library = PasteRecipeLibrary()
    @Published private(set) var lastError: String?
    /// The Recipes sheet on the Clipboard page.
    @Published var showsStudio = false

    private let fileURL: URL?
    /// The file on disk couldn't be read, so nothing is written over it.
    private var isUnread = false

    convenience init() { self.init(fileURL: Self.defaultURL) }

    init(fileURL: URL?) {
        self.fileURL = fileURL
        load()
    }

    static var defaultURL: URL? {
        guard !PresetManager.isRunningTests, !PresetManager.isUIPreview else { return nil }
        return AOMSupportDirectory.folder("Clipboard").appendingPathComponent("paste-recipes-v1.json")
    }

    var recipes: [PasteRecipe] { library.recipes }
    var all: [PasteRecipe] { library.all }

    private var checked: [UUID: (recipe: PasteRecipe, problem: PasteRecipeError?)] = [:]

    var checkedCount: Int { checked.count }

    /// What keeps a recipe from being used, worked out once for as long as it
    /// stays as it is: its patterns were compiled for every clip's menu.
    func problem(in recipe: PasteRecipe) -> PasteRecipeError? {
        if let known = checked[recipe.id], known.recipe == recipe { return known.problem }
        let problem = PasteRecipeEngine.problem(in: recipe)
        checked[recipe.id] = (recipe, problem)
        return problem
    }

    func load() {
        guard let fileURL, FileManager.default.fileExists(atPath: fileURL.path) else { return }
        do {
            library = try JSONDecoder().decode(PasteRecipeLibrary.self, from: Data(contentsOf: fileURL))
            checked = [:]
        } catch {
            // A damaged file is kept for the person to look at, never overwritten silently.
            isUnread = true
            lastError = "Paste recipes couldn't be read, so they weren't loaded. The file was left as it is."
        }
    }

    /// 9.3.1: after one save that failed, or a file that couldn't be read, no
    /// change was written for the rest of the run, and nothing said so. The
    /// next change is written now; an unreadable file gets a name of its own
    /// first, as with runbooks.
    private func save() {
        guard let fileURL else { return }
        if isUnread {
            guard !FileManager.default.fileExists(atPath: fileURL.path) || AOMAtomicFileStore.quarantine(fileURL) != nil else {
                lastError = "Paste recipes couldn't be saved: the file that can't be read is in the way."
                return
            }
            isUnread = false
        }
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(library).write(to: fileURL, options: .atomic)
            if lastError != nil { lastError = nil }
        } catch {
            lastError = "Paste recipes couldn't be saved: \(error.localizedDescription)"
        }
    }

    /// Saves a new or edited recipe (built-ins can't be changed; they are duplicated first).
    func upsert(_ recipe: PasteRecipe) {
        guard !recipe.isBuiltIn else { return }
        checked[recipe.id] = nil
        if let index = library.recipes.firstIndex(where: { $0.id == recipe.id }) { library.recipes[index] = recipe }
        else { library.recipes.append(recipe) }
        save()
    }

    func delete(_ id: UUID) {
        checked[id] = nil
        library.deleteRecipe(id)
        save()
    }

    /// 9.3 (U5): Undo of `delete`, for this recipe alone: what else has changed
    /// since stays.
    func restore(_ recipe: PasteRecipe, from before: PasteRecipeLibrary) {
        library.restoreRecipe(recipe, from: before)
        save()
    }

    func setRule(bundleID: String, appName: String, recipeID: UUID?) {
        library.setRule(bundleID: bundleID, appName: appName, recipeID: recipeID)
        save()
    }

    /// The file, or the folder it would be in.
    func showFile() {
        guard let fileURL else { return }
        if FileManager.default.fileExists(atPath: fileURL.path) { NSWorkspace.shared.activateFileViewerSelecting([fileURL]) }
        else { NSWorkspace.shared.open(fileURL.deletingLastPathComponent()) }
    }

    /// For tests and previews.
    func replaceLibrary(_ library: PasteRecipeLibrary) {
        checked = [:]
        self.library = library
        save()
    }

    /// The recipe the panel applies by itself when pasting into `bundleID`.
    /// Never for an image, a file or a Paste Once item: those paste as they are.
    func autoRewrite(for bundleID: String?, entries: [ClipboardEntry]) -> ClipboardRewrite? {
        guard let recipe = library.autoRecipe(for: bundleID), !entries.isEmpty,
              entries.allSatisfy({ ($0.kind == .text || $0.kind == .link) && $0.text != nil && $0.fileURLs.isEmpty && !$0.pastesOnce })
        else { return nil }
        return .recipe(recipe)
    }
}
