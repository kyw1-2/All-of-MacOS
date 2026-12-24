import AOMCore
import SwiftUI

/// The switch of an everyday tool, and the key that runs it.
struct EverydayToggleRow<Options: View>: View {
    let icon: String
    let tint: Color
    let title: String
    let detail: String
    let key: String
    var command: EverydayCommand?
    let apply: () -> Void
    @ViewBuilder var options: Options
    @State private var isOn: Bool

    init(icon: String, tint: Color, title: String, detail: String, key: String, command: EverydayCommand? = nil,
         apply: @escaping () -> Void = {}, @ViewBuilder options: () -> Options) {
        self.icon = icon
        self.tint = tint
        self.title = title
        self.detail = detail
        self.key = key
        self.command = command
        self.apply = apply
        self.options = options()
        _isOn = State(initialValue: UserDefaults.standard.bool(forKey: key))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HubRowShell(icon: icon, tint: tint, title: title, subtitle: detail, onLabelTap: { isOn.toggle() }) {
                Toggle("", isOn: $isOn).labelsHidden().toggleStyle(AOMRowSwitchStyle()).accessibilityLabel(title)
            }
            if isOn {
                if let command {
                    HubRowShell(icon: "command", tint: tint, title: "Shortcut", subtitle: "", indent: true) {
                        AOMKeyRecorder(key: .row(command.itemID))
                    }
                }
                options
            }
        }
        .onChange(of: isOn) { _, value in
            UserDefaults.standard.set(value, forKey: key)
            guard !PresetManager.isUIPreview else { return }
            if value { command?.giveUsualKey() }
            apply()
        }
    }
}

extension EverydayToggleRow where Options == EmptyView {
    init(icon: String, tint: Color, title: String, detail: String, key: String, command: EverydayCommand? = nil, apply: @escaping () -> Void = {}) {
        self.init(icon: icon, tint: tint, title: title, detail: detail, key: key, command: command, apply: apply) { EmptyView() }
    }
}

/// Settings › Windows › "Reopen what you closed", with the last few.
struct ReopenClosedRow: View {
    static let title = "Reopen what you closed"
    static let detail = "One key opens the last window with a file or folder, or the last app you quit"
    @ObservedObject private var watcher = ClosedThingsWatcher.shared

    var body: some View {
        EverydayToggleRow(icon: "arrow.uturn.backward", tint: .orange, title: Self.title, detail: Self.detail, key: EverydaySettings.reopensKey,
                          command: .reopenLast, apply: { watcher.apply() }) {
            if !watcher.closed.things.isEmpty { list }
        }
        .onAppear { watcher.showPreviewSample() }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x1) {
            ForEach(watcher.closed.things.prefix(5)) { thing in
                HStack(spacing: AOMSpace.x2) {
                    Image(nsImage: AOMIconCache.file(thing.isApp ? thing.app.url.path : thing.documents.first?.path ?? thing.app.url.path))
                        .resizable().frame(width: AOMIcon.row, height: AOMIcon.row).accessibilityHidden(true)
                    Text(thing.title).aomText(AOMFont.callout, AOMColor.text).lineLimit(1).truncationMode(.middle)
                    Text(thing.detail).aomText(AOMFont.caption, AOMColor.textGuide).lineLimit(1)
                    Spacer(minLength: AOMSpace.x2)
                    AOMIconButton("arrow.uturn.backward", label: "Reopen \(thing.title)") { watcher.reopen(thing.id) }
                }
            }
            Button("Forget All") { watcher.forgetAll() }.buttonStyle(AOMSoftButtonStyle()).controlSize(.small)
                .padding(.top, AOMSpace.x1)
        }
        .padding(.leading, AOMSpace.rowInset + AOMSpace.x5)
        .padding(.trailing, AOMSpace.rowInset)
        .padding(.vertical, AOMSpace.x2)
        .overlay(alignment: .top) { AOMRowDivider(inset: AOMSpace.rowInset + AOMSpace.x5) }
    }
}

struct FinderPicturesRow: View {
    static let title = "Paste pictures as files"
    static let detail = "⌘V in Finder saves a copied picture in the folder in front"

    var body: some View {
        EverydayToggleRow(icon: "photo.badge.plus", tint: .blue, title: Self.title, detail: Self.detail, key: EverydaySettings.finderPicturesKey,
                          apply: { FinderPictures.shared.apply() })
    }
}

/// Settings › Windows › "Stash windows at the edge", with those that are away.
struct StashWindowsRow: View {
    static let title = "Stash windows at the edge"
    static let detail = "One key slides the front window aside; rest the pointer at that edge to see it"
    @ObservedObject private var stash = WindowStash.shared

    var body: some View {
        EverydayToggleRow(icon: "sidebar.squares.right", tint: .indigo, title: Self.title, detail: Self.detail, key: EverydaySettings.stashesKey,
                          command: .stashWindow, apply: { EverydayUtilities.apply() }) {
            if !stash.items.isEmpty {
                VStack(alignment: .leading, spacing: AOMSpace.x1) {
                    ForEach(stash.items) { item in
                        HStack(spacing: AOMSpace.x2) {
                            Text(item.title.isEmpty ? item.appName : item.title).aomText(AOMFont.callout, AOMColor.text).lineLimit(1).truncationMode(.middle)
                            Text(item.side == .left ? "Left edge" : "Right edge").aomText(AOMFont.caption, AOMColor.textGuide)
                            Spacer(minLength: AOMSpace.x2)
                            Button("Bring Back") { stash.takeBack(item.id) }.buttonStyle(AOMSoftButtonStyle()).controlSize(.small)
                        }
                    }
                }
                .padding(.leading, AOMSpace.rowInset + AOMSpace.x5)
                .padding(.trailing, AOMSpace.rowInset)
                .padding(.vertical, AOMSpace.x2)
                .overlay(alignment: .top) { AOMRowDivider(inset: AOMSpace.rowInset + AOMSpace.x5) }
            }
        }
    }
}
