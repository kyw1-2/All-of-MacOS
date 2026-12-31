import AOMCore
import SwiftUI

/// The mark of a changed setting: a quiet bar at the row's edge and, after its
/// title, the button that puts it back. Nothing moves under the pointer as a
/// switch is flipped.
struct SettingChangedMark: ViewModifier {
    let title: String
    let keepsValue: Bool
    let isChanged: Bool
    let putBack: () -> Void
    /// A row of its own making has no title to put the button after: it ends
    /// the row then.
    @State private var isTaken = true

    func body(content: Content) -> some View {
        let wayBack = AOMSettingWayBack(title: title, isChanged: isChanged, putBack: putBack)
        HStack(spacing: 0) {
            content
                .environment(\.aomSettingWayBack, keepsValue ? wayBack : nil)
                .onPreferenceChange(AOMWayBackTaken.self) { taken in MainActor.assumeIsolated { isTaken = taken } }
            if keepsValue, isChanged, !isTaken {
                wayBack.button.padding(.leading, -AOMSpace.x3).padding(.trailing, AOMSpace.x1)
            }
        }
        .overlay(alignment: .leading) {
            if isChanged {
                Capsule().fill(AOMColor.strongLine)
                    .frame(width: AOMFeatureSize.changedBar)
                    .padding(.vertical, AOMSpace.x2)
                    .padding(.leading, AOMSpace.x1)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityValue(isChanged ? "Changed" : "")
        .contextMenu {
            if keepsValue { Button("Back to Default", systemImage: "arrow.uturn.backward", action: putBack).disabled(!isChanged) }
        }
    }
}

/// Settings › Changed: every setting that differs from its default, then who
/// changed what lately, then what tools keep on pages of their own.
struct SettingsChangedPane<Rows: View>: View {
    @ObservedObject var changed: SettingsChangedModel
    @ObservedObject private var log = SettingsChangeLog.shared
    let show: (SettingItem) -> Void
    @ViewBuilder let rows: Rows
    @State private var showsOthers = false
    @State private var showsAll = false

    /// Of the changes, as many as fit under the settings.
    private static var short: Int { 8 }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: AOMSpace.x6) {
                if changed.rows.isEmpty {
                    AOMEmptyState("Every setting is at its default", systemImage: "checkmark.circle",
                                  message: "What you change shows up here, with a button to put it back.")
                        .aomCard()
                } else { rows }
                recent
                if !changed.others.isEmpty { others }
            }
            .aomSettingsSheetContent()
        }
        .scrollIndicators(.aomQuiet)
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("settings.changed", ["changed": changed.rows.count, "log": log.changes.count, "others": changed.others.count])
#endif
    }

    // MARK: Recent changes

    private var recent: some View {
        let shown = showsAll ? log.changes : Array(log.changes.prefix(Self.short))
        return VStack(alignment: .leading, spacing: AOMSpace.titleGap) {
            AOMSectionTitle("Recent Changes", detail: "The last \(SettingsChangeLog.kept), and who made them.")
            if log.changes.isEmpty {
                Text("Nothing has changed since AOM began to keep this list.")
                    .aomText(AOMFont.body, AOMColor.textGuide)
                    .padding(AOMSpace.x4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .aomCard(padding: 0)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: AOMSpace.x3, verticalSpacing: 0) {
                        GridRow {
                            ForEach(["When", "Setting", "Before", "After", "By"], id: \.self) { name in
                                Text(name).aomText(AOMFont.caption, AOMColor.textGuide)
                            }
                            Color.clear.frame(width: AOMIcon.hitArea, height: 1).accessibilityHidden(true)
                        }
                        .padding(.vertical, AOMSpace.x2)
                        ForEach(shown) { change in
                            Divider().gridCellUnsizedAxes(.horizontal)
                            line(change)
                        }
                    }
                    .padding(.horizontal, AOMSpace.rowInset)
                    if log.changes.count > Self.short {
                        AOMRowDivider()
                        Button(showsAll ? "Show Fewer" : "Show All \(log.changes.count)") { showsAll.toggle() }
                            .buttonStyle(AOMSoftButtonStyle())
                            .padding(.horizontal, AOMSpace.rowInset)
                            .frame(minHeight: AOMSize.rowStandard)
                    }
                }
                .aomCard(padding: 0)
            }
        }
    }

    private func line(_ change: SettingsChange) -> some View {
        let owner = changed.owner(of: change.key)
        let title = owner?.item.title ?? SettingDefaults.readable(change.key)
        let stored = owner?.stored ?? .any(change.key)
        return GridRow {
            Text(Self.when(change.at)).aomText(AOMFont.caption, AOMColor.textGuide).monospacedDigit().fixedSize()
            Group {
                if let owner, owner.item.category != .changed {
                    Button(title) { show(owner.item) }
                        .buttonStyle(.plain)
                        .help("Show \(title) in \(owner.item.category.title)")
                } else { Text(title) }
            }
            .aomText(AOMFont.body, AOMColor.text)
            .lineLimit(2)
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(stored.words(change.oldValue) ?? "Another value").aomText(AOMFont.body, AOMColor.textGuide).lineLimit(1)
            Text(stored.words(change.newValue) ?? "A new value").aomText(AOMFont.body, AOMColor.text).lineLimit(1)
            Text(change.author.title).aomText(AOMFont.caption, AOMColor.textGuide).lineLimit(2)
                .frame(maxWidth: AOMFeatureSize.changeAuthor, alignment: .leading)
            AOMIconButton("arrow.uturn.backward", label: !change.canRestore ? "The value before was too long to keep"
                          : changed.isCurrent(change) ? "Put \(title) back to what it was before"
                          : "It was changed again since. Set \(title) to “\(stored.words(change.oldValue) ?? "another value")”") { changed.undo(change) }
                .disabled(!change.canRestore)
        }
        .padding(.vertical, AOMSpace.x1)
    }

    /// The time of today, the day before that.
    static func when(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        calendar.isDate(date, inSameDayAs: now) ? date.aomTime
            : date.formatted(.dateTime.month(.abbreviated).day())
    }

    // MARK: On other pages

    private var others: some View {
        VStack(alignment: .leading, spacing: AOMSpace.titleGap) {
            AOMSectionTitle("Kept by tools", detail: "Saved on a tool's own page. Not all of them differ from the default.")
            AOMDisclosureRows(changed.others.count == 1 ? "1 saved value" : "\(changed.others.count) saved values", isExpanded: $showsOthers) {
                LazyVStack(spacing: 0) {
                    ForEach(changed.others) { other in
                        AOMSettingRow(other.title, detail: other.area) {
                            HStack(spacing: AOMSpace.x2) {
                                Text(other.value).aomText(AOMFont.body, AOMColor.textGuide)
                                AOMIconButton("arrow.uturn.backward", label: "Put \(other.title) back to its default") { changed.putBack(other) }
                            }
                        }
                    }
                }
            }
            .aomCard(padding: 0)
        }
    }
}
