import SwiftUI

/// The slider may follow the user's hand. Only a readback can change the
/// confirmed mute state. One writer survives the row disappearing/reappearing.
@MainActor
final class AudioAlertVolume: ObservableObject {
    static let shared = AudioAlertVolume { requested in
        guard !PresetManager.isUIPreview, !PresetManager.isRunningTests else { return nil }
        if let requested { return await AudioOutputService.setSystemAlertVolume(percent: requested) }
        return await AudioOutputService.loadSystemAlertVolumePercent()
    }

    enum State: Equatable {
        case reading, unavailable, ready(Int), applying(Int), unconfirmed
    }

    @Published private(set) var state: State = .reading
    private var previousLevel: Int?
    private var readID = 0
    private let readback: @MainActor (Int?) async -> Double?

    init(readback: @escaping @MainActor (Int?) async -> Double?) {
        self.readback = readback
    }

    var applying: Bool {
        if case .applying = state { return true }
        return false
    }

    /// If alerts were already silent when first seen, the slider is how the
    /// user chooses a new level. Never unmute to an invented percentage.
    var muteTarget: Int? {
        guard case let .ready(level) = state else { return nil }
        return level == 0 ? previousLevel : 0
    }

    /// A menu can outlive the row state that supplied its title. A stale
    /// "Mute" must never turn into "Unmute" (or use a new restore level).
    @discardableResult
    func applyMuteTarget(_ expected: Int?) -> Task<Void, Never>? {
        guard let expected, expected == muteTarget else { return nil }
        return set(Double(expected))
    }

    func refresh() async {
        guard !applying else { return }
        readID &+= 1
        let id = readID
        state = .reading
        let value = await readback(nil)
        guard id == readID else { return }
        guard let value, value.isFinite, (0...100).contains(value) else {
            state = .unavailable
            return
        }
        confirm(Int(value.rounded()))
    }

    /// The applying value is also the single pending slot. No backlog of
    /// AppleScripts and no superseded callback can rewind a newer gesture.
    @discardableResult
    func set(_ percent: Double) -> Task<Void, Never>? {
        guard percent.isFinite, (0...100).contains(percent) else { return nil }
        let target = Int(percent.rounded())
        switch state {
        case .ready(let current):
            guard current != target else { return nil }
        case .applying(let pending):
            if pending != target { state = .applying(target) }
            return nil
        default:
            return nil
        }
        state = .applying(target)
        return Task {
            while case let .applying(requested) = state {
                let actual = await readback(requested)
                guard state == .applying(requested) else { continue }
                guard actual == Double(requested) else {
                    state = .unconfirmed
                    return
                }
                confirm(requested)
            }
        }
    }

    private func confirm(_ value: Int) {
        if value > 0 { previousLevel = value }
        state = .ready(value)
    }
}
