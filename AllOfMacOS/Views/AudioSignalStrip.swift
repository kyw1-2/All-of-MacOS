import AOMCore
import SwiftUI

// 8.16 (feature spec N04): the signal path, read only. What the selected
// app's sound passes through, top to bottom as a channel strip reads (UAD
// and Logic inserts, Line 6 HX's dashed outline for a bypassed block,
// SoundSource and Audio Hijack chains). Each block says its state in a
// word and a border, never colour alone; a click goes to its control.

enum AudioSignalStrip {
    enum State: String, Equatable {
        /// In the path now: a solid border.
        case applied = "Applied"
        /// Kept for when mixing applies again: a dashed border.
        case saved = "Saved"
        /// Present but switched off or neutral: hatched and dim.
        case off = "Off"
        /// Skipped by the route (HomePod over AirPlay): hatched and dim.
        case bypassed = "Bypassed"
        /// This app has no settings of its own: a lock.
        case unavailable = "Unavailable"
    }

    enum Kind: String, CaseIterable, Equatable {
        case source, volume, boost, balance, equalizer, outputEffect, output

        var title: String {
            switch self {
            case .source: return "App"
            case .volume: return "Volume"
            case .boost: return "Boost"
            case .balance: return "Balance"
            case .equalizer: return "Equalizer"
            case .outputEffect: return "Output Effect"
            case .output: return "Output"
            }
        }

        /// The control a click goes to, by its row label in the inspector.
        var controlID: String? {
            switch self {
            case .boost: return "signal.Volume Overdrive"
            case .balance: return "signal.Balance"
            case .equalizer: return "signal.Equalizer"
            case .source, .volume, .outputEffect, .output: return nil
            }
        }
    }

    struct Block: Identifiable, Equatable {
        let kind: Kind
        let value: String
        let state: State
        var id: Kind { kind }
        /// The app and the output are the strip's ends: they carry no state word.
        var showsState: Bool { kind != .source && kind != .output }
    }

    struct Input: Equatable {
        var appName: String
        var mode: AudioMixPresentation.EffectMode
        var canInspect: Bool
        var volumePercent: Int
        var muted: Bool
        var overdrivePercent: Int
        var magicBoost: Bool
        var balanceLabel: String
        var balanceCentered: Bool
        var equalizer: String?
        var outputEffect: String?
        var outputName: String
    }

    /// The blocks in order. Settings that are neutral (balance centred, the
    /// equalizer off) are Off; the rest follow the path: Applied while mixing
    /// applies them, Saved while they wait, Bypassed on a HomePod route.
    static func blocks(_ input: Input) -> [Block] {
        let path: State
        if !input.canInspect { path = .unavailable }
        else {
            switch input.mode {
            case .applied: path = .applied
            case .saved: path = .saved
            case .bypassed: path = .bypassed
            }
        }
        func setting(_ active: Bool) -> State {
            guard path != .unavailable, path != .bypassed else { return path }
            return active ? path : .off
        }
        let boost = input.magicBoost ? "Magic Boost" : "\(input.overdrivePercent)%"
        return [
            Block(kind: .source, value: input.appName, state: path == .unavailable ? .unavailable : .applied),
            Block(kind: .volume, value: input.muted ? "Muted" : "\(input.volumePercent)%",
                  state: path == .bypassed ? .bypassed : path),
            Block(kind: .boost, value: boost, state: setting(input.magicBoost || input.overdrivePercent != 100)),
            Block(kind: .balance, value: input.balanceLabel, state: setting(!input.balanceCentered)),
            Block(kind: .equalizer, value: input.equalizer ?? "", state: setting(input.equalizer != nil)),
            Block(kind: .outputEffect, value: input.outputEffect ?? "None", state: setting(input.outputEffect != nil)),
            Block(kind: .output, value: input.outputName, state: .applied),
        ]
    }

    /// Shown under the strip when AOM is not in the path at all.
    static func note(_ input: Input) -> String? {
        guard input.canInspect else { return "This process has no settings of its own." }
        return input.mode == .applied ? nil : "Direct · effects not in path"
    }

