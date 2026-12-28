import AOMCore
import SwiftUI

/// 9.10: the Mac's own switches among the panel's tiles.
enum AOMPanelSwitch: String, CaseIterable, Sendable {
    case wifi, bluetooth, darkMode

    var title: String {
        switch self {
        case .wifi: "Wi-Fi"
        case .bluetooth: "Bluetooth"
        case .darkMode: "Dark"
        }
    }

    func symbol(isOn: Bool) -> String {
        switch self {
        case .wifi: isOn ? "wifi" : "wifi.slash"
        case .bluetooth: "dot.radiowaves.left.and.right"
        case .darkMode: "circle.lefthalf.filled"
        }
    }

    var refusal: String {
        switch self {
        case .wifi: "macOS didn't change the Wi-Fi power."
        case .bluetooth: "macOS didn't change the Bluetooth power."
        case .darkMode: "Allow AOM to control System Events in Privacy & Security › Automation."
        }
    }

    /// A Mac may have no Wi-Fi.
    var isMissing: Bool { self == .wifi && !PresetManager.isUIPreview && !PresetManager.isRunningTests && !SystemToolAvailability.hasWiFi }

    /// What macOS says now.
    var isOn: Bool {
        switch self {
        case .wifi: AOMRadios.wifiOn
        case .bluetooth: AOMRadios.bluetoothOn
        case .darkMode: UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
        }
    }
}

/// Asks macOS as a tile comes on the screen and after a press; nothing is
/// asked while the panel is closed. A tile shows what macOS says, not what
/// was pressed.
@MainActor
final class AOMPanelSwitches: ObservableObject {
    static let shared = AOMPanelSwitches()
    @Published private(set) var states: [AOMPanelSwitch: Bool] = [:]
    /// Pressed, and macOS hasn't said so yet.
    @Published private(set) var changing: Set<AOMPanelSwitch> = []
    private let isLive = !PresetManager.isUIPreview && !PresetManager.isRunningTests

    init() { if PresetManager.isUIPreview { states = [.wifi: true, .bluetooth: true, .darkMode: false] } }

    func read(_ which: AOMPanelSwitch) {
        guard isLive else { return }
        Task { [weak self] in
            let isOn = await Task.detached(priority: .userInitiated) { which.isOn }.value
            guard let self, !changing.contains(which), states[which] != isOn else { return }
            states[which] = isOn
        }
    }

    func toggle(_ which: AOMPanelSwitch) {
        guard isLive, let was = states[which], !changing.contains(which) else { return }
        changing.insert(which)
        switch which {
        case .darkMode:
            ActionExecutor.executeActions([TriggerAction(actionType: .toggleDarkMode)]) { ok in
                DispatchQueue.main.async { self.settle(which, wanted: !was, took: ok) }
            }
        case .wifi, .bluetooth:
            Task {
                // The radio's own call can take a second.
                let took = await Task.detached(priority: .userInitiated) {
                    which == .wifi ? AOMRadios.setWiFi(!was) == nil : AOMRadios.setBluetooth(!was)
                }.value
                self.settle(which, wanted: !was, took: took)
            }
        }
    }

    private func settle(_ which: AOMPanelSwitch, wanted: Bool, took: Bool) {
        Task {
            var isOn = !wanted
            if took {
                for wait in [100, 400, 1_200, 2_000] {
                    try? await Task.sleep(for: .milliseconds(wait))
                    isOn = await Task.detached { which.isOn }.value
                    if isOn == wanted { break }
                }
            }
            changing.remove(which)
            states[which] = isOn
            if isOn != wanted { GestureHUD.shared.show(title: which.title, detail: which.refusal, kind: .failure) }
        }
    }
}

struct AOMSwitchTileHost: View {
    let toggle: AOMPanelSwitch
    let spec: AOMTileSpec
    let editing: Bool
    let resize: () -> Void
    let remove: () -> Void
    let actions: () -> [AOMBarAction]
    @ObservedObject private var switches = AOMPanelSwitches.shared

    var body: some View {
        AOMTileView(spec: spec, state: Self.state(toggle, isOn: switches.states[toggle], isChanging: switches.changing.contains(toggle)) { switches.toggle(toggle) },
                    editing: editing, resize: resize, remove: remove, actions: actions)
            .onAppear { switches.read(toggle) }
    }

    /// `isOn` nil: not asked yet.
    static func state(_ toggle: AOMPanelSwitch, isOn: Bool?, isChanging: Bool = false, run: @escaping () -> Void) -> AOMTileState {
        if toggle.isMissing {
            return AOMTileState(title: toggle.title, subtitle: "This Mac has none", symbol: "wifi.slash", isOn: false, isEnabled: false, reason: "None", run: {})
        }
        let word = isChanging ? "Changing" : isOn.map { $0 ? "On" : "Off" } ?? "Reading"
        return AOMTileState(title: toggle.title, subtitle: word, symbol: toggle.symbol(isOn: isOn ?? true), isOn: isOn ?? false,
                            value: word, isEnabled: isOn != nil && !isChanging, run: run)
    }
}

/// Starts the saved plan, and opens Focus while one runs: a press never ends it.
struct AOMFocusTileHost: View {
    let spec: AOMTileSpec
    let editing: Bool
    let open: () -> Void
    let resize: () -> Void
    let remove: () -> Void
    let actions: () -> [AOMBarAction]
    @State private var revision = 0

    var body: some View {
        let focus = FocusSession.shared
        AOMTileView(spec: spec, state: Self.state(isRunning: focus.run != nil, awaitsNextRound: focus.awaitsNextRound, minutesLeft: focus.minutesLeft) {
            if focus.run == nil { focus.startPlan() } else if focus.awaitsNextRound { focus.startNextRound() } else { open() }
        }, editing: editing, resize: resize, remove: remove, actions: actions)
            .id(revision)
            .onReceive(NotificationCenter.default.publisher(for: FocusSession.didChange)) { _ in revision += 1 }
    }

    static func state(isRunning: Bool, awaitsNextRound: Bool, minutesLeft: Int?, run: @escaping () -> Void) -> AOMTileState {
        let word = !isRunning ? "Start" : awaitsNextRound ? "Next round" : minutesLeft.map { "\($0) min" } ?? "On"
        return AOMTileState(title: "Focus", subtitle: !isRunning ? "Start your plan" : word, symbol: isRunning ? "moon.fill" : "moon",
                            isOn: isRunning, value: word, run: run)
    }
}
