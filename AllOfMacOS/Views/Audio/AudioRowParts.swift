import AOMCore
import SwiftUI
import AppKit
import CoreAudio
import UniformTypeIdentifiers

enum AudioRowMetrics {
    /// Name + icon, route, three buttons, fader, percent and their insets.
    /// Even the 520 pt floating panel keeps a named output, not a mystery glyph.
    static let tableMinimum: CGFloat = 732
    /// Mute, Magic Boost and disclosure buttons: the icon-button hit width
    /// and a small control's height, so rows stay one control tall.
    static let buttonWidth = AOMIcon.hitArea
    static let buttonHeight: CGFloat = 22
    /// Boost and Effects in the table, as wide as the words over them.
    static let optionWidth: CGFloat = 44
    /// A row's volume slider grows between these widths.
    static let sliderMinWidth: CGFloat = 140
    static let sliderMaxWidth: CGFloat = 260
    static let compactSliderMinWidth: CGFloat = 64
    static let compactIdentityMinWidth: CGFloat = 112
    /// Includes the menu chevron and a full device name like USB Headphones.
    static let compactRouteWidth: CGFloat = 116
    /// Output and Input share one title width, so their device pickers line up.
    static let deviceTitleWidth = AOMSpace.x12
    /// An app's name column never narrows below this.
    static let nameMinWidth: CGFloat = 150
    /// 7.66: an app row's saved-output menu.
    static let routeWidth: CGFloat = 132
    /// The label column of an expanded row's settings ("Volume Overdrive" fits).
    static let panelLabelWidth: CGFloat = 112
    /// Magic Boost, its preset and the disclosure on the output and app rows.
    /// The input and sound-effect rows leave this much empty, so all sliders
    /// end in one column.
    static let boostColumnsWidth = buttonWidth * 2 + AudioBoostPresetPicker.menuWidth + AOMSpace.x3 * 2
}

extension View {
    /// One device or app row: row insets, 8 pt above and below, at least one
    /// standard row tall (3.3.5 had 4 pt).
    func audioRowPadding() -> some View {
        padding(.horizontal, AOMSpace.rowInset)
            .padding(.vertical, AOMSpace.x2)
            .frame(minHeight: AOMSize.rowStandard)
    }

    /// A row's volume slider.
    func audioRowSlider() -> some View {
        controlSize(.regular)
            .frame(minWidth: AudioRowMetrics.sliderMinWidth, maxWidth: AudioRowMetrics.sliderMaxWidth)
    }
}

// MARK: - Device rows

/// A row's leading symbol: 20 pt and monochrome, like every settings row.
struct DeviceGlyph: View {
    let symbol: String
    var body: some View {
        Image(systemName: symbol)
            .font(AOMFont.body)
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(AOMColor.textSecondary)
            .frame(width: AOMIcon.row, height: AOMIcon.row)
            .accessibilityHidden(true)
    }
}

/// A device row's title, on the same line as its picker.
struct DeviceTitle: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text)
            .aomText(AOMFont.body, AOMColor.text)
            .fixedSize()
            .frame(minWidth: AudioRowMetrics.deviceTitleWidth, alignment: .leading)
    }
}

/// The value after a row slider ("100%", "40% L").
struct RowValue: View {
    let text: String
    var tint: Color = AOMColor.textGuide
    var body: some View {
        Text(text)
            .aomText(AOMFont.caption.monospacedDigit(), tint)
            .lineLimit(1)
            .frame(width: AOMRowControlMetrics.valueWidth, alignment: .trailing)
    }
}

/// Keep the boost label and the unity detent outside the meter's paint area.
struct AudioVolumeValue: View {
    let label: String
    /// 9.4: the same in decibels.
    let decibels: String
    var compact = false

    var body: some View {
        VStack(alignment: .trailing, spacing: 0) {
            RowValue(text: label)
            if !compact { Text(decibels).aomText(AOMFont.caption.monospacedDigit(), AOMColor.textGuide).lineLimit(1).fixedSize() }
        }
        .accessibilityHidden(true)
    }
}

/// On macOS Slider(step:) draws a tick for *every* stop. At 134 pt the
/// 201 balance positions become a single black/white rectangle. Quantize
/// before the write, retaining the native slider, focus and drag tracking.
enum AudioAdjustmentScale {
    case appBalance, outputBalance, overdrive

    var bounds: ClosedRange<Double> {
        self == .overdrive ? 1...Double(AudioVolumeOverdrive.maximum) : -1...1
    }
    private var percentStep: Int { self == .appBalance ? 1 : 5 }

    func clamped(_ raw: Double) -> Double {
        let value = raw.isFinite ? raw : (self == .overdrive ? 1 : 0)
        return min(bounds.upperBound, max(bounds.lowerBound, value))
    }

    func snapped(_ raw: Double) -> Double {
        let steps = (clamped(raw) * 100 / Double(percentStep)).rounded()
        return steps * Double(percentStep) / 100
    }

    func adjacent(_ raw: Double, up: Bool) -> Double {
        // HAL can report a value between marks. The first press then moves
        // to the adjacent mark, never backwards or past it.
        let index = clamped(raw) * 100 / Double(percentStep)
        let exact = abs(index.rounded() - index) < 0.0001 ? index.rounded() : index
        let step = up ? exact.rounded(.down) + 1 : exact.rounded(.up) - 1
        return clamped(step * Double(percentStep) / 100)
    }

    func change(_ raw: Double, from previous: Double) -> Double? {
        guard raw.isFinite else { return nil }
        let next = snapped(raw)
        return abs(next - previous) > 0.00001 ? next : nil
    }
}

struct AudioAdjustmentSlider: View {
    @Environment(\.isEnabled) private var enabled
    let scale: AudioAdjustmentScale
    @Binding var value: Double
    var onEditingChanged: (Bool) -> Void = { _ in }

    var body: some View {
        Slider(value: Binding(get: { scale.clamped(value) }, set: apply),
               in: scale.bounds, onEditingChanged: onEditingChanged)
            .controlSize(.small)
            .onMoveCommand { direction in
                switch direction {
                case .left, .down: apply(scale.adjacent(value, up: false))
                case .right, .up: apply(scale.adjacent(value, up: true))
                default: break
                }
            }
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: apply(scale.adjacent(value, up: true))
                case .decrement: apply(scale.adjacent(value, up: false))
                @unknown default: break
                }
            }
    }

    private func apply(_ raw: Double) {
        if enabled, let next = scale.change(raw, from: value) { value = next }
    }
}

/// A row's mute button: the glyph turns red with a slash while muted.
struct MuteButton: View {
    let symbol: String
    let muted: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .foregroundStyle(muted ? AOMColor.danger : AOMColor.textSecondary)
                .frame(width: AudioRowMetrics.buttonWidth, height: AudioRowMetrics.buttonHeight)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
    }
}

/// Keeps a row without Magic Boost aligned with the rows that have it.
struct BoostColumnsPlaceholder: View {
    var body: some View {
        Color.clear
            .frame(width: AudioRowMetrics.boostColumnsWidth, height: 1)
            .accessibilityHidden(true)
    }
}