    static func spoken(_ block: Block) -> String {
        ([block.kind.title, block.value] + (block.showsState ? [block.state.rawValue] : []))
            .filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

struct AudioSignalStripView: View {
    let input: AudioSignalStrip.Input
    var level: Float?
    let reveal: (String) -> Void

    var body: some View {
        let blocks = AudioSignalStrip.blocks(input)
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(blocks.enumerated()), id: \.element.id) { index, block in
                blockView(block)
                if index < blocks.count - 1 {
                    Image(systemName: "arrow.down").font(AOMFont.caption).foregroundStyle(AOMColor.textGuide)
                        .frame(maxWidth: .infinity).frame(height: AOMSpace.x3)
                        .accessibilityHidden(true)
                }
            }
            if let note = AudioSignalStrip.note(input) {
                Text(note).aomText(AOMFont.caption, AOMColor.textGuide).padding(.top, AOMSpace.x1)
            }
        }
        .padding(.horizontal, AOMSpace.rowInset)
        .padding(.vertical, AOMSpace.x1)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Signal path")
    }

    /// A block with a control is a button that goes to it; the rest are
    /// plain labels (a disabled button would dim them like Off).
    @ViewBuilder private func blockView(_ block: AudioSignalStrip.Block) -> some View {
        if let target = block.kind.controlID {
            Button { reveal(target) } label: { blockLabel(block) }
                .buttonStyle(.plain)
                .help("Go to \(block.kind.title)")
                .accessibilityLabel(AudioSignalStrip.spoken(block))
                .accessibilityHint("Shows its control")
        } else {
            blockLabel(block)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(AudioSignalStrip.spoken(block))
        }
    }

    private func blockLabel(_ block: AudioSignalStrip.Block) -> some View {
        HStack(spacing: AOMSpace.x2) {
            Text(block.kind.title).aomText(AOMFont.callout.weight(.medium), AOMColor.text).lineLimit(1)
            if !block.value.isEmpty {
                Text(block.value).aomText(AOMFont.callout, AOMColor.textSecondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: AOMSpace.x1)
            if block.kind == .source, let level, block.state == .applied {
                AudioSignalLevel(level: level).frame(width: AOMSpace.x8, height: AOMSpace.x1)
            }
            if block.showsState || block.state == .unavailable { AudioSignalStateTag(state: block.state) }
        }
        .padding(.horizontal, AOMSpace.x2)
        .frame(minHeight: AOMSize.rowSingle)
        .background(AudioSignalBlockShape(state: block.state))
        .contentShape(Rectangle())
    }
}

/// The state's word with its own glyph: never colour alone.
private struct AudioSignalStateTag: View {
    let state: AudioSignalStrip.State

    var body: some View {
        HStack(spacing: AOMSpace.x0_5) {
            if state == .unavailable { Image(systemName: "lock.fill").accessibilityHidden(true) }
            Text(state.rawValue)
        }
        .aomText(AOMFont.caption, state == .applied ? AOMColor.text : AOMColor.textGuide)
        .fixedSize()
    }
}

/// Solid for Applied, dashed for Saved, hatched and dim for Off and
/// Bypassed, a plain well for Unavailable.
private struct AudioSignalBlockShape: View {
    let state: AudioSignalStrip.State

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous)
        switch state {
        case .applied:
            shape.fill(AOMColor.group).overlay(shape.strokeBorder(AOMColor.text.opacity(0.55), lineWidth: 1.5))
        case .saved:
            shape.fill(AOMColor.group.opacity(0.6))
                .overlay(shape.strokeBorder(AOMColor.textSecondary, style: StrokeStyle(lineWidth: 1.5, dash: [5, 3])))
        case .off, .bypassed:
            shape.fill(AOMColor.sunken)
                .overlay(AudioSignalHatch().clipShape(shape).opacity(0.5))
                .overlay(shape.strokeBorder(AOMColor.chromeRim, lineWidth: 1))
                .opacity(0.8)
        case .unavailable:
            shape.fill(AOMColor.sunken).overlay(shape.strokeBorder(AOMColor.chromeRim, lineWidth: 1))
        }
    }
}

private struct AudioSignalHatch: View {
    var body: some View {
        Canvas { context, size in
            var path = Path()
            var x: CGFloat = -size.height
            while x < size.width {
                path.move(to: CGPoint(x: x, y: size.height))
                path.addLine(to: CGPoint(x: x + size.height, y: 0))
                x += 6
            }
            context.stroke(path, with: .color(AOMColor.textGuide), lineWidth: 1)
        }
        .accessibilityHidden(true)
    }
}

/// The app's existing peak meter, small.
private struct AudioSignalLevel: View {
    let level: Float

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(AOMColor.track)
                Capsule().fill(AOMColor.textSecondary)
                    .frame(width: proxy.size.width * CGFloat(min(max(level, 0), 1)))
            }
        }
        .accessibilityHidden(true)
    }
}
