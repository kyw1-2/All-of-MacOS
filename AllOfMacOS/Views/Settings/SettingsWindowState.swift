import AOMCore
import Combine
import SwiftUI

/// What the Settings window makes once and keeps: its rows, and the sheet one
/// of them has open. 9.2 (re-review 15-11): as the window opened, the rows
/// were made in its body and once more when it had appeared.
@MainActor
final class SettingsRows: ObservableObject {
    @Published var sheet: AdvancedSheet?
    @Published private(set) var index = SettingsSearch.WindowIndex([])
    private(set) var items: [SettingItem] = []

    init() { make() }

    /// Again when the language changes: the rows hold their words.
    func make() {
        let sheet = Binding<AdvancedSheet?>(get: { [weak self] in self?.sheet }, set: { [weak self] in self?.sheet = $0 })
        items = SettingsCatalog.items(sheet: sheet)
        index = SettingsSearch.WindowIndex(items)
    }
}

/// "Saved" in the window's bar for a moment after a change. A view of its own
/// (9.2, re-review 15-8): as part of the window it had all of Settings drawn
/// again, twice, for every step of a slider.
struct SettingsSavedMark: View {
    @StateObject private var flash = SettingsSavedFlash()

    var body: some View {
        if flash.isOn {
            Label("Saved", systemImage: "checkmark.circle.fill")
                .labelStyle(.titleAndIcon)
                .aomText(AOMFont.caption.weight(.medium), AOMColor.successText)
                .transition(.opacity)
                .accessibilityLabel("Settings saved")
        }
    }
}

@MainActor
final class SettingsSavedFlash: ObservableObject {
    @Published private(set) var isOn = false
    private var changes: AnyCancellable?
    private var rest: Task<Void, Never>?
    private let time: Duration

    init(shownFor time: Duration = .seconds(1.4)) {
        self.time = time
        changes = NotificationCenter.default.publisher(for: .aomSettingChanged)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.show() } }
    }

    private func show() {
        rest?.cancel()
        if !isOn { withAnimation(AOMMotion.resolve(.easeOut(duration: 0.15))) { isOn = true } }
        rest = Task { [weak self, time] in
            do { try await Task.sleep(for: time) } catch { return }
            withAnimation(AOMMotion.resolve(.easeIn(duration: 0.2))) { self?.isOn = false }
        }
    }
}
