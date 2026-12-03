import AOMCore
import AppKit
import Carbon.HIToolbox
import SwiftUI

// 7.27: the SwiftUI views of PaletteShortcutSheet.swift, moved out of Services/ so the
// service code holds no UI.

/// The HUD: one column per menu (File, Edit, View …), each row the item's
/// title with its key caps trailing.
struct PaletteShortcutSheetView: View {
    let content: PaletteShortcutSheetContent
    let maxSize: CGSize

    private static let columnWidth: CGFloat = 250
    private static let rowsPerColumn = 18

    /// Long menus are split over columns; at most five columns, the rest is
    /// counted in the footer.
    private var columns: [(title: String, items: [PaletteMenuItem])] {
        var result: [(title: String, items: [PaletteMenuItem])] = []
        for group in content.groups {
            let chunks = stride(from: 0, to: group.items.count, by: Self.rowsPerColumn).map {
                Array(group.items[$0..<min($0 + Self.rowsPerColumn, group.items.count)])
            }
            for (index, chunk) in chunks.enumerated() {
                result.append((title: index == 0 ? group.menu : "\(group.menu) (cont.)", items: chunk))
            }
        }
        let fitting = max(1, min(5, Int(maxSize.width / (Self.columnWidth + AOMSpace.x4))))
        return Array(result.prefix(fitting))
    }

    private var hiddenCount: Int {
        let shown = columns.reduce(0) { $0 + $1.items.count }
        return content.groups.reduce(0) { $0 + $1.items.count } - shown
    }

    /// 7.28 (KeyCue): a row is a button when the sheet can run items.
    @ViewBuilder private func runnable<Row: View>(_ item: PaletteMenuItem, @ViewBuilder _ row: () -> Row) -> some View {
        if let run = content.onRun, item.isEnabled {
            Button { run(item) } label: { row().contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .help("Run \(item.title)")
        } else {
            row()
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x3) {
            HStack(spacing: AOMSpace.x2) {
                if let icon = content.icon {
                    Image(nsImage: icon).resizable().frame(width: AOMIcon.listBadge + AOMSpace.x2, height: AOMIcon.listBadge + AOMSpace.x2)
                        .accessibilityHidden(true)
                }
                Text("\(content.appName) Shortcuts").font(AOMFont.headline).foregroundStyle(AOMColor.text)
                Spacer(minLength: AOMSpace.x4)
                Text(content.sticky ? (content.onRun == nil ? "Press any key to close" : "Click to run · any key closes") : "Release ⌘ to close")
                    .font(AOMFont.caption)
                    .foregroundStyle(AOMColor.textSecondary)
            }
            HStack(alignment: .top, spacing: AOMSpace.x4) {
                ForEach(Array(columns.enumerated()), id: \.offset) { _, column in
                    VStack(alignment: .leading, spacing: AOMSpace.x1) {
                        Text(column.title)
                            .font(AOMFont.caption.weight(.semibold))
                            .foregroundStyle(AOMColor.textSecondary)
                            .padding(.bottom, AOMSpace.x0_5)
                            .accessibilityAddTraits(.isHeader)
                        ForEach(column.items) { item in
                            runnable(item) {
                            HStack(spacing: AOMSpace.x2) {
                                Text(item.title)
                                    .font(AOMFont.callout)
                                    .foregroundStyle(item.isEnabled ? AOMColor.text : AOMColor.textTertiary)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                Spacer(minLength: AOMSpace.x2)
                                if let keys = item.shortcut {
                                    HStack(spacing: AOMSpace.x0_5) {
                                        ForEach(Array(AOMShortcutKeys.parts(keys).enumerated()), id: \.offset) { _, part in
                                            AOMKeycap(text: part)
                                        }
                                    }
                                }
                            }
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("\(item.title), \(item.shortcut ?? "")")
                            }
                        }
                    }
                    .frame(width: Self.columnWidth, alignment: .topLeading)
                }
            }
            if hiddenCount > 0 {
                Text("\(hiddenCount) more in menus not shown")
                    .font(AOMFont.caption)
                    .foregroundStyle(AOMColor.textTertiary)
            }
        }
        .padding(AOMSpace.x5)
        .frame(maxWidth: maxSize.width, maxHeight: maxSize.height, alignment: .topLeading)
        .fixedSize()
        .aomFloatingSurface(.hud, radius: AOMRadius.hud)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(content.appName) keyboard shortcuts")
    }
}

/// The switch and the hold time for Settings › Shortcuts (design-340 b.17).
/// The integrator places this in the Shortcuts pane.
struct PaletteShortcutSheetSettings: View {
    @AppStorage(PaletteShortcutSheet.enabledKey) private var enabled = false
    @AppStorage(PaletteShortcutSheet.holdKey) private var hold = PaletteShortcutSheet.defaultHold

    var body: some View {
        AOMSection("Shortcut Sheet", footer: "Holding ⌘ alone shows the front app's menu shortcuts; any key, click or other modifier cancels it. Never in games, password fields or while AOM is paused.") {
            AOMToggleRow("Hold ⌘ to show the app's shortcuts", detail: "Like KeyClu: release ⌘ to close",
                         symbol: "command", isOn: Binding(get: { enabled }, set: { value in
                             enabled = value
                             PaletteShortcutSheet.shared.setEnabled(value)
                         }))
            AOMSettingRow("Hold time", detail: String(format: "%.1f seconds", hold), symbol: "timer") {
                Slider(value: $hold, in: PaletteShortcutSheet.holdRange, step: 0.1)
                    .frame(width: AOMFeatureSize.keyPicker)
                    .disabled(!enabled)
                    .accessibilityLabel("Hold time")
                    .accessibilityValue(String(format: "%.1f seconds", hold))
            }
        }
    }
}
