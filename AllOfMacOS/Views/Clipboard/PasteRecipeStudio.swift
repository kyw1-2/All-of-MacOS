import AOMCore
import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct PasteRecipesButton: View {
    @ObservedObject private var store = PasteRecipeStore.shared

    var body: some View {
        Button { store.showsStudio = true } label: { Label("Paste Recipes…", systemImage: "wand.and.stars") }
    }
}

struct PasteRecipePageSheet: ViewModifier {
    @ObservedObject private var store = PasteRecipeStore.shared

    func body(content: Content) -> some View {
        content.aomSheet(isPresented: $store.showsStudio) { PasteRecipeStudio() }
    }
}

/// The Recipes sheet: a recipe's steps top to bottom, a searchable step
/// library, sample text with the original and the result side by side, and
/// the apps that get a recipe by themselves. Nothing is saved until Save.
struct PasteRecipeStudio: View {
    @ObservedObject private var store = PasteRecipeStore.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.undoManager) private var undoManager
    @StateObject private var toast = AOMToastModel()

    enum Pane: String, CaseIterable, Identifiable { case recipes = "Recipes", apps = "Apps"; var id: String { rawValue } }

    @State private var pane: Pane = .recipes
    @State private var selectedID: UUID?
    @State private var draft: PasteRecipe?
    /// Changes that aren't saved yet, by recipe. 9.3.1: they are here again
    /// when their recipe is chosen again, and Close asks about them; choosing
    /// another recipe, New and Close dropped them without a word.
    @State private var unsaved: [UUID: PasteRecipe] = [:]
    @State private var asksToSave = false
    @State private var librarySearch = ""
    @State private var sample = "Hello  “world” — see https://example.com/page?utm_source=news&id=7 [1]\n• first\n• second\n"
    @State private var preview: (output: String?, trace: [PasteRecipeTrace]) = (nil, [])
    @State private var previewTask: Task<Void, Never>?

    private var selected: PasteRecipe? { selectedID.flatMap { id in store.all.first { $0.id == id } } }
    private var isDirty: Bool { draft != nil && draft != selected }
    /// The one on screen and those edited before it, of recipes that still exist.
    private var allUnsaved: [PasteRecipe] {
        var edits = unsaved
        if let draft { edits[draft.id] = isDirty ? draft : nil }
        return store.recipes.compactMap { edits[$0.id] }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x3) {
            HStack {
                Text("Paste Recipes").font(AOMFont.title)
                Spacer()
                AOMSegmented("Show", selection: $pane, fills: true) { ForEach(Pane.allCases) { Text($0.rawValue).tag($0) } }
                    .labelsHidden().frame(width: 200)
            }
            if let error = store.lastError {
                AOMNotice(.warning, "Paste recipes need attention", detail: error) {
                    Button("Show in Finder") { store.showFile() }
                }
            }
            switch pane {
            case .recipes: recipesPane
            case .apps: PasteRecipeAppRules()
            }
            HStack {
                Text("The saved item never changes: a recipe rewrites only what one paste or copy writes.")
                    .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                Spacer()
                Button("Close") { if allUnsaved.isEmpty { dismiss() } else { asksToSave = true } }.keyboardShortcut(.cancelAction)
                if pane == .recipes {
                    Button("Save") { save() }.aomPrimaryButton()
                        .keyboardShortcut(.defaultAction)
                        .disabled(!isDirty || draft?.name.trimmingCharacters(in: .whitespaces).isEmpty != false)
                }
            }
        }
        .padding(AOMSpace.x5)
        .frame(minWidth: 900, minHeight: 620)
        .aomStartsUnfocused()
        .aomToast(toast)
        .confirmationDialog("Save your changes?", isPresented: $asksToSave) {
            Button("Save") {
                for recipe in allUnsaved { keep(recipe) }
                dismiss()
            }
            Button("Don't Save", role: .destructive) { dismiss() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Not saved yet: \(allUnsaved.map { $0.name.aomIsBlank ? "a recipe without a name" : $0.name }.formatted(.list(type: .and))).")
        }
        .onAppear { if selectedID == nil { select(store.all.first?.id) } }
        .onChange(of: draft) { _, _ in recompute() }
        .onChange(of: sample) { _, _ in recompute() }
    }

    // MARK: Recipes

    private var recipesPane: some View {
        HStack(alignment: .top, spacing: AOMSpace.x3) {
            recipeList.frame(width: 220)
            if let binding = Binding($draft) {
                VStack(alignment: .leading, spacing: AOMSpace.x3) {
                    editor(binding)
                    samplePane
                }
            } else {
                AOMEmptyState("No Recipe Selected", systemImage: "wand.and.stars",
                              message: "Choose a recipe, or make one from New.") { Button("New Recipe") { newRecipe() } }
            }
        }
    }

    private var recipeList: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            List(selection: Binding(get: { selectedID }, set: { select($0) })) {
                Section("Built In") {
                    ForEach(PasteRecipe.builtIns) { recipe in
                        Label(recipe.name, systemImage: "lock").tag(Optional(recipe.id))
                    }
                }
                Section("My Recipes") {
                    if store.recipes.isEmpty {
                        Text("None yet").foregroundStyle(AOMColor.textGuide)
                    }
                    ForEach(store.recipes) { recipe in
                        let problem = PasteRecipeEngine.problem(in: recipe)
                        Label(recipe.name, systemImage: problem == nil ? "wand.and.stars" : "exclamationmark.triangle")
                            .tag(Optional(recipe.id))
                            .help(problem?.localizedDescription ?? recipe.note)
                    }
                }
            }
            .aomListWell()
            HStack(spacing: AOMSpace.x2) {
                Button("New") { newRecipe() }
                Button("Duplicate") { duplicate() }.disabled(selected == nil)
                Spacer()
                Button("Delete", role: .destructive) { deleteSelected() }
                    .disabled(selected == nil || selected?.isBuiltIn == true)
            }
            .controlSize(.small)
        }
    }

    private func editor(_ recipe: Binding<PasteRecipe>) -> some View {
        let builtIn = recipe.wrappedValue.isBuiltIn
        return HStack(alignment: .top, spacing: AOMSpace.x3) {
            VStack(alignment: .leading, spacing: AOMSpace.x2) {
                HStack {
                    TextField("Name", text: recipe.name).textFieldStyle(.roundedBorder).disabled(builtIn)
                    Toggle("On", isOn: recipe.isEnabled).toggleStyle(.switch).controlSize(.small).disabled(builtIn)
                }
                TextField("Note (optional)", text: recipe.note).textFieldStyle(.roundedBorder).disabled(builtIn)
                if builtIn {
                    Text("Built-in recipes can't be changed. Duplicate one to add steps to it.")
                        .font(AOMFont.callout).foregroundStyle(AOMColor.textGuide)
                }
                if let problem = PasteRecipeEngine.problem(in: recipe.wrappedValue) {
                    Label("Can't be used yet: \(problem.localizedDescription).", systemImage: "exclamationmark.triangle")
                        .font(AOMFont.callout).foregroundStyle(AOMColor.warningText)
                }
                ScrollView {
                    AOMReorderStack(items: recipe.wrappedValue.steps, spacing: AOMSpace.x1, canMove: { _ in !builtIn }, name: \.title, move: { from, to in
                        recipe.wrappedValue.steps = AOMReorderPlan.moved(recipe.wrappedValue.steps, from: from, to: to)
                    }) { step, index, handle in
                        stepCard(recipe, index: index, step: step, locked: builtIn, handle: handle)
                    }
                }
                .scrollIndicators(.aomQuiet)
            }
            .frame(maxWidth: .infinity)
            if !builtIn { stepLibrary(recipe).frame(width: 230) }
        }
    }

    private func status(for step: PasteRecipeStep) -> PasteRecipeTrace.Status? {
        preview.trace.first { $0.stepID == step.id }?.status
    }

    private func stepCard(_ recipe: Binding<PasteRecipe>, index: Int, step: PasteRecipeStep, locked: Bool, handle: AOMReorderHandle) -> some View {
        let stepBinding = Binding(get: { recipe.wrappedValue.steps.indices.contains(index) ? recipe.wrappedValue.steps[index] : step },
                                  set: { if recipe.wrappedValue.steps.indices.contains(index) { recipe.wrappedValue.steps[index] = $0 } })
        return VStack(alignment: .leading, spacing: AOMSpace.x1) {
            HStack(spacing: AOMSpace.x2) {
                if !locked { handle }
                Text("\(index + 1)").font(AOMFont.caption.monospacedDigit()).foregroundStyle(AOMColor.textGuide)
                Toggle(step.title, isOn: stepBinding.isEnabled).toggleStyle(.checkbox).disabled(locked)
                    .accessibilityLabel("Step \(index + 1), \(step.title)")
                Spacer()
                if let status = status(for: step) { statusLabel(status) }
                if !locked {
                    AOMIconButton("trash", label: "Remove Step") { recipe.wrappedValue.steps.remove(at: index) }
                }
            }
            if step.operation == .findReplace {
                HStack {
                    TextField("Find", text: Binding(get: { stepBinding.wrappedValue.find ?? "" }, set: { stepBinding.wrappedValue.find = $0 }))
                    TextField("Replace with", text: Binding(get: { stepBinding.wrappedValue.replace ?? "" }, set: { stepBinding.wrappedValue.replace = $0 }))
                    Toggle("Pattern", isOn: Binding(get: { stepBinding.wrappedValue.usesPattern == true },
                                                    set: { stepBinding.wrappedValue.usesPattern = $0 }))
                        .toggleStyle(.checkbox)
                        .help("Treat Find as a regular expression; $1 in Replace inserts a group")
                }
                .textFieldStyle(.roundedBorder)
                .disabled(locked)
            }
            if case .failed(let reason)? = status(for: step) {
                Label("This step stopped the recipe: \(reason).", systemImage: "exclamationmark.triangle")
                    .font(AOMFont.callout).foregroundStyle(AOMColor.warningText)
            }
        }
        .padding(AOMSpace.x2)
        .aomCard(padding: 0)
        .aomActionMenu(ring: AOMRadius.card) { locked ? [] : handle.actions(remove: "Remove Step") { recipe.wrappedValue.steps.removeAll { $0.id == step.id } } }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private func statusLabel(_ status: PasteRecipeTrace.Status) -> some View {
        switch status {
        case .changed: Label("Changed", systemImage: "pencil").font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
        case .unchanged: Text("No change").font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
        case .notRun: Text("Not run").font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
        case .off: Text("Off").font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
        case .failed: Label("Stopped", systemImage: "exclamationmark.triangle").font(AOMFont.caption).foregroundStyle(AOMColor.warningText)
        }
    }

    private func stepLibrary(_ recipe: Binding<PasteRecipe>) -> some View {
        let term = librarySearch.trimmingCharacters(in: .whitespaces).lowercased()
        let steps = HangulLayoutConverter.found(term) { term in
            PasteRecipeOperation.library.filter {
                term.isEmpty || $0.title.lowercased().contains(term) || $0.help.lowercased().contains(term) || KoreanWords.have("\($0.title), \($0.korean)", term)
            }
        }
        return VStack(alignment: .leading, spacing: AOMSpace.x2) {
            Text("Add a Step").font(AOMFont.headline)
            TextField("Search steps", text: $librarySearch).aomSearchBox($librarySearch)
            List {
                ForEach(steps) { operation in
                    Button {
                        guard recipe.wrappedValue.steps.count < PasteRecipeEngine.maxSteps else { return }
                        recipe.wrappedValue.steps.append(PasteRecipeStep(operation, usesPattern: operation == .findReplace ? false : nil))
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Label(operation.title, systemImage: operation.symbol)
                            Text(operation.help).font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                        }
                    }
                    .buttonStyle(.plain)
                    .help("Add “\(operation.title)” at the end")
                }
                if steps.isEmpty { AOMEmptyState.noResults(for: librarySearch) { librarySearch = "" } }
            }
            .aomListWell()
            if recipe.wrappedValue.steps.count >= PasteRecipeEngine.maxSteps {
                Text("A recipe has \(PasteRecipeEngine.maxSteps) steps at most.").font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
            }
        }
    }

    private var samplePane: some View {
        let output = preview.output
        let changed = Set(changedLines(original: sample, result: output ?? ""))
        return VStack(alignment: .leading, spacing: AOMSpace.x1) {
            Text("Try with Sample").font(AOMFont.headline)
            HStack(alignment: .top, spacing: AOMSpace.x2) {
                VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                    Text("Original").font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                    TextEditor(text: $sample).font(AOMFont.callout.monospaced()).frame(height: 120).aomListWell()
                        .accessibilityLabel("Sample text")
                }
                VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                    Text("Result").font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                    ScrollView {
                        if let output {
                            LazyVStack(alignment: .leading, spacing: 0) {
                                ForEach(Array(output.components(separatedBy: "\n").enumerated()), id: \.offset) { index, line in
                                    Text(line.isEmpty ? " " : line)
                                        .font(AOMFont.callout.monospaced())
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .background(changed.contains(index) ? AOMColor.accent.opacity(0.14) : .clear)
                                        .accessibilityLabel(changed.contains(index) ? "Changed: \(line)" : line)
                                }
                            }
                            .textSelection(.enabled)
                        } else {
                            Text("No result: a step stopped the recipe, or no step is on.")
                                .font(AOMFont.callout).foregroundStyle(AOMColor.warningText)
                        }
                    }
                    .frame(height: 120).aomListWell()
                }
            }
            Text("Changed lines are shaded and read as “Changed” by VoiceOver.")
                .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
        }
    }

    /// Result lines that differ from the original line at the same place.
    private func changedLines(original: String, result: String) -> [Int] {
        let before = original.components(separatedBy: "\n")
        return result.components(separatedBy: "\n").enumerated().compactMap { index, line in
            before.indices.contains(index) && before[index] == line ? nil : index
        }
    }

    // MARK: Actions

    private func select(_ id: UUID?) {
        if let draft { unsaved[draft.id] = isDirty ? draft : nil }
        show(id)
    }

    private func show(_ id: UUID?) {
        selectedID = id
        draft = id.flatMap { id in unsaved[id] ?? store.all.first { $0.id == id } }
    }

    private func newRecipe() {
        let names = store.all.map(\.name)
        var name = "New Recipe"
        var number = 2
        while names.contains(name) { name = "New Recipe \(number)"; number += 1 }
        let recipe = PasteRecipe(name: name, steps: [PasteRecipeStep(.trimWhitespace)])
        store.upsert(recipe)
        select(recipe.id)
    }

    private func duplicate() {
        guard let source = draft ?? selected else { return }
        let copy = source.duplicate(existingNames: store.all.map(\.name))
        store.upsert(copy)
        select(copy.id)
    }

    private func deleteSelected() {
        guard let recipe = selected, !recipe.isBuiltIn else { return }
        // The recipe goes with the rules of the apps that use it, and both come back.
        let before = store.library
        AOMDelete.now("Delete Recipe", said: "Deleted “\(recipe.name)”", undoManager: undoManager, toast: toast, perform: {
            store.delete(recipe.id)
            unsaved[recipe.id] = nil
            show(store.all.first?.id)
        }, revert: {
            store.restore(recipe, from: before)
            select(recipe.id)
        })
    }

    private func save() {
        guard let recipe = draft, !recipe.isBuiltIn else { return }
        keep(recipe)
        show(recipe.id)
    }

    private func keep(_ recipe: PasteRecipe) {
        var recipe = recipe
        recipe.name = recipe.name.trimmingCharacters(in: .whitespaces)
        // One without a name keeps the one it had.
        if recipe.name.isEmpty, let old = store.recipes.first(where: { $0.id == recipe.id }) { recipe.name = old.name }
        store.upsert(recipe)
        unsaved[recipe.id] = nil
    }

    /// The preview runs off the main thread, once typing rests; a newer edit
    /// ends an older one. 9.2: that one ran on to its end beside the new one.
    private func recompute() {
        previewTask?.cancel()
        guard let recipe = draft else { preview = (nil, []); return }
        let input = sample
        previewTask = Task {
            do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
            let work = Task.detached(priority: .userInitiated) { PasteRecipeEngine.preview(recipe, input: input) }
            let result = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
            guard !Task.isCancelled else { return }
            preview = result
        }
    }
}

