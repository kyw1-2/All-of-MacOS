import AOMCore
import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// 9.3 (U7): the apps to choose from: those that are open, then those that are
/// installed. Nobody has to know a bundle identifier.
enum AOMAppCatalog {
    struct Choice: Identifiable, Equatable {
        let bundleID: String
        let name: String
        var path: String?
        var isOpen = false
        /// Its Korean names, to be found by.
        var others: [String] = []
        var id: String { bundleID }
    }

    /// Open ones first, each group by name; an app that is both is listed once.
    static func merged(open: [Choice], installed: [Choice], without excluded: Set<String> = []) -> [Choice] {
        var seen = Set(excluded.map { $0.lowercased() })
        return [open, installed].flatMap { group in
            group.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                .filter { seen.insert($0.bundleID.lowercased()).inserted }
        }
    }

    /// Those whose name holds every word that was typed.
    static func matching(_ choices: [Choice], _ query: String) -> [Choice] {
        guard !query.aomIsBlank else { return choices }
        return HangulLayoutConverter.found(query) { query in
            let words = query.split(separator: " ")
            return choices.filter { choice in
                words.allSatisfy { word in choice.name.localizedStandardContains(word) || choice.others.contains { $0.localizedStandardContains(word) } }
            }
        }
    }

    @MainActor
    static func open() -> [Choice] {
        let own = Bundle.main.bundleIdentifier
        return NSWorkspace.shared.runningApplications.compactMap { app in
            guard app.activationPolicy == .regular, !app.isTerminated, let id = app.bundleIdentifier, id != own else { return nil }
            let name = app.localizedName ?? AOMAppDisplayName.name(id)
            return Choice(bundleID: id, name: name, path: app.bundleURL?.path, isOpen: true, others: PaletteApplications.others(named: name))
        }
    }

    /// The launcher's list; nil until it was read for the first time.
    static func installed() -> [Choice]? {
        PaletteApplications.current().map { list in
            list.apps.compactMap { app in
                guard let id = list.bundleIDs[app.url.path], id != Bundle.main.bundleIdentifier else { return nil }
                return Choice(bundleID: id, name: app.name, path: app.url.path, others: app.others)
            }
        }
    }

    /// The row for no app: no app has an empty identifier.
    static let noApp = ""

    /// Pure: the row Return takes, and it is marked: the one the arrows went
    /// to, else the best match of what was typed. 9.3.1: Return in an empty
    /// search took the first open app, which nothing on the list said.
    static func marked(_ cursor: String?, in rows: [String], query: String) -> String? {
        if let cursor, rows.contains(cursor) { return cursor }
        return query.aomIsBlank ? nil : rows.first
    }

    /// Pure: the row an arrow goes to from the marked one; it stays at the ends.
    static func next(_ marked: String?, in rows: [String], by step: Int) -> String? {
        guard let marked, let at = rows.firstIndex(of: marked) else { return step > 0 ? rows.first : rows.last }
        return rows.indices.contains(at + step) ? rows[at + step] : marked
    }

    /// What was dropped, or chosen in Finder.
    static func bundleIDs(_ urls: [URL]) -> [String] {
        urls.filter { $0.pathExtension == "app" }.compactMap { Bundle(url: $0)?.bundleIdentifier }
    }

    /// False for an app that was taken off this Mac since it was chosen. What is
    /// only a name, from before 9.3, can't be told.
    static func isMissing(_ value: String) -> Bool {
        value.contains(".") && NSWorkspace.shared.urlForApplication(withBundleIdentifier: value) == nil
    }
}

