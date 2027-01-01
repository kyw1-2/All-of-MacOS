import AOMCore
import AppKit
import SwiftUI

/// 9.4 (Repositories): what wasn't committed or pushed, over all the
/// repositories on this Mac that matter. Those that wait stand on top.
struct RepositoriesView: View {
    static let window = "repositories"

    @ObservedObject var model: RepositoriesModel
    @State private var query = ""
    @State private var focusSearch = false

    private func shown(_ rows: [RepositoriesModel.Row]) -> [RepositoriesModel.Row] {
        query.aomIsBlank ? rows : HangulLayoutConverter.found(query) { query in
            let words = query.split(whereSeparator: \.isWhitespace)
            return rows.filter { row in
                let text = row.path + " " + (row.status?.branch ?? "")
                return words.allSatisfy { text.localizedStandardContains($0) }
            }
        }
    }

    /// The window says its own name; this says what it found.
    private var focus: String? {
        guard model.hasRead, !model.rows.isEmpty else { return nil }
        return RepositoriesModel.summary(waiting: model.waiting.count, unread: model.unread.count, behind: model.behind.count, all: model.rows.count)
    }

    var body: some View {
        AOMToolScaffold(focus: focus,
                        help: "The git repositories in the folders you add, and those Claude Code and Codex worked in during the last 30 days. AOM only reads them, and only while this window is open.",
                        helpTopic: "Repositories", showsStatus: false) {
            AOMToolbarSearchField(text: $query, prompt: "Repository or branch", focusRequest: $focusSearch)
            Spacer(minLength: AOMSpace.x2)
            Menu("Folders") { AOMActionLines(actions: folderActions) }
                .fixedSize()
                .disabled(folderActions.isEmpty)
            Button("Add Folder…") { addFolder() }
                .aomPrimaryButton()
        } content: {
            content
        }
        .frame(minWidth: 560, minHeight: 340)
        .focusedSceneValue(\.pageFind, AOMPageFind { focusSearch = true })
        .aomOnWindowVisibilityChange { seen in
            if seen { model.startViewing() } else { model.stopViewing() }
        }
        .onDisappear { model.stopViewing() }
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("repositories.list", ["waiting": model.waiting.count, "behind": model.behind.count, "others": model.others.count, "unread": model.unread.count])
#endif
    }

    @ViewBuilder private var content: some View {
        let waiting = shown(model.waiting), behind = shown(model.behind), others = shown(model.others), unread = shown(model.unread)
        if let problem = model.problem {
            AOMNotice(.error, "Git Isn’t Installed", detail: problem) {
                Button("Copy Command") { AOMPlainText.write("xcode-select --install") }
                Button("Try Again") { model.read() }
            }
        } else if !model.hasRead {
            ProgressView("Reading…").frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if model.rows.isEmpty {
            AOMEmptyState("No Repositories", systemImage: "arrow.triangle.branch",
                          message: "Add the folder your projects are in. AOM finds the repositories inside it.") {
                Button("Add Folder…") { addFolder() }.aomPrimaryButton()
            }
        } else if waiting.isEmpty, behind.isEmpty, others.isEmpty, unread.isEmpty {
            AOMEmptyState.noResults(for: query) { query = "" }
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: AOMSpace.x4) {
                    if !waiting.isEmpty {
                        AOMSection("Waiting for You", detail: "\(waiting.count)") { rows(waiting) }
                    }
                    if !behind.isEmpty {
                        AOMSection("Commits to Pull", detail: "\(behind.count)") { rows(behind) }
                    }
                    if !unread.isEmpty {
                        AOMSection("Couldn’t Check", detail: "\(unread.count)") { rows(unread) }
                    }
                    if !others.isEmpty {
                        AOMSection("Up to Date", detail: "\(others.count)") { rows(others) }
                    }
                }
            }
            .scrollIndicators(.aomQuiet)
        }
    }

    private func rows(_ rows: [RepositoriesModel.Row]) -> some View {
        LazyVStack(spacing: 0) {
            ForEach(rows) { row in
                if row.id != rows.first?.id { AOMRowDivider() }
                RepositoryRow(row: row, model: model)
            }
        }
    }

    private var folderActions: [AOMBarAction] {
        var list = model.folders.map { folder in
            AOMBarAction.choice("Remove \((folder as NSString).abbreviatingWithTildeInPath)", id: "folder." + folder, symbol: "minus.circle",
                                help: "Its repositories leave the list; nothing is deleted") { model.removeFolder(folder) }
        }
        for (index, path) in model.hidden.enumerated() {
            list.append(.choice("Show \((path as NSString).lastPathComponent) Again", id: "hidden." + path, symbol: "eye",
                                startsGroup: index == 0) { model.show(path) })
        }
        return list
    }

    private func addFolder() {
        guard let picked = AOMFileToolsLauncher.pick("Choose folders that hold your projects.", contentTypes: [], multiple: true, files: false, folders: true) else { return }
        model.add(picked)
    }
}

