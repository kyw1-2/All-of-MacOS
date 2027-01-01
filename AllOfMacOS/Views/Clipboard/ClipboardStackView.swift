import AOMCore
import AppKit
import SwiftUI

/// The queue stays alongside the destination without taking its keyboard focus.
final class ClipboardStackPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
struct ClipboardStackView: View {
    @ObservedObject var store: ClipboardStore
    @ObservedObject var state: ClipboardPanelState
    let controller: ClipboardPanelController
    @ObservedObject private var preferences = ClipboardPreferences.shared

    private var notice: String {
        if !state.stackNotice.isEmpty { return state.stackNotice }
        return state.stackRouting == .unavailable ? "Enable Accessibility for ⌘V. Paste Next remains available." : ""
    }

    var body: some View {
        // Resolve history once, not once per row or once per divider.
        let order = state.stackOrder
        let rows = order.rows(in: store.openEntries)
        let total = state.stackCompleted + rows.count
        VStack(spacing: 0) {
            header(order, rows: rows, total: total)
            if rows.isEmpty {
                emptyState
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(rows.enumerated()), id: \.element.paletteID) { ordinal, row in
                            stackRow(row, label: state.stackRunbook?.label(for: row.entry.id, left: timesLeft(ordinal, in: rows)),
                                     ordinal: ordinal, count: rows.count, order: order)
                            if ordinal < rows.count - 1 {
                                AOMRowDivider(inset: AOMSpace.x2 + AOMIcon.headerBadge + AOMSpace.x2, trailingInset: AOMSpace.x2)
                            }
                        }
                    }.padding(.horizontal, AOMSpace.x1)
                }
            }
            if !notice.isEmpty {
                Text(notice).font(AOMFont.caption).foregroundStyle(AOMColor.textGuide).lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, AOMSpace.x3).padding(.vertical, AOMSpace.x1)
                    .help(notice)
            }
            AOMDivider()
            Toggle("Use ⌘V for Stack", isOn: Binding(
                get: { state.stackRouting == .enabled },
                set: { controller.setStackRouting($0) }
            ))
            .toggleStyle(.switch).controlSize(.small)
            .help("Use the stack for ⌘V in other apps until this panel closes.")
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, AOMSpace.x3).frame(height: AOMSize.rowSingle)
            HStack(spacing: AOMSpace.x2) {
                Toggle("Collect copies", isOn: $state.stackMode)
                    .toggleStyle(.switch).controlSize(.small)
                    .help("Add future copies to the stack without changing what ⌘V does")
                Spacer()
                Button(store.settings.pasteDirectly ? "Paste Next" : "Copy Next") {
                    guard let next = rows.first else { return }
                    controller.pasteNext(expected: order, displayed: next.entry)
                }
                .controlSize(.small).disabled(rows.isEmpty)
                .aomGlassButton(prominent: !rows.isEmpty)
                .help(store.settings.pasteDirectly ? "Paste one item into the destination" : "Copy one item to the clipboard")
            }.padding(.horizontal, AOMSpace.x3).frame(height: AOMSize.rowStandard + AOMSpace.x1)
        }
        .onChange(of: store.revision) { _, _ in state.pruneStack(in: store.openEntries) }
        .onChange(of: state.stack.count) { _, _ in controller.fitStackPanel() }
        .onChange(of: notice.isEmpty) { _, _ in controller.fitStackPanel() }
        .onChange(of: state.stackRunbook) { _, _ in controller.fitStackPanel() }
        .frame(width: AOMFeatureSize.stackPanelWidth)
        .aomFloatingSurface(.panel, radius: AOMRadius.panel)
    }

    private func header(_ order: ClipboardStackOrder, rows: [ClipboardStackOrder.Row], total: Int) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: AOMSpace.x2) {
                Button { controller.stopStack() } label: {
                    Image(systemName: "xmark.circle.fill").font(AOMFont.section.weight(.regular))
                        .foregroundStyle(AOMColor.textSecondary)
                        .frame(width: AOMIcon.row, height: AOMIcon.row)
                }
                .help("Close Paste Stack").accessibilityLabel("Close Paste Stack")
                Text(state.stackRunbook?.title(completed: state.stackCompleted, total: total) ?? "Paste Stack")
                    .font(AOMFont.headline).foregroundStyle(AOMColor.text).lineLimit(1)
                    .help(state.stackRunbook == nil ? "Paste Stack" : "A copy of this runbook. Editing the runbook does not change it.")
                Spacer(minLength: 0)
                if total > 0, state.stackRunbook == nil {
                    Text("\(state.stackCompleted) / \(total)").monospacedDigit()
                        .font(AOMFont.callout).foregroundStyle(AOMColor.textGuide)
                        .accessibilityLabel("\(state.stackCompleted) of \(total) completed")
                }
                runbookMenu(rows: rows)
            }.frame(height: AOMSize.rowStandard)
            if total > 0 {
                ProgressView(value: Double(state.stackCompleted), total: Double(total))
                    .progressViewStyle(.linear).controlSize(.small).accessibilityHidden(true)
            }
            if let run = state.stackRunbook, let next = rows.first {
                runbookStep(run, next: next.entry, left: timesLeft(0, in: rows))
            }
            HStack(spacing: AOMSpace.x2) {
                Button { state.stackReversed.toggle() } label: {
                    Label(order.reversed ? "New copies first" : "New copies last",
                          systemImage: order.reversed ? "arrow.up" : "arrow.down")
                }
                .help("Reverse the queue and change where new copies go")
                Spacer(minLength: 0)
                if let receipt = state.stackReceipt, receipt.available(in: store.openEntries) {
                    Button("Put Back") { state.putBack(receipt, in: store.openEntries) }
                        .help("Return the last item to the front. The destination is unchanged.")
                }
                if rows.count > 1, let next = rows.first {
                    Button("Skip") { state.editStack(.last, at: next.position, expected: order) }
                        .help("Move the next item to the end without pasting")
                }
            }
            .font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
            .frame(height: AOMSize.rowSingle)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, AOMSpace.x3)
    }

    /// 8.16 (N06): the step that is next, large, with its hint under it.
    private func runbookStep(_ run: PasteRunbookRun, next entry: ClipboardEntry, left: Int) -> some View {
        let label = run.label(for: entry.id, left: left) ?? ClipboardVeil.name(entry)
        return VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
            Text("Next step").font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
            Text(label)
                .font(AOMFont.title).foregroundStyle(AOMColor.text).lineLimit(2)
            if let hint = run.hint(for: entry.id, left: left) {
                Text(hint).font(AOMFont.callout).foregroundStyle(AOMColor.textGuide).lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, AOMSpace.x1)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Next step, \(label)")
    }

    /// How often the row's item still comes, from this row on.
    private func timesLeft(_ ordinal: Int, in rows: [ClipboardStackOrder.Row]) -> Int {
        rows.dropFirst(ordinal).filter { $0.entry.id == rows[ordinal].entry.id }.count
    }

    /// Save the queue as a runbook, or load one.
    private func runbookMenu(rows: [ClipboardStackOrder.Row]) -> some View {
        Menu {
            Button("Save as Runbook…") { controller.saveStackAsRunbook() }
                .disabled(rows.isEmpty)
            let runbooks = PasteRunbookStore.shared.runbooks
            if !runbooks.isEmpty {
                Divider()
                Section("Run a Runbook") {
                    ForEach(runbooks) { runbook in
                        Button(runbook.summary) { controller.run(runbook) }
                    }
                }
            }
            Divider()
            Button("Manage Runbooks…") {
                PasteRunbookStore.shared.showsManager = true
                AppDelegate.current?.showMainWindow(on: .clipboard)
            }
        } label: {
            Image(systemName: "list.number").font(AOMFont.body)
                .frame(width: AOMIcon.row, height: AOMIcon.row)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .help("Runbooks: save this queue with step names, or load a saved one")
        .accessibilityLabel("Runbooks")
    }

    private var emptyState: some View {
        AOMEmptyState(state.stackCompleted > 0 ? "Stack Finished" : "Stack Is Empty", systemImage: "doc.on.clipboard",
                      message: state.stackMode ? "Copy items to queue them here." : "Turn on Collect copies to queue new items.") {
            Button("Open Clipboard Library") {
                AppDelegate.current?.showMainWindow(on: .clipboard)
            }
        }
    }

    private func stackRow(_ row: ClipboardStackOrder.Row, label: String?, ordinal: Int, count: Int, order: ClipboardStackOrder) -> some View {
        let index = row.position
        let entry = row.entry
        let canSkip = ordinal + 1 < count
        return HStack(spacing: AOMSpace.x2) {
            Group {
                if ClipboardVeil.hides(entry) {
                    Image(systemName: "eye.slash").foregroundStyle(AOMColor.textSecondary)
                } else if entry.hasImageRepresentation {
                    // Metadata only here; the row never reads full image data.
                    ClipboardStackThumbnail(entry: entry)
                } else if let url = entry.fileURLs.first {
                    Image(nsImage: AOMIconCache.file(url.path)).resizable().scaledToFit()
                } else if let icon = AppMetadataCache.shared.icon(for: entry.sourceBundleID) {
                    Image(nsImage: icon).resizable().scaledToFit()
                } else {
                    Image(systemName: entry.kind == .link ? "link" : "doc.text").foregroundStyle(AOMColor.textSecondary)
                }
            }
            .frame(width: AOMIcon.headerBadge, height: AOMIcon.headerBadge)
            .clipShape(RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous))
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(ClipboardVeil.hides(entry) || entry.previewText.isEmpty ? ClipboardVeil.name(entry) : entry.previewText)
                    .font(ordinal == 0 ? AOMFont.callout.weight(.semibold) : AOMFont.callout)
                    .foregroundStyle(AOMColor.text).lineLimit(1)
                HStack(spacing: AOMSpace.x1) {
                    Text(ordinal == 0 ? "Next" : "\(ordinal + 1).").monospacedDigit()
                        .fontWeight(ordinal == 0 ? .semibold : .regular).fixedSize()
                    Text(label ?? entry.sourceName ?? entry.kind.displayName).lineLimit(1)
                }.font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture(count: 2) {
                if canSkip { state.editStack(.last, at: index, expected: order) }
            }
            .help(rowHelp(entry, canSkip: canSkip))
            .accessibilityElement(children: .combine)
            .accessibilityHint(canSkip ? "Double-click to move to the end" : "Last in the queue")
            .accessibilityActions { moveActions(index, ordinal: ordinal, canSkip: canSkip, order: order) }
            Button { state.editStack(.remove, at: index, expected: order) } label: {
                Image(systemName: "minus.circle").foregroundStyle(AOMColor.textSecondary)
                    .frame(width: AOMIcon.row + AOMSpace.x1, height: AOMIcon.row + AOMSpace.x1).contentShape(Rectangle())
            }.buttonStyle(AOMPressStyle()).help("Remove from Stack").accessibilityLabel("Remove item \(ordinal + 1) from Stack")
        }
        .padding(.horizontal, AOMSpace.x2).frame(height: AOMSize.rowDouble)
        .contentShape(Rectangle())
        .onDrag {
            let provider = NSItemProvider()
            let snapshot = ClipboardStackDragPayload(index: index, queue: order)
            provider.registerDataRepresentation(forTypeIdentifier: ClipboardStackDragPayload.type, visibility: .ownProcess) { done in
                done(try? JSONEncoder().encode(snapshot), nil); return nil
            }
            return provider
        }
        .onDrop(of: [ClipboardStackDragPayload.type], isTargeted: nil) { providers in
            guard let provider = providers.first else { return false }
            provider.loadDataRepresentation(forTypeIdentifier: ClipboardStackDragPayload.type) { data, _ in
                guard let data, let payload = try? JSONDecoder().decode(ClipboardStackDragPayload.self, from: data),
                      payload.queue == order else { return }
                Task { @MainActor in state.reorderStack(from: payload.index, before: index, expected: payload.queue) }
            }
            return true
        }
        .contextMenu {
            moveActions(index, ordinal: ordinal, canSkip: canSkip, order: order)
            Button("Remove from Stack", role: .destructive) { state.editStack(.remove, at: index, expected: order) }
        }
    }

    /// 9.3.1: more of the item than its one line has room for.
    private func rowHelp(_ entry: ClipboardEntry, canSkip: Bool) -> String {
        (ClipboardVeil.hides(entry) ? ClipboardVeil.words(entry) : String(entry.previewText.prefix(300))) + "\n" + (canSkip ? "Double-click to move to the end" : "Last in the queue")
    }

    @ViewBuilder
    private func moveActions(_ index: Int, ordinal: Int, canSkip: Bool, order: ClipboardStackOrder) -> some View {
        if ordinal > 0 {
            Button("Make Next") { state.editStack(.first, at: index, expected: order) }
            Button("Move Up") { state.editStack(.up, at: index, expected: order) }
        }
        if canSkip {
            Button("Move Down") { state.editStack(.down, at: index, expected: order) }
            Button("Skip to End") { state.editStack(.last, at: index, expected: order) }
        }
    }
}