/// The list in its popover: search, the open apps, the installed ones, and
/// Finder for one that is somewhere else.
struct AOMAppPicker: View {
    /// Not offered: chosen already.
    var excluded: Set<String> = []
    /// "App in Front": what no app means here.
    var none: String?
    var picksSeveral = false
    /// Nil is `none`.
    let choose: ([String]?) -> Void
    @State private var query = ""
    @State private var choices: [AOMAppCatalog.Choice] = []
    @State private var cursor: String?
    @FocusState private var searches: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let shown = AOMAppCatalog.matching(choices, query)
        let rows: [String] = (none != nil && query.aomIsBlank ? [AOMAppCatalog.noApp] : []) + shown.map(\.id)
        let marked = AOMAppCatalog.marked(cursor, in: rows, query: query)
        VStack(spacing: 0) {
            TextField("Search Apps", text: $query)
                .textFieldStyle(.roundedBorder)
                .focused($searches)
                .onSubmit { if let marked { take(marked) } }
                .onKeyPress(keys: [.upArrow, .downArrow]) { press in
                    cursor = AOMAppCatalog.next(marked, in: rows, by: press.key == .downArrow ? 1 : -1)
                    return .handled
                }
                .padding(AOMSpace.x3)
            AOMDivider()
            if shown.isEmpty, !query.aomIsBlank {
                AOMEmptyState.noResults(for: query) { query = "" }
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            if let none, query.aomIsBlank {
                                AOMAppPickerRow(name: none, path: nil, isCurrent: marked == AOMAppCatalog.noApp) { take(AOMAppCatalog.noApp) }
                                    .id(AOMAppCatalog.noApp)
                            }
                            group("Open", shown.filter(\.isOpen), marked)
                            group("Installed", shown.filter { !$0.isOpen }, marked)
                        }
                        .padding(AOMSpace.x2)
                    }
                    .scrollIndicators(.aomQuiet)
                    .onChange(of: cursor) { _, id in if let id { proxy.scrollTo(id) } }
                }
            }
            AOMDivider()
            HStack {
                Button("Choose in Finder…") { browse() }
                Spacer(minLength: 0)
                if picksSeveral { Text("Or drop apps here").aomText(AOMFont.caption, AOMColor.textGuide) }
            }
            .padding(AOMSpace.x3)
        }
        .frame(width: 320, height: 380)
        .dropDestination(for: URL.self) { urls, _ in
            let ids = AOMAppCatalog.bundleIDs(urls)
            guard !ids.isEmpty else { return false }
            pick(picksSeveral ? ids : [ids[0]])
            return true
        }
        .onChange(of: query) { _, _ in cursor = nil }
        .task {
            searches = true
            // The first time, the folders are still being read.
            for _ in 0..<40 {
                let installed = AOMAppCatalog.installed()
                choices = AOMAppCatalog.merged(open: AOMAppCatalog.open(), installed: installed ?? [], without: excluded)
                if installed != nil { return }
                do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            }
        }
    }

    @ViewBuilder private func group(_ title: String, _ apps: [AOMAppCatalog.Choice], _ marked: String?) -> some View {
        if !apps.isEmpty {
            Text(title)
                .aomText(AOMFont.caption.weight(.semibold), AOMColor.textGuide)
                .padding(.horizontal, AOMSpace.x2)
                .padding(.top, AOMSpace.x2)
                .accessibilityAddTraits(.isHeader)
            ForEach(apps) { app in
                AOMAppPickerRow(name: app.name, path: app.path, isCurrent: marked == app.id) { take(app.id) }
                    .id(app.id)
            }
        }
    }

    private func take(_ row: String) {
        guard row != AOMAppCatalog.noApp else { choose(nil); return dismiss() }
        pick([row])
    }

    private func pick(_ ids: [String]) {
        choose(ids)
        dismiss()
    }

    private func browse() {
        let panel = AOMFilePicker.open(folders: false, multiple: picksSeveral, types: [.applicationBundle],
                                       directory: URL(fileURLWithPath: "/Applications", isDirectory: true), prompt: "Choose")
        guard AOMOverlayActivation.runModal(panel) == .OK else { return }
        let ids = AOMAppCatalog.bundleIDs(panel.urls)
        if !ids.isEmpty { pick(ids) }
    }
}

private struct AOMAppPickerRow: View {
    let name: String
    let path: String?
    let isCurrent: Bool
    let pick: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: pick) {
            HStack(spacing: AOMSpace.x2) {
                Group {
                    if let path { Image(nsImage: AOMIconCache.file(path)).resizable() } else { Image(systemName: "macwindow") }
                }
                .frame(width: AOMIcon.row, height: AOMIcon.row)
                .accessibilityHidden(true)
                Text(name).aomText(AOMFont.body, AOMColor.text).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, AOMSpace.x2)
            .frame(minHeight: AOMIcon.hitArea)
            .background(isHovering || isCurrent ? AOMColor.sunken : .clear, in: RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .accessibilityAddTraits(.aomSelected(isCurrent))
    }
}

/// An app as it is shown once it was chosen: its icon and name, and that it
/// isn't on this Mac any more.
struct AOMChosenApp: View {
    let value: String
    @State private var isMissing = false

