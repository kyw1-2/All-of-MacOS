import AppKit
import SwiftUI

/// Two enabled assignments to the same input at the same priority are
/// worth showing together. A global fallback, an app override and an
/// exact modifier override are different priorities, not duplicates.
struct AutomationInputIndex {
    private struct Key: Hashable {
        let group: UUID?
        let bundle: String?
        let input: TriggerInput
        let modifiers: UInt?
        let phase: KeyboardPhase?
        let presses: Int?

        init(_ trigger: Trigger) {
            group = trigger.activationGroupID
            bundle = trigger.activationGroupID == nil && trigger.appBundleID?.isEmpty == false ? trigger.appBundleID : nil
            if case .mouseButton(let legacy) = trigger.input {
                input = .mouse(MouseTriggerSpec(legacy: legacy))
            } else {
                input = trigger.input
            }
            modifiers = trigger.requiredModifiers.map { $0 & TriggerResolver.modifierMask }
            if case .keyboardShortcut = trigger.input {
                phase = trigger.keyboardPhase
                presses = trigger.pressCount
            } else {
                phase = nil
                presses = nil
            }
        }
    }

    private let buckets: [Key: [Trigger]]
    /// 7.37 (D1): the names of inputs more than one automation uses, on or
    /// off. Their older runs were recorded by that name only, so they are no
    /// single automation's.
    let sharedNames: Set<String>

    init(_ triggers: [Trigger]) {
        buckets = Dictionary(grouping: triggers.filter(\.isEnabled), by: Key.init)
        var seen = Set<String>()
        sharedNames = Set(triggers.map(\.input.displayName).filter { !seen.insert($0).inserted })
    }

    func shared(_ trigger: Trigger) -> Bool {
        trigger.isEnabled && (buckets[Key(trigger)]?.count ?? 0) > 1
    }

    func others(_ trigger: Trigger) -> [Trigger] {
        guard trigger.isEnabled else { return [] }
        return buckets[Key(trigger)]?.filter { $0.id != trigger.id } ?? []
    }
}

/// Reuse the shortcut recorder for a bounded, one-shot comparison. This
/// view has no trigger binding and no path to the action executor.
struct AutomationShortcutCheck: View {
    @ObservedObject var monitor: KeyboardMonitor
    let expected: KeyboardShortcut
    @Environment(\.dismiss) private var dismiss
    @State private var captured: KeyboardShortcut?
    @State private var attempt = 0
    @State private var waiting = false
    @State private var timedOut = false

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x4) {
            Text("Check Shortcut").font(AOMFont.pageTitle).accessibilityAddTraits(.isHeader)
            HStack {
                Text("Expected").foregroundStyle(AOMColor.textGuide)
                AOMShortcutKeys(shortcut: expected)
            }
            if let captured {
                HStack {
                    let matched = captured == expected
                    Label(matched ? "Matches" : "Different shortcut",
                          systemImage: matched ? "checkmark.circle" : "arrow.left.arrow.right")
                    AOMShortcutKeys(shortcut: captured)
                }
            } else if waiting {
                Label("Press the keys within five seconds. Esc cancels.", systemImage: "keyboard")
            } else {
                Text(timedOut ? "No shortcut detected." : "Checks the keys once without running the steps.")
                    .foregroundStyle(AOMColor.textGuide)
            }
            HStack {
                Spacer()
                Button("Close") { stop(); dismiss() }.keyboardShortcut(.cancelAction)
                Button(attempt == 0 ? "Check Keys" : "Try Again") { start() }.aomPrimaryButton()
                    .disabled(monitor.isMonitoring || waiting)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(AOMSpace.x6)
        .frame(width: 400)
        .task(id: attempt) {
            guard waiting else { return }
            do { try await Task.sleep(for: .seconds(5)) } catch { return }
            guard waiting else { return }
            timedOut = true
            stop()
        }
        .onChange(of: monitor.isMonitoring) { _, recording in if !recording { waiting = false } }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in stop() }
        .onDisappear { stop() }
    }

    private func start() {
        guard !monitor.isMonitoring else { return }
        captured = nil
        timedOut = false
        waiting = true
        attempt += 1
        monitor.startRecording { shortcut in
            captured = shortcut
            waiting = false
        }
    }

    private func stop() {
        guard waiting else { return }
        waiting = false
        monitor.stopRecording()
    }
}
