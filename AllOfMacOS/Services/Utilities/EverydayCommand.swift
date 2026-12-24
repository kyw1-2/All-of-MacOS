import AOMCore
import AppKit

/// 9.4: the everyday tools that are started: rows of the launcher, each with
/// a key of its own that also works without it (`PaletteHotkeyStore`).
enum EverydayCommand: String, CaseIterable, Identifiable {
    case stashWindow, reopenLast

    static let prefix = "everyday."
    var id: String { rawValue }
    var itemID: String { Self.prefix + rawValue }

    init?(itemID: String) {
        guard itemID.hasPrefix(Self.prefix) else { return nil }
        self.init(rawValue: String(itemID.dropFirst(Self.prefix.count)))
    }

    var title: String {
        switch self {
        case .stashWindow: "Stash Window at the Edge"
        case .reopenLast: "Reopen Last Closed"
        }
    }

    /// The launcher's second line.
    var detail: String {
        switch self {
        case .stashWindow: "The window in front slides behind the side of the screen; again to bring it back · 창을 옆에 숨기기"
        case .reopenLast: "The window or app you closed last; again for the one before · 방금 닫은 것 다시 열기"
        }
    }

    var symbol: String {
        switch self {
        case .stashWindow: "sidebar.squares.right"
        case .reopenLast: "arrow.uturn.backward"
        }
    }

    var keywords: String {
        switch self {
        case .stashWindow: "stash hide window edge side slide park tuck 창 숨기기 옆 가장자리 치우기 넣어두기"
        case .reopenLast: "reopen undo close closed window app document folder restore 다시 열기 닫은 창 되살리기 복구"
        }
    }

    /// Given to it when its tool is turned on, unless it is taken.
    private var usualKey: KeyboardShortcut? {
        switch self {
        // ⌃⌥⌘H: beside ⌘H, which hides the whole app.
        case .stashWindow: KeyboardShortcut(keyCode: 4, modifiers: [.command, .option, .control])
        // ⌥⇧⌘T: ⇧⌘T is the browsers' own, for tabs.
        case .reopenLast: KeyboardShortcut(keyCode: 17, modifiers: [.command, .option, .shift])
        }
    }

    @MainActor func run() {
        switch self {
        case .stashWindow: WindowStash.shared.toggleFront()
        case .reopenLast: ClosedThingsWatcher.shared.reopenLast()
        }
    }

    /// Its tool is turned on: the launcher lists no others.
    var isOn: Bool {
        switch self {
        case .stashWindow: EverydaySettings.stashes
        case .reopenLast: EverydaySettings.reopens
        }
    }

    @MainActor func giveUsualKey() {
        let key = AOMKey.row(itemID)
        guard !PresetManager.isUIPreview, let usualKey, key.shortcut == nil, AOMKey.owners(of: usualKey, except: key).isEmpty else { return }
        try? key.set(usualKey)
    }
}