/// "When pasting into Terminal, apply Clean Code." One recipe per app.
struct PasteRecipeAppRules: View {
    @ObservedObject private var store = PasteRecipeStore.shared
    @ObservedObject private var clipboard = ClipboardStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            Text("Apply by Itself").font(AOMFont.headline)
            Text("Pasting from the clipboard panel into one of these apps runs its recipe first. Paste Once items always paste as they are, and Paste As › Original skips the recipe once.")
                .font(AOMFont.callout).foregroundStyle(AOMColor.textGuide)
                .fixedSize(horizontal: false, vertical: true)
            if store.library.appRules.isEmpty {
                AOMEmptyState("No Apps Yet", systemImage: "app.badge",
                              message: "Add an app to give it a recipe of its own.") { Button("Add App…") { addApp() } }
            } else {
                List {
                    ForEach(store.library.appRules) { rule in
                        HStack {
                            Text(rule.appName)
                            Spacer()
                            AOMPopUp("Recipe for \(rule.appName)", selection: Binding(
                                get: { rule.recipeID },
                                set: { store.setRule(bundleID: rule.bundleID, appName: rule.appName, recipeID: $0) }), fills: true) {
                                ForEach(store.all) { recipe in
                                    Text(recipe.name).tag(recipe.id)
                                }
                            }
                            .labelsHidden().frame(width: 240)
                            if store.library.autoRecipe(for: rule.bundleID) == nil {
                                Label("Not applied: the recipe is off or can't be used", systemImage: "exclamationmark.triangle")
                                    .labelStyle(.iconOnly).foregroundStyle(AOMColor.warningText)
                                    .help("Not applied: the recipe is off or can't be used")
                            }
                            if clipboard.settings.plainTextAppList.contains(where: { $0.lowercased() == rule.bundleID.lowercased() }) {
                                Text("Also plain text").font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                                    .help("This app is also on the plain-text list: the recipe runs first, and its result is plain text")
                            }
                            AOMIconButton("minus.circle", label: "Remove \(rule.appName)") {
                                store.setRule(bundleID: rule.bundleID, appName: rule.appName, recipeID: nil)
                            }
                        }
                    }
                }
                .aomListWell()
                Button("Add App…") { addApp() }
            }
        }
    }

    private func addApp() {
        let panel = AOMFilePicker.open(types: [.applicationBundle], directory: URL(fileURLWithPath: "/Applications"),
                                       message: "Choose the app that should get a recipe when you paste into it.",
                                       prompt: "Choose")
        guard AOMOverlayActivation.runModal(panel) == .OK, let url = panel.url, let bundle = Bundle(url: url), let id = bundle.bundleIdentifier else { return }
        let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        // 9.3.1: one that is in the list keeps its recipe; it was given the first one.
        guard let first = store.all.first, !store.library.appRules.contains(where: { $0.bundleID == id }) else { return }
        store.setRule(bundleID: id, appName: name, recipeID: first.id)
    }
}
