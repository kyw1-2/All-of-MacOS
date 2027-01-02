import AOMCore
import AppKit
import SwiftUI

// MARK: - Inspector

/// File testing and history share the same content beside the preview
/// and in the compact inspector. The file list only appears in the editor.
struct FolderRulesInspector: View {
    @ObservedObject var model: FolderRulesPageModel
    @ObservedObject var engine: FolderRulesEngine
    var inline = false
    @State private var testTargeted = false

    var body: some View {
        if inline {
            // The drop target already has a well. Keep inline testing and
            // recent results on the page instead of nesting another card.
            VStack(alignment: .leading, spacing: 0) { sections }
        } else {
            AOMInspector { sections }
        }
    }

    @ViewBuilder private var sections: some View {
        if let rule = model.draft {
            AOMInspectorSection("Test a File", showsDivider: false) { test(rule) }
            AOMInspectorSection("Rule History") { history(rule) }
        }
    }

    @ViewBuilder private func test(_ rule: FolderRule) -> some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            Button { model.chooseTestFile() } label: {
                VStack(spacing: AOMSpace.x2) {
                    Image(systemName: model.testFile == nil ? "doc.badge.plus" : "doc.text")
                        .font(AOMFont.pageTitle).foregroundStyle(AOMColor.textGuide)
                    Text(model.testFile?.lastPathComponent ?? "Drop a file here")
                        .font(AOMFont.body.weight(.medium))
                        .lineLimit(2).truncationMode(.middle)
                    Text(model.testFile == nil ? "Choose File…" : "Choose Another…")
                        .font(AOMFont.callout)
                }
                .padding(AOMSpace.x4)
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(AOMRowButtonStyle())
            .aomCardBackground()
            .aomDropTarget(testTargeted, radius: AOMRadius.card)
            .accessibilityLabel(model.testFile == nil ? "Choose a file to test" : "Choose another file to test")
            .accessibilityValue(model.testFile?.lastPathComponent ?? "")
            .accessibilityHint(FolderRulesPageSamples.enabled ? "Unavailable in a read-only example" :
                                "Tests the rule without changing the file")
            .dropDestination(for: URL.self) { urls, _ in
                guard !FolderRulesPageSamples.enabled, let file = urls.first else { return false }
                model.test(file)
                return true
            } isTargeted: { testTargeted = $0 }
            if model.testing {
                ProgressView("Testing file…").controlSize(.small)
            } else if let file = model.testFile {
                Button("Test Again", systemImage: "arrow.clockwise") { model.test(file) }
            } else {
                Text(FolderRulesPageSamples.enabled ? "File testing is unavailable in this read-only example." :
                     "Check the conditions without changing the file.")
                    .font(AOMFont.callout).foregroundStyle(AOMColor.textGuide)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let result = model.testResult {
                // D27: match, no match or can't tell, per condition and overall.
                let verdicts = FolderRulesVerdict.conditions(rule.conditions, results: result.conditionResults, state: result.state)
                let overall = FolderRulesVerdict.overall(result.state)
                AOMInspectorRow("Result") {
                    Label(overall.spoken.capitalized, systemImage: overall.symbol)
                        .foregroundStyle(tint(overall))
                }
                ForEach(Array(rule.conditions.enumerated()), id: \.element.id) { index, condition in
                    let verdict = verdicts.indices.contains(index) ? verdicts[index] : .unknown
                    Label {
                        Text(FolderRulesText.sentence(condition)).font(AOMFont.callout)
                    } icon: {
                        Image(systemName: verdict.symbol).foregroundStyle(tint(verdict))
                    }
                    .accessibilityLabel("\(FolderRulesText.sentence(condition)): \(verdict.spoken)")
                }
                if case .needsReview(let reason) = result.state {
                    Text(reason).font(AOMFont.callout).foregroundStyle(AOMColor.textGuide)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if result.state == .willRun {
                    Text("Expected Result").font(AOMFont.headline)
                }
                ForEach(Array(FolderRulesPreviewRow.visibleSteps(result).enumerated()), id: \.offset) { _, step in
                    Text(step).font(AOMFont.callout).foregroundStyle(AOMColor.textGuide)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func tint(_ verdict: FolderRulesVerdict) -> Color {
        switch verdict {
        case .match: return AOMColor.success
        case .noMatch: return AOMColor.danger
        case .unknown: return AOMColor.warningText
        }
    }

    @ViewBuilder private func history(_ rule: FolderRule) -> some View {
        let entries = Array(engine.activity.lazy.filter { $0.ruleID == rule.id }.prefix(8))
        if entries.isEmpty {
            Text("This rule hasn't acted on anything yet.")
                .aomText(AOMFont.callout, AOMColor.textGuide)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                    FolderRulesActivityRow(model: model, activity: entry, showsDivider: index > 0, compact: true)
                        .padding(.horizontal, -AOMSpace.rowInset)
                }
            }
        }
    }
}

// MARK: - Activity

/// Every rule's activity, grouped by day with a count per day.
struct FolderRulesActivityView: View {
    let model: FolderRulesPageModel
    @ObservedObject var log: FolderRulesActivityLog
    let engine: FolderRulesEngine
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        AOMPage(maxWidth: AOMSize.readableWidth) {
            AOMPageHeader("Activity", subtitle: "\(engine.filesToday) \(engine.filesToday == 1 ? "file" : "files") handled today", identity: false) {
                if !log.days.isEmpty {
                    Button("Clear") { model.clearActivity(undoManager: undoManager) }
                        .help("Clear the list; files stay put and Undo restores it")
                }
            }
            if log.days.isEmpty {
                AOMSection {
                    AOMInlineEmpty(symbol: "clock.arrow.circlepath", message: "Nothing has happened yet. Turn on a rule to start.")
                }
            }
            ForEach(log.days) { group in
                FolderRulesActivitySection(model: model, title: title(for: group.day),
                                           detail: FolderRulesText.dayCount(group.entries), entries: group.entries, limit: 12)
            }
        }
    }

    private func title(for day: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(day) { return "Today" }
        if calendar.isDateInYesterday(day) { return "Yesterday" }
        return day.formatted(date: .abbreviated, time: .omitted)
    }
}

/// A titled card of activity rows, newest first, with Show All.
struct FolderRulesActivitySection: View {
    let model: FolderRulesPageModel
    let title: String
    var detail: String?
    let entries: [FolderRuleActivity]
    var limit = 6
    var emptyMessage = "Nothing has happened yet."
    @State private var showsAll = false

    var body: some View {
        let visible = showsAll ? entries : Array(entries.prefix(limit))
        AOMSection(title, detail: detail) {
            if entries.count > limit {
                AOMCardLink(showsAll ? "Show Less" : "Show All", symbol: showsAll ? "chevron.up" : "chevron.down") {
                    withAnimation(AOMMotion.standard) { showsAll.toggle() }
                }
            }
        } content: {
            if entries.isEmpty {
                AOMInlineEmpty(symbol: "clock.arrow.circlepath", message: emptyMessage)
            } else {
                ForEach(Array(visible.enumerated()), id: \.element.id) { index, entry in
                    FolderRulesActivityRow(model: model, activity: entry, showsDivider: index > 0)
                }
            }
        }
    }
}

/// One activity line: the result glyph, the file, the rule and what it did,
/// the time and Undo. The time and buttons keep their size; the text wraps.
struct FolderRulesActivityRow: View {
    let model: FolderRulesPageModel
    let activity: FolderRuleActivity
    var showsDivider = true
    /// The inspector's narrower rows: no rule name, shorter text.
    var compact = false

    var body: some View {
        let entry = FolderRulesPageModel.logEntry(activity)
        HStack(alignment: .firstTextBaseline, spacing: AOMSpace.x2) {
            Image(systemName: entry.tone.symbol)
                .imageScale(.small)
                .foregroundStyle(entry.tone.color)
                .frame(width: AOMIcon.row)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.message)
                    .aomText(compact ? AOMFont.callout : AOMFont.body, activity.undone ? AOMColor.textGuide : AOMColor.text)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let detail = entry.detail, !detail.isEmpty {
                    Text(compact || activity.ruleName.isEmpty ? detail : "\(activity.ruleName) · \(detail)")
                        .font(compact ? AOMFont.caption : AOMFont.callout)
                        .foregroundStyle(entry.tone == .danger ? AOMColor.dangerText : AOMColor.textGuide)
                        .lineLimit(compact ? 2 : 3)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            AOMPageTimeline(every: 30) { context in
                Text(AOMRelativeTime.string(activity.date, now: context.date))
                    .aomText(AOMFont.timestamp, AOMColor.textGuide)
                    .lineLimit(1)
                    .fixedSize()
                    .help(activity.date.aomStampSeconds)
            }
            FolderRulesActivityActions(model: model, log: model.log, activity: activity)
                .controlSize(.small)
                .fixedSize()
        }
        .padding(.horizontal, AOMSpace.rowInset)
        .padding(.vertical, AOMSpace.x1 + AOMSpace.x0_5)
        .frame(minHeight: AOMSize.logRow)
        .overlay(alignment: .top) { if showsDivider { AOMRowDivider(inset: AOMSpace.rowSymbolInset) } }
        .contextMenu { FolderRulesActivityMenu(model: model, activity: activity) }
        .accessibilityElement(children: .combine)
    }
}

/// A line's menu, asked for when it opens.
private struct FolderRulesActivityMenu: View {
    let model: FolderRulesPageModel
    let activity: FolderRuleActivity

    var body: some View {
        if activity.canUndo { Button("Undo") { model.undo(activity) } }
        if let path = activity.finalPath, FolderRulesSafety.exists(path) {
            Button("Show in Finder") { AOMFileOpening.show([URL(fileURLWithPath: path)]) }
        }
        Button("Copy") {
            AOMPlainText.write([activity.fileName, activity.ruleName, activity.detail].filter { !$0.isEmpty }
                .joined(separator: " — "))
        }
    }
}

/// Undo and Show in Finder for one activity line.
struct FolderRulesActivityActions: View {
    let model: FolderRulesPageModel
    @ObservedObject var log: FolderRulesActivityLog
    let activity: FolderRuleActivity

    var body: some View {
        HStack(spacing: AOMSpace.x1) {
            if activity.canUndo {
                Button("Undo") { model.undo(activity) }
                    .help("Puts “\(activity.fileName)” back where it was")
            }
            if let path = activity.finalPath, log.present.contains(path) {
                AOMIconButton("magnifyingglass", label: "Show in Finder") {
                    AOMFileOpening.show([URL(fileURLWithPath: path)])
                }
            }
        }
    }
}

// MARK: - Folder

/// A watched folder: where it is, whether AOM can read it, its rules, the
/// templates, and its activity.
struct FolderRulesFolderView: View {
    @ObservedObject var model: FolderRulesPageModel
    @ObservedObject var engine: FolderRulesEngine
    let folder: FolderRuleFolder
    @Environment(\.undoManager) private var undoManager
    @State private var showsTemplates = false

    var body: some View {
        let rules = model.rules(in: folder.id)
        // 9.3.1: asked of the Finder once, not for each of a thousand lines.
        let name = folder.name
        let lines = engine.activity.filter { $0.folderID.map { $0 == folder.id } ?? ($0.folderName == name) }
        AOMPage(maxWidth: AOMSize.readableWidth) {
            AOMPageHeader(folder.name, subtitle: FolderRulesSafety.display(folder.url),
                          status: state, identity: false) {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([folder.url]) }
            }
            HStack {
                Button("New Rule", systemImage: "plus") { model.newRule(in: folder.id) }
                    .aomPrimaryButton()
                    .accessibilityHint("Create an automatic rule in this folder; review matching files before turning it on")
                Button(showsTemplates ? "Hide Templates" : "Browse Templates") { showsTemplates.toggle() }
                    .buttonStyle(AOMSoftButtonStyle())
                    .accessibilityValue(showsTemplates ? "Expanded" : "Collapsed")
            }
            AOMSection("Rules", detail: rules.isEmpty ? nil : "\(rules.filter(\.isEnabled).count) of \(rules.count) on",
                       footer: "Each item goes to the first rule that matches it, top to bottom.") {
                if rules.isEmpty {
                    AOMInlineEmpty(symbol: "folder.badge.gearshape", message: "No rules for \(folder.name) yet.",
                                   actionTitle: "New Rule") {
                        model.newRule(in: folder.id)
                    }
                } else {
                    ForEach(Array(rules.enumerated()), id: \.element.id) { index, rule in
                        AOMSettingRow(rule.name.isEmpty ? "Untitled rule" : rule.name, detail: FolderRulesText.summary(rule),
                                      showsDivider: index > 0) {
                            HStack(spacing: AOMSpace.x2) {
                                Button("Edit") { model.selection = .rule(rule.id) }
                                Toggle(rule.name, isOn: Binding(get: { rule.isEnabled }, set: { on in
                                    if on {
                                        model.selection = .rule(rule.id)
                                        model.setEnabled(true)
                                    } else {
                                        engine.setRule(rule.id, enabled: false)
                                    }
                                }))
                                .labelsHidden()
                                .toggleStyle(.switch)
                                .accessibilityLabel("Rule: " + (rule.name.isEmpty ? "Untitled rule" : rule.name))
                                .help(rule.isEnabled ? "Turns the rule off" : "Shows its preview, then turns it on")
                            }
                        }
                    }
                }
            }
            if showsTemplates {
                AOMSection("Templates", footer: "A template is added off. Check its preview, then turn it on.") {
                    ForEach(Array(FolderRuleTemplates.all.enumerated()), id: \.element.id) { index, template in
                        AOMSettingRow(template.title, detail: template.detail, symbol: template.symbol, showsDivider: index > 0) {
                            Button("Add") { model.add(template) }
                                .help("Adds “\(template.title)” for \(FolderRulesSafety.display(template.folderURL)), switched off")
                        }
                    }
                }
            }
            FolderRulesActivitySection(model: model, title: "Activity",
                                       detail: FolderRulesText.dayCount(lines), entries: lines,
                                       emptyMessage: "Nothing has happened in \(folder.name) yet.")
            // 7.46: the destructive step is a footer line, not a card of its own.
            HStack(alignment: .firstTextBaseline, spacing: AOMSpace.x2) {
                Text("Removes the folder and its rules from Folder Rules. Its files stay as they are.")
                    .aomText(AOMFont.callout, AOMColor.textGuide)
                Spacer(minLength: AOMSpace.x2)
                Button("Stop Watching “\(folder.name)”…", role: .destructive) { model.removeFolder(folder.id, undoManager: undoManager) }
            }
            .padding(.horizontal, AOMSpace.x1)
        }
    }

    private var state: AOMStatus? {
        switch engine.folderStates[folder.id] {
        case .denied: return AOMStatus("No access", tone: .warning)
        case .missing: return AOMStatus("Missing", tone: .warning)
        case .unreadable: return AOMStatus("Can't read", tone: .warning)
        case .ok(let items): return AOMStatus("\(items) \(items == 1 ? "item" : "items")", tone: .neutral)
        case nil: return nil
        }
    }
}
