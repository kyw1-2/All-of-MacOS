import AOMCore
import AppKit
import SwiftUI

/// The letters and their apps, on the display under the pointer while the key
/// is held. Clicks and keys go through it.
@MainActor
final class AppKeysList {
    struct App: Identifiable { let id = UUID(); let name: String; let icon: NSImage? }
    struct Row: Identifiable { let letter: String; let apps: [App]; var id: String { letter } }

    private var panel: NSPanel?

    func show(_ rows: [Row], modifier: AppKeysModifier) {
        guard !rows.isEmpty, panel == nil, let screen = NSScreen.underPointer else { return }
        let host = NSHostingView(rootView: AppKeysListView(rows: rows, modifier: modifier).aomHUDShadow(radius: AOMRadius.panel))
        let size = host.fittingSize
        let panel = AOMHUDWindow.passivePanel(size: size, level: .statusBar, position: .transient)
        panel.contentView = host
        panel.setFrameOrigin(NSPoint(x: screen.visibleFrame.midX - size.width / 2, y: screen.visibleFrame.midY - size.height / 2))
        self.panel = panel
        AOMHUDWindow.present(panel)
    }

    func hide() {
        guard let panel else { return }
        self.panel = nil
        AOMHUDWindow.dismiss(panel) { panel.contentView = nil }
    }
}

struct AppKeysListView: View {
    let rows: [AppKeysList.Row]
    let modifier: AppKeysModifier

    private var columns: Int { rows.count > 16 ? 3 : rows.count > 6 ? 2 : 1 }

    var body: some View {
        let perColumn = (rows.count + columns - 1) / columns
        HStack(alignment: .top, spacing: AOMSpace.x5) {
            ForEach(0..<columns, id: \.self) { column in
                VStack(alignment: .leading, spacing: AOMSpace.x2) {
                    ForEach(rows.dropFirst(column * perColumn).prefix(perColumn)) { row($0) }
                }
            }
        }
        .padding(AOMSpace.x5)
        .fixedSize()
        .aomFloatingSurface(.panel, radius: AOMRadius.panel)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Letters with \(modifier.title)")
    }

    private func row(_ row: AppKeysList.Row) -> some View {
        HStack(spacing: AOMSpace.x2) {
            AOMKeycap(text: row.letter)
            ForEach(row.apps.prefix(4)) { app in
                if let icon = app.icon { Image(nsImage: icon).resizable().frame(width: AOMIcon.listBadge + AOMSpace.x1, height: AOMIcon.listBadge + AOMSpace.x1).accessibilityHidden(true) }
            }
            Text(row.apps.map(\.name).joined(separator: ", ")).aomText(AOMFont.callout, AOMColor.text).lineLimit(1)
                .frame(maxWidth: AOMFeatureSize.switcherThumbnail.width, alignment: .leading)
        }
        // An app without a picture keeps the rows on both sides level.
        .frame(minHeight: AOMIcon.listBadge + AOMSpace.x1)
        .accessibilityElement(children: .combine)
    }
}

/// Settings › Input › "Open apps with a letter".
struct AppKeysRow: View {
    static let title = "Open apps with a letter"
    static let detail = "Right ⌘ and S for Safari; hold the key to see every letter"

    @ObservedObject private var service = AppKeysService.shared
    @State private var modifier = AppKeysSettings.modifier
    @State private var byName = AppKeysSettings.byName
    @State private var fixed: [Fixed] = AppKeysSettings.fixed.sorted { $0.key < $1.key }.map { Fixed(letter: $0.key, app: $0.value) }

    private struct Fixed: Identifiable, Equatable {
        let id = UUID()
        var letter: Character
        var app: String
    }

    var body: some View {
        EverydayToggleRow(icon: "a.square", tint: .teal, title: Self.title, detail: Self.detail, key: AppKeysSettings.enabledKey, apply: { service.apply() }) {
            HubRowShell(icon: "command", tint: .teal, title: "Key", subtitle: "", indent: true) {
                AOMPopUp("", selection: $modifier, fills: true) {
                    ForEach(AppKeysModifier.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .labelsHidden().frame(width: AOMFeatureSize.keyPicker).accessibilityLabel("Key held with the letter")
            }
            HubRowShell(icon: "textformat", tint: .teal, title: "First letter of running apps",
                        subtitle: "카카오톡 answers to K and ㅋ; the same letter again goes to the next app", indent: true, onLabelTap: { byName.toggle() }) {
                Toggle("", isOn: $byName).labelsHidden().toggleStyle(AOMRowSwitchStyle()).accessibilityLabel("First letter of running apps")
            }
            letters
            if service.isTaken {
                AOMNotice(.warning, "\(modifier.title) does something else already", detail: "It is the Hyper key, remapped, or switches input sources.") {
                    Button("Use \(other.title)") { modifier = other }
                }
                .padding(AOMSpace.x2)
            }
        }
        .onChange(of: modifier) { _, value in AppKeysSettings.modifier = value; service.apply() }
        .onChange(of: byName) { _, value in AppKeysSettings.byName = value; service.apply() }
        .onChange(of: fixed) { _, value in
            AppKeysSettings.fixed = Dictionary(value.filter { !$0.app.isEmpty }.map { ($0.letter, $0.app) }, uniquingKeysWith: { first, _ in first })
            service.apply()
        }
    }

    private var other: AppKeysModifier { modifier == .rightCommand ? .rightOption : .rightCommand }

    private var letters: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x1) {
            ForEach($fixed) { $item in
                HStack(spacing: AOMSpace.x2) {
                    AOMPopUp("", selection: $item.letter) {
                        ForEach(free(with: item.letter), id: \.self) { Text(String($0)).tag($0) }
                    }
                    .labelsHidden().fixedSize().accessibilityLabel("Letter")
                    AOMAppField("", none: "Choose an App", bundleID: $item.app)
                    Spacer(minLength: AOMSpace.x2)
                    AOMIconButton("minus.circle", label: "Remove \(String(item.letter))") { fixed.removeAll { $0.id == item.id } }
                }
            }
            Button("Add Letter") { if let next = free(with: nil).first { fixed.append(Fixed(letter: next, app: "")) } }
                .buttonStyle(AOMSoftButtonStyle()).controlSize(.small)
                .disabled(fixed.count >= 26)
                .help("A letter that always opens the same app, also when it isn't running")
        }
        .padding(.leading, AOMSpace.rowInset + AOMSpace.x5)
        .padding(.trailing, AOMSpace.rowInset)
        .padding(.vertical, AOMSpace.x2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) { AOMRowDivider(inset: AOMSpace.rowInset + AOMSpace.x5) }
    }

    private func free(with letter: Character?) -> [Character] {
        let used = Set(fixed.map(\.letter)).subtracting(letter.map { [$0] } ?? [])
        return AppKeys.codes.keys.filter { !used.contains($0) }.sorted()
    }
}