struct RepositoryRow: View {
    let row: RepositoriesModel.Row
    let model: RepositoriesModel

    private var place: String { ((row.path as NSString).deletingLastPathComponent as NSString).abbreviatingWithTildeInPath }

    /// What waits, then what is worth knowing.
    private var words: String {
        guard let status = row.status else { return row.problem ?? "" }
        return (status.waiting.map(\.text) + status.notes).joined(separator: " · ")
    }

    private var tint: Color {
        guard row.status != nil else { return AOMColor.dangerText }
        if case .conflicts? = row.status?.waiting.first { return AOMColor.dangerText }
        return row.isWaiting ? AOMColor.warningText : AOMColor.textGuide
    }

    var body: some View {
        HStack(spacing: AOMSpace.x3) {
            VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                HStack(spacing: AOMSpace.x2) {
                    Text(row.name).aomText(AOMFont.headline, AOMColor.text).lineLimit(1).truncationMode(.middle)
                    if let status = row.status {
                        Label(status.branch ?? "No branch", systemImage: "arrow.triangle.branch")
                            .labelStyle(.titleAndIcon)
                            .aomText(AOMFont.callout, AOMColor.textGuide).lineLimit(1).truncationMode(.middle)
                            .help(status.upstream.map { "Follows \($0)" } ?? "Follows no branch of a remote")
                    }
                }
                Text(place).aomText(AOMFont.callout, AOMColor.textGuide).lineLimit(1).truncationMode(.middle).help(row.path)
            }
            Spacer(minLength: AOMSpace.x2)
            Text(words)
                .aomText(AOMFont.callout, tint)
                .multilineTextAlignment(.trailing)
                .lineLimit(2)
                .layoutPriority(1)
            if row.status == nil {
                Button("Retry") { model.retry(row) }.disabled(model.isReading).help("Reads it again; nothing in it changes")
            } else if let first = actions.first {
                Button(first.title.replacingOccurrences(of: "Open in ", with: "")) { first.run() }.help(first.title)
            }
            AOMActionsButton("Actions for \(row.name)") { actions }
        }
        .controlSize(.small)
        .padding(.horizontal, AOMSpace.rowInset)
        .padding(.vertical, AOMSpace.x1)
        .frame(minHeight: AOMSize.rowDetail + AOMSpace.x2)
        .contentShape(Rectangle())
        .aomActionMenu { actions }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(row.name), \(row.status.map { $0.branch ?? "no branch" } ?? "couldn’t be checked")\(words.isEmpty ? "" : ", " + words)")
        .accessibilityActions { AOMSpokenActions { actions } }
    }

    private var actions: [AOMBarAction] {
        AOMDeveloperApps.actions(for: row.path) + [
            AOMBarAction(.copyPath) { AOMPlainText.write(row.path) },
            AOMBarAction.choice("Leave Out of This List", id: "hide", symbol: "eye.slash", startsGroup: true,
                                help: "Bring it back from Folders") { model.hide(row) },
        ]
    }
}

extension AOMFileToolsLauncher {
    static func repositories() {
        AOMToolWindows.shared.show(RepositoriesView.window, title: "Repositories", size: NSSize(width: 720, height: 520),
                                   minSize: NSSize(width: 560, height: 340), autosave: "AOMRepositoriesWindow") {
            RepositoriesView(model: .shared)
        }
    }
}