private struct ClipboardStackDragPayload: Codable {
    static let type = "com.kyw.allofmacos.clipboard-stack-order"
    let index: Int
    let queue: ClipboardStackOrder
}

/// 8.0.2 (Ghidra, Yoink 0000000 row 13 makes previews with
/// CGImageSourceCreateThumbnailAtIndex and a fixed options dictionary): a
/// stack row's picture uses a small cached glyph. A cache hit never
/// decrypts the original, and retired rows cannot start queued reads.
@MainActor
struct ClipboardStackThumbnail: View {
    static let maximumPixels = 96
    let entry: ClipboardEntry
    @State private var decoded: (revision: UUID, image: CGImage)?

    var body: some View {
        Group {
            if let image = decoded?.revision == entry.contentVersion ? decoded?.image : nil {
                Image(decorative: image, scale: 1).resizable().scaledToFill()
            } else {
                Image(systemName: "photo").foregroundStyle(AOMColor.textGuide)
            }
        }
        .task(id: entry.contentVersion) { await decode() }
    }

    private func decode() async {
        guard decoded?.revision != entry.contentVersion else { return }
        let snapshot = entry
        let result = await ClipboardThumbnailCache.shared.preview(of: snapshot, maximumPixels: Self.maximumPixels)
        guard !Task.isCancelled, let image = result?.image else { return }
        decoded = (snapshot.contentVersion, image)
    }
}
