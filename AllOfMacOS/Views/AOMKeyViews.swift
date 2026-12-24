import AOMCore
import AppKit
import Combine
import SwiftUI

/// 9.3 (U8): says when a key of AOM's was changed, wherever it was.
@MainActor
final class AOMKeyChanges: ObservableObject {
    static let shared = AOMKeyChanges()
    @Published private(set) var revision = 0
    private var observers: [NSObjectProtocol] = []
    private var automations: AnyCancellable?

    init() {
        // 9.3.1: an automation's key as well. Settings went on naming one that
        // had been changed or deleted since as the other use of a key.
        automations = AppState.current?.$currentPreset
            .map { AOMKey.automationKeys($0.triggers) }
            .removeDuplicates()
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.changed() }
        for name in [CaptureShortcuts.didChange, ClipboardShortcuts.didChange] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.changed() }
            })
        }
    }

    func changed() { revision &+= 1 }
}

/// The one recorder for a key of AOM's: press it, then the new keys. A key that
/// is taken is refused with who has it. Four pages had one of their own, and two
/// of them took a key another page had.
struct AOMKeyRecorder: View {
    let key: AOMKey
    /// So the caps follow a key that is changed elsewhere.
    @ObservedObject private var changes = AOMKeyChanges.shared
    @State private var isRecording = false
    @State private var refusal: String?
    @State private var monitor: Any?

    var body: some View {
        let shortcut = key.shortcut
        VStack(alignment: .trailing, spacing: AOMSpace.x0_5) {
            HStack(spacing: AOMSpace.x2) {
                Button { if isRecording { stop() } else { start() } } label: {
                    if isRecording {
                        well(Text("Type shortcut…").aomText(AOMFont.caption.weight(.medium), AOMColor.accent), active: true)
                    } else if let shortcut {
                        AOMShortcutKeys(shortcut: shortcut)
                    } else {
                        well(Text("Record Shortcut").aomText(AOMFont.caption, AOMColor.textGuide), active: false)
                    }
                }
                .buttonStyle(.plain)
                .help(isRecording ? "Press the new shortcut, or Escape to cancel" : "Click to record a new shortcut")
                .accessibilityLabel(isRecording ? "Stop recording" : "Shortcut for \(key.title)")
                .accessibilityValue(shortcut?.displayString ?? "None")
                if !isRecording, shortcut != nil {
                    Button { try? key.set(nil) } label: {
                        Image(systemName: "xmark.circle.fill").aomText(AOMFont.callout, AOMColor.textSecondary)
                    }
                    .buttonStyle(.plain)
                    .help("Clear Shortcut")
                    .accessibilityLabel("Clear the \(key.title) shortcut")
                }
            }
            if let refusal {
                Label(refusal, systemImage: "exclamationmark.circle")
                    .aomText(AOMFont.caption, AOMColor.warningText)
                    .accessibilityAddTraits(.updatesFrequently)
            }
        }
        // 9.3.1: while it listens no key of AOM's works in any app, so it ends
        // when its window loses the keys (another app, another window, a close).
        // Left on, every shortcut was dead until someone came back to it.
        .background {
            if isRecording {
                Color.clear.accessibilityHidden(true)
                    .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in stop() }
            }
        }
        .onDisappear { stop() }
    }

    private func well(_ text: some View, active: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous)
        return text
            .padding(.horizontal, AOMSpace.x2)
            .padding(.vertical, AOMSpace.x1)
            .background(shape.fill(active ? AnyShapeStyle(AOMColor.accent.opacity(0.12)) : AnyShapeStyle(AOMColor.track)))
            .overlay { if active { shape.strokeBorder(AOMColor.accent, lineWidth: 1.5) } }
    }

    private func start() {
        // Another recorder that still listens stops first.
        Self.stopOther?()
        Self.stopOther = { stop() }
        (isRecording, refusal) = (true, nil)
        // A key that works now has to arrive here.
        PaletteHotkeyStore.shared.suspend()
        KeyboardMonitor.beginShortcutRecording()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard !event.isARepeat else { return nil }
            // Without the fn an arrow brings along: ⌃⌥←, not ⌃⌥fn← (9.3.1).
            take(QuickCommandPalette.pressedKeys(event.keyCode, event.modifierFlags))
            return nil
        }
    }

    @MainActor private static var stopOther: (() -> Void)?

    private func take(_ shortcut: KeyboardShortcut) {
        switch Self.answer(to: shortcut, owners: { AOMKey.owners(of: $0, except: key) }) {
        case .cancel: stop()
        case .clear: try? key.set(nil); stop()
        case .wait: break
        case .refuse(let reason): refusal = reason
        case .take:
            stop()
            do { try key.set(shortcut) } catch { refusal = "\(shortcut.displayString): \(error.localizedDescription)" }
        }
    }

    enum Answer: Equatable { case cancel, clear, wait, refuse(String), take }

    /// Pure: what a press while recording does.
    static func answer(to shortcut: KeyboardShortcut, owners: (KeyboardShortcut) -> [String]) -> Answer {
        if shortcut.keyCode == 53 { return .cancel }
        if shortcut.modifiers.subtracting(.function).isEmpty { return shortcut.keyCode == 51 || shortcut.keyCode == 117 ? .clear : .wait }
        if let reason = shortcut.typingRefusal { return .refuse(reason) }
        let taken = owners(shortcut)
        return taken.isEmpty ? .take : .refuse("\(shortcut.displayString) is in use: \(taken.formatted(.list(type: .and))).")
    }

    private func stop() {
        guard isRecording else { return }
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        (isRecording, refusal) = (false, nil)
        Self.stopOther = nil
        KeyboardMonitor.endShortcutRecording()
        PaletteHotkeyStore.shared.resume()
    }
}

