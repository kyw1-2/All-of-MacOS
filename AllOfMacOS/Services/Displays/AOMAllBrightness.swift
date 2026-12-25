import AOMCore
import AppKit

/// 9.5: the brightness of every display under one slider: in the menu bar
/// panel, in the Displays menu and on System Tools › Displays. Read when one of
/// them appears; nothing follows it in between.
@MainActor
final class AOMAllBrightness: ObservableObject {
    static let shared = AOMAllBrightness()

    /// 0 to 1; nil where no display takes a brightness.
    @Published private(set) var level: Double?
    @Published private(set) var count = 0
    private var displays: [DisplayTarget] = []
    /// Each one's level as the hand took the slider.
    private var from: [Double] = []

    var figure: String { level.map { "\(Int(($0 * 100).rounded()))%" } ?? "Not available" }

    func read() {
        guard !PresetManager.isUIPreview, !PresetManager.isRunningTests else { (level, count) = (0.62, 2); return }
        let all = DisplayControlService.displays().compactMap { display in
            DisplayControlService.combinedBrightness(display.displayID).map { (display, Double($0)) }
        }
        displays = all.map(\.0)
        from = all.map(\.1)
        count = all.count
        level = all.isEmpty ? nil : AllBrightness.level(of: from)
    }

    func set(_ value: Double) {
        guard level != nil else { return }
        level = value
        guard !PresetManager.isUIPreview, !PresetManager.isRunningTests else { return }
        // The monitors follow the built-in screen by themselves then.
        let follows = AOMExtras.isOn(.matchBrightness) && displays.contains(where: \.isBuiltIn)
        for (display, new) in zip(displays, AllBrightness.moved(from, to: value)) where !follows || display.isBuiltIn {
            guard DisplayControlService.displayUUID(display.displayID) == display.id else { continue }
            _ = DisplayControlService.setCombinedBrightness(display.displayID, Float(follows ? value : new))
        }
    }
}
