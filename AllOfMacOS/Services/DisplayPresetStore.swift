import AOMCore
import AppKit
import CoreGraphics

/// 8.11 (spec U-01): named display presets ("Desk", "Café") in
/// `~/Library/Application Support/AllOfMacOS/display-presets.json`. Saving
/// records each connected display's mode and, if asked, its brightness.
/// Applying matches the modes on offer now and goes through the same
/// 15-second Keep or Revert card as any other mode change; a display that
/// isn't connected is skipped and said so. Arrangement and rotation are not
/// part of a preset yet.
@MainActor
final class DisplayPresetStore: ObservableObject {
    static let shared = DisplayPresetStore()

    @Published private(set) var gallery = DisplayPresetGallery()
    /// A damaged file is reported and never overwritten.
    @Published private(set) var loadError: String?
    private let url: URL
    private var loaded = false

    init(url: URL = AOMSupportDirectory.root.appendingPathComponent("display-presets.json")) {
        self.url = url
    }

    func load() {
        guard !loaded else { return }
        loaded = true
        do {
            gallery = try DisplayPresetGallery.load(from: url)
            loadError = nil
        } catch {
            loadError = "Display presets couldn’t be read. The file was left as it is."
        }
    }

    var presets: [DisplayPreset] { load(); return gallery.presets }

    private static func fingerprint(_ mode: DisplayModeOption) -> DisplayModeFingerprint {
        DisplayModeFingerprint(pointWidth: mode.pointWidth, pointHeight: mode.pointHeight,
                               pixelWidth: mode.pixelWidth, pixelHeight: mode.pixelHeight, refreshRate: mode.refreshRate)
    }

    /// What "Save" would record right now.
    static func snapshot(includeBrightness: Bool) -> [String: DisplayPresetEntry] {
        var entries: [String: DisplayPresetEntry] = [:]
        for display in DisplayControlService.displays() {
            guard let mode = DisplayControlService.currentMode(display.displayID) else { continue }
            let brightness = includeBrightness ? DisplayControlService.combinedBrightness(display.displayID).map(Double.init) : nil
            entries[display.id] = DisplayPresetEntry(name: display.name, mode: fingerprint(mode), brightness: brightness)
        }
        return entries
    }

    @discardableResult
    func save(name: String, includeBrightness: Bool) -> String {
        load()
        guard loadError == nil else { return loadError ?? "" }
        var next = gallery
        do {
            try next.upsert(name: name, displays: Self.snapshot(includeBrightness: includeBrightness))
            try next.save(to: url)
            gallery = next
            let count = next.preset(named: name)?.displays.count ?? 0
            return "Saved “\(name.trimmingCharacters(in: .whitespacesAndNewlines))” for \(count == 1 ? "1 display" : "\(count) displays")"
        } catch DisplayPresetGallery.GalleryError.nameEmpty {
            return "Give the preset a name"
        } catch DisplayPresetGallery.GalleryError.full {
            return "There are \(DisplayPresetGallery.limit) presets. Delete one first."
        } catch DisplayPresetGallery.GalleryError.nothingToSave {
            return "No display could be read"
        } catch {
            return "The preset couldn’t be saved"
        }
    }

    /// False: it is still there (9.3.1: nobody was told).
    @discardableResult
    func delete(_ id: UUID) -> Bool {
        load()
        var next = gallery
        guard next.remove(id: id), (try? next.save(to: url)) != nil else { return false }
        gallery = next
        return true
    }

    /// Applies a preset. Each mode change joins the one Keep or Revert card.
    /// Returns the sentence for the HUD.
    @discardableResult
    func apply(_ preset: DisplayPreset) -> String {
        let displays = DisplayControlService.displays()
        var available: [String: [DisplayModeFingerprint]] = [:]
        for display in displays {
            available[display.id] = DisplayControlService.modes(display.displayID).map(Self.fingerprint)
        }
        let plan = DisplayPresetPlanner.plan(preset, connected: displays.map(\.id), available: available)
        guard plan.canApply else {
            return plan.issueSummary.map { "Nothing applied: \($0)" } ?? "Nothing to apply"
        }
        var failed: [String] = []
        var brightnessFailed: [String] = []
        for update in plan.updates {
            guard let display = displays.first(where: { $0.id == update.uuid }) else { continue }
            let current = DisplayControlService.currentMode(display.displayID).map(Self.fingerprint)
            if current?.matches(update.mode) != true {
                let ok = DisplayModeConfirmation.shared.apply(display.displayID, pointWidth: update.mode.pointWidth,
                                                              pointHeight: update.mode.pointHeight,
                                                              refreshRate: update.mode.refreshRate, hiDPI: update.mode.isHiDPI)
                if !ok { failed.append(display.name) }
            }
            if let level = update.brightness,
               !DisplayControlService.setCombinedBrightness(display.displayID, Float(level)) {
                brightnessFailed.append(display.name)
            }
        }
        var parts = ["“\(preset.trimmedName)” applied"]
        if !failed.isEmpty { parts.append("mode not set on \(failed.joined(separator: ", "))") }
        if !brightnessFailed.isEmpty { parts.append("brightness not set on \(brightnessFailed.joined(separator: ", "))") }
        if let skipped = plan.issueSummary { parts.append(skipped) }
        return parts.joined(separator: "; ")
    }
}