/// The keys that do more than one thing, each with its recorders, on top of the
/// shortcuts. Nothing while there are none.
struct AOMKeyOverlapsSection: View {
    @ObservedObject private var changes = AOMKeyChanges.shared

    var body: some View {
        let overlaps = AOMKey.overlaps()
        if !overlaps.isEmpty {
            AOMSection("Used More Than Once", detail: AOMKeyOverlapsRow.line(set: nil, overlaps: overlaps.count),
                       footer: "Only one of them answers. Give the others new keys here.") {
                ForEach(overlaps) { overlap in
                    ForEach(overlap.keys) { key in
                        AOMSettingRow(key.title, detail: "Shares \(overlap.shortcut.displayString) with \(Self.rest(of: overlap, except: key))") {
                            if key.isRecorded { AOMKeyRecorder(key: key) } else { AOMShortcutKeys(shortcut: overlap.shortcut) }
                        }
                    }
                }
            }
        }
    }

    @MainActor static func rest(of overlap: AOMKey.Overlap, except key: AOMKey) -> String {
        (overlap.keys.filter { $0 != key }.map(\.title) + overlap.others).formatted(.list(type: .and))
    }
}

/// On Settings' first page: how many keys are set, and how many do two things.
struct AOMKeyOverlapsRow: View {
    @ObservedObject private var changes = AOMKeyChanges.shared

    static func line(set count: Int?, overlaps: Int) -> String {
        let twice = overlaps == 0 ? "none used twice" : "\(overlaps) used more than once"
        return count.map { "\($0) set, \(twice)" } ?? twice
    }

    var body: some View {
        let overlaps = AOMKey.overlaps().count
        HubRowShell(icon: "command", tint: .teal, title: "Shortcuts",
                    subtitle: Self.line(set: AOMKey.all.filter { $0.shortcut != nil }.count, overlaps: overlaps)) {
            HStack(spacing: AOMSpace.x2) {
                if overlaps > 0 {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(AOMColor.warningText).accessibilityHidden(true)
                }
                Button(overlaps > 0 ? "Fix…" : "Show…") { AOMSettingsLink.open(.shortcuts) }
            }
        }
    }
}

// MARK: - Hints

/// 9.3 (U8): the three to five keys that count where you are, at the foot of
/// the launcher, the shelf and the galleries. What is going on comes first.
struct AOMKeyHint: Identifiable, Equatable {
    let keys: String
    let title: String
    var id: String { keys + title }

    /// The keys of what goes on now, whatever window shows them.
    static func running(isRecording: Bool, isPaused: Bool, stack: Int, key: (AOMKey) -> String?) -> [AOMKeyHint] {
        func hint(_ of: AOMKey, _ title: String) -> AOMKeyHint? { key(of).map { AOMKeyHint(keys: $0, title: title) } }
        var hints: [AOMKeyHint?] = []
        if isRecording {
            hints += [hint(.capture(.recordScreen), "Stop Recording"), hint(.capture(.pauseRecording), isPaused ? "Resume Recording" : "Pause Recording")]
        }
        if stack > 0 { hints.append(hint(.clip(.next), "Paste Next of \(stack)")) }
        return hints.compactMap { $0 }
    }

    /// Five at most; those of the place give way.
    static func shown(_ running: [AOMKeyHint], _ usual: [AOMKeyHint], limit: Int = 5) -> [AOMKeyHint] {
        Array((running + usual).prefix(limit))
    }
}

/// The hints as a quiet line of key caps.
struct AOMKeyHints: View {
    let usual: [AOMKeyHint]
    var limit = 5
    @ObservedObject private var changes = AOMKeyChanges.shared
    @ObservedObject private var recording = AOMRunningKeys.shared

    init(_ usual: [AOMKeyHint], limit: Int = 5) { (self.usual, self.limit) = (usual, limit) }

    var body: some View {
        let running = recording.hints
        let hints = AOMKeyHint.shown(running, usual, limit: limit)
        ViewThatFits(in: .horizontal) {
            ForEach((1...max(hints.count, 1)).reversed(), id: \.self) { count in line(Array(hints.prefix(count))) }
        }
        .aomText(AOMFont.caption, AOMColor.textGuide)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(hints.map { "\($0.title), \($0.keys)" }.joined(separator: ". "))
    }

    private func line(_ hints: [AOMKeyHint]) -> some View {
        HStack(spacing: AOMSpace.x4) {
            ForEach(hints) { hint in
                HStack(spacing: AOMSpace.x1) {
                    AOMKeycap(text: hint.keys)
                    Text(hint.title)
                }
            }
        }
        .lineLimit(1)
        .fixedSize()
    }
}

/// Whether a recording or a paste stack is going on; asked only for the hints.
@MainActor
final class AOMRunningKeys: ObservableObject {
    static let shared = AOMRunningKeys()
    @Published private(set) var state = State()
    private var watch: Any?

    struct State: Equatable { var isRecording = false, isPaused = false, stack = 0 }

    init() {
        let recorder = ScreenRecordingService.shared
        watch = recorder.$isRecording.combineLatest(recorder.$isPaused, ClipboardPanelController.shared.state.$stack)
            .map { State(isRecording: $0, isPaused: $1, stack: $2.count) }
            .removeDuplicates()
            .sink { [weak self] now in self?.state = now }
    }

    var hints: [AOMKeyHint] {
        AOMKeyHint.running(isRecording: state.isRecording, isPaused: state.isPaused, stack: state.stack) { $0.keys }
    }
}