    var body: some View {
        HStack(spacing: AOMSpace.x2) {
            if let icon = AppMetadataCache.shared.icon(for: value) {
                Image(nsImage: icon).resizable().frame(width: AOMIcon.row, height: AOMIcon.row).accessibilityHidden(true)
            }
            Text(AOMAppDisplayName.name(value)).lineLimit(1).truncationMode(.middle)
            if isMissing { Text("Not installed").aomText(AOMFont.caption, AOMColor.warningText) }
        }
        .help(value)
        .task(id: value) { isMissing = AOMAppCatalog.isMissing(value) }
    }
}

/// One app, or none of them.
struct AOMAppField: View {
    let title: String
    /// What no app means: "App in Front", "Any App".
    let none: String
    @Binding var bundleID: String
    @State private var isPicking = false

    init(_ title: String = "App", none: String, bundleID: Binding<String>) {
        (self.title, self.none) = (title, none)
        _bundleID = bundleID
    }

    var body: some View {
        HStack(spacing: AOMSpace.x2) {
            if !title.isEmpty {
                Text(title).font(AOMFont.body).foregroundStyle(AOMColor.text)
                Spacer(minLength: AOMSpace.x3)
            }
            Button { isPicking = true } label: {
                HStack(spacing: AOMSpace.x2) {
                    if bundleID.isEmpty { Text(none) } else { AOMChosenApp(value: bundleID) }
                    Image(systemName: "chevron.up.chevron.down").font(AOMFont.badge).foregroundStyle(AOMColor.textSecondary).accessibilityHidden(true)
                }
            }
            .popover(isPresented: $isPicking, arrowEdge: .bottom) {
                AOMAppPicker(none: none) { bundleID = $0?.first ?? "" }
            }
            .accessibilityLabel(title.isEmpty ? "App" : title)
            .accessibilityValue(bundleID.isEmpty ? none : AOMAppDisplayName.name(bundleID))
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let id = AOMAppCatalog.bundleIDs(urls).first else { return false }
            bundleID = id
            return true
        }
    }
}

/// Several apps: each with a way out, and how many it is about.
struct AOMAppsField: View {
    let title: String
    /// Said while there are none: "No apps excluded.".
    let empty: String
    @Binding var bundleIDs: [String]
    /// As the setting keeps them.
    var normalize: (String) -> String = { $0 }

    init(_ title: String, empty: String, bundleIDs: Binding<[String]>, normalize: @escaping (String) -> String = { $0 }) {
        (self.title, self.empty, self.normalize) = (title, empty, normalize)
        _bundleIDs = bundleIDs
    }

    static func line(_ count: Int, empty: String) -> String { count == 0 ? empty : "Applies to \(count) app\(count == 1 ? "" : "s")" }

    static func adding(_ new: [String], to old: [String], normalize: (String) -> String = { $0 }) -> [String] {
        var seen = Set(old.map { $0.lowercased() })
        return old + new.map(normalize).filter { seen.insert($0.lowercased()).inserted }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x1) {
            HStack(spacing: AOMSpace.x2) {
                VStack(alignment: .leading, spacing: 0) {
                    if !title.isEmpty { Text(title).font(AOMFont.body).foregroundStyle(AOMColor.text) }
                    Text(Self.line(bundleIDs.count, empty: empty)).aomText(AOMFont.caption, AOMColor.textGuide)
                }
                Spacer(minLength: 0)
                AOMAddAppButton(excluded: Set(bundleIDs)) { add($0) }
            }
            ForEach(bundleIDs, id: \.self) { id in
                HStack(spacing: AOMSpace.x2) {
                    AOMChosenApp(value: id)
                    Spacer(minLength: 0)
                    AOMIconButton("minus.circle", label: "Remove \(AOMAppDisplayName.name(id))") { bundleIDs.removeAll { $0 == id } }
                }
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            let ids = AOMAppCatalog.bundleIDs(urls)
            if !ids.isEmpty { add(ids) }
            return !ids.isEmpty
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }

    private func add(_ ids: [String]) { bundleIDs = Self.adding(ids, to: bundleIDs, normalize: normalize) }
}

/// "Add App…" for a list that draws its rows itself.
struct AOMAddAppButton: View {
    var title = "Add App…"
    let excluded: Set<String>
    let add: ([String]) -> Void
    @State private var isPicking = false

    var body: some View {
        Button(title) { if !PresetManager.isUIPreview { isPicking = true } }
            // In a narrow row it read "Add A…".
            .fixedSize()
            .popover(isPresented: $isPicking, arrowEdge: .bottom) {
                AOMAppPicker(excluded: excluded, picksSeveral: true) { if let ids = $0 { add(ids) } }
            }
    }
}
