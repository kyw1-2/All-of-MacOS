import AppKit
import SwiftUI

// 7.34 "Line colours" (DESIGN.md). Every tool owns a line colour, as a
// transit line does, and carries it from its sidebar mark into its page: a
// coloured rule and band at the top of the page, and the page's sections as
// stations on the tool's line. Workspace is the hub where every line meets.
// Instrument pages (Audio) open on a display plate of live figures, and the
// page title is set bold at Large Title size.
//
// The world lends type, palette, density and this one signature move; the
// sidebar, toolbar and controls stay the system's (Impeccable, Operate mode).

enum AOMLine {
    /// The coordinate space of a page's content column (`AOMPage`, Workspace).
    static let space = "aomLineColumn"
    /// The rail's centre, measured from the content column's leading edge
    /// (it runs in the page margin, beside the sections).
    static let railX: CGFloat = -12
    static let railWidth: CGFloat = 3
    static let stationSize: CGFloat = 11
    static let ruleHeight: CGFloat = 4
    static let bandHeight: CGFloat = 170

    /// A page's line: its tool's hue. Workspace, the hub, carries every line.
    static func colors(for tab: AOMMainTab) -> [Color] {
        tab == .home ? AOMModule.allCases.map(\.hue) : [tab.identity.color]
    }

    /// The colour a page's stations are drawn in.
    static func stationColor(for tab: AOMMainTab) -> Color {
        tab == .home ? AOMColor.textSecondary : tab.identity.color
    }
}

// MARK: - Environment

private struct AOMStationLineKey: EnvironmentKey {
    static let defaultValue: Color? = nil
}

extension EnvironmentValues {
    /// Set by a page that lays its sections out on one column; a titled
    /// `AOMSection` at the column's leading edge draws its station.
    var aomStationLine: Color? {
        get { self[AOMStationLineKey.self] }
        set { self[AOMStationLineKey.self] = newValue }
    }
}

/// The topmost station of a page, so the rail starts there (and never runs
/// through the page header).
struct AOMStationTopKey: PreferenceKey {
    static let defaultValue: CGFloat? = nil

    static func reduce(value: inout CGFloat?, nextValue: () -> CGFloat?) {
        guard let next = nextValue() else { return }
        value = min(value ?? next, next)
    }
}

// MARK: - The band at the top of a page

/// The line's rule across the top of the page, then a tint of its colour
/// fading into the canvas behind the page title. The hub's rule is every
/// line side by side.
struct AOMLineBand: View {
    let colors: [Color]
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(colors.indices, id: \.self) { index in
                    Rectangle().fill(colors[index])
                }
            }
            .frame(height: AOMLine.ruleHeight)
            LinearGradient(colors: [tint.opacity(tintStrength), tint.opacity(0)], startPoint: .top, endPoint: .bottom)
                .frame(height: AOMLine.bandHeight)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// One line tints the band in its colour; the hub stays neutral.
    private var tint: Color { colors.count == 1 ? colors[0] : AOMColor.textSecondary }

    private var tintStrength: Double {
        let base = scheme == .dark ? 0.22 : 0.13
        let strength = colors.count == 1 ? base : base * 0.6
        return contrast == .increased ? strength * 0.7 : strength
    }
}

// MARK: - The rail and its stations

/// Draws the page's line in the margin from its first station to the end of
/// the column. Apply to the content column, inside its coordinate space.
struct AOMLineRail: ViewModifier {
    let colors: [Color]
    @State private var firstStation: CGFloat?

    func body(content: Content) -> some View {
        content
            .onPreferenceChange(AOMStationTopKey.self) { top in
                if firstStation != top { firstStation = top }
            }
            .background(alignment: .topLeading) {
                if !colors.isEmpty, let top = firstStation {
                    Rectangle()
                        .fill(LinearGradient(colors: colors.count == 1 ? [colors[0], colors[0]] : colors,
                                             startPoint: .top, endPoint: .bottom))
                        .opacity(0.32)
                        .frame(width: AOMLine.railWidth)
                        .padding(.top, top + AOMSize.sectionTitleHeight / 2)
                        .offset(x: AOMLine.railX - AOMLine.railWidth / 2)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
    }
}

/// A section's station: a ring on the rail, level with its title. Only a
/// section at the column's leading edge draws one, so sections laid side by
/// side never put a station in the gutter.
struct AOMStation: View {
    let color: Color

    var body: some View {
        GeometryReader { proxy in
            let frame = proxy.frame(in: .named(AOMLine.space))
            if frame.minX < 1 {
                Circle()
                    .strokeBorder(color, lineWidth: 3)
                    .background(Circle().fill(AOMColor.canvas))
                    .frame(width: AOMLine.stationSize, height: AOMLine.stationSize)
                    .position(x: AOMLine.railX, y: AOMSize.sectionTitleHeight / 2)
                    .preference(key: AOMStationTopKey.self, value: frame.minY)
            }
        }
        .frame(height: AOMSize.sectionTitleHeight)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

extension View {
    /// The line world on a page's content column: its coordinate space, its
    /// stations' colour and the rail. The band goes behind the full-width
    /// frame (`aomLineBand`).
    func aomLineColumn(_ tab: AOMMainTab?) -> some View {
        coordinateSpace(.named(AOMLine.space))
            .environment(\.aomStationLine, tab.map(AOMLine.stationColor(for:)))
            .modifier(AOMLineRail(colors: tab.map(AOMLine.colors(for:)) ?? []))
    }

    /// The page's band, behind the top of its full-width content frame.
    func aomLineBand(_ tab: AOMMainTab?) -> some View {
        background(alignment: .top) {
            if let tab { AOMLineBand(colors: AOMLine.colors(for: tab)) }
        }
    }
}

// MARK: - Workspace: the launcher field

/// 7.34 (Raycast, Linear): Workspace opens on the launcher, a full-width
/// field that runs commands, finds clips and opens tools.
struct AOMLauncherField: View {
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: AOMRadius.card, style: .continuous)
        Button {
            AOMLauncherController.shared.show()
        } label: {
            HStack(spacing: AOMSpace.x2) {
                Image(systemName: "magnifyingglass")
                    .font(.title3)
                    .foregroundStyle(AOMColor.textSecondary)
                    .accessibilityHidden(true)
                Text("Run a command, find a clip or open a tool")
                    .font(.title3)
                    .foregroundStyle(AOMColor.textSecondary)
                    .lineLimit(1)
                Spacer(minLength: AOMSpace.x2)
                if AOMLauncherShortcut.isRegistered {
                    AOMKeycap(text: AOMLauncherShortcut.current.displayString)
                }
            }
            .padding(.horizontal, AOMSpace.x4)
            .frame(height: AOMSpace.x10 + AOMSpace.x1)
            .frame(maxWidth: .infinity)
            .background(hovering ? AOMColor.surfaceHover : AOMColor.surface, in: shape)
            .overlay(shape.strokeBorder(AOMColor.hairline, lineWidth: 0.5))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .aomAnimation(.quick, value: hovering)
        .help("Open the launcher")
        .accessibilityLabel("Open the launcher")
    }
}

// MARK: - Instrument pages: the display plate

/// 7.34 (Braun's display, Audio Hijack's meters): an instrument page opens
/// on a dark plate that reads its live state at a glance. The plate keeps
/// its dark ground in both appearances, like the display of a device.
struct AOMDisplayPlate<Content: View>: View {
    /// One line (a master strip) instead of stacked figures.
    var compact = false
    let content: Content
    @Environment(\.colorScheme) private var scheme

    init(compact: Bool = false, @ViewBuilder content: () -> Content) {
        self.compact = compact
        self.content = content()
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: AOMRadius.card, style: .continuous)
        HStack(alignment: compact ? .firstTextBaseline : .bottom, spacing: AOMSpace.x5) { content }
            .padding(.horizontal, compact ? AOMSpace.x4 : AOMSpace.x5)
            .padding(.vertical, compact ? AOMSpace.x2 + AOMSpace.x0_5 : AOMSpace.x4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Self.ground(dark: scheme == .dark), in: shape)
            .overlay(shape.strokeBorder(Color.white.opacity(scheme == .dark ? 0.08 : 0), lineWidth: 1))
            .environment(\.colorScheme, .dark)
            .accessibilityElement(children: .contain)
    }

    static func ground(dark: Bool) -> Color {
        dark ? Color(nsColor: NSColor(srgbRed: 0.133, green: 0.133, blue: 0.145, alpha: 1))
             : Color(nsColor: NSColor(srgbRed: 0.110, green: 0.110, blue: 0.118, alpha: 1))
    }
}

/// One figure on a display plate: the value large, its label under it.
struct AOMPlateFigure: View {
    let value: String
    let label: String
    var large = false
    var live: Color?

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x1) {
            HStack(spacing: AOMSpace.x1 + AOMSpace.x0_5) {
                if let live {
                    Circle().fill(live).frame(width: AOMIcon.dot + 2, height: AOMIcon.dot + 2)
                        .shadow(color: live.opacity(0.8), radius: 3)
                        .accessibilityHidden(true)
                }
                Text(value)
                    .font(large ? AOMFont.focusNumber : AOMFont.metricLarge)
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .contentTransition(.numericText())
            }
            Text(label)
                .font(AOMFont.caption)
                .foregroundStyle(Color.white.opacity(0.68))
                .lineLimit(1)
        }
        .frame(maxWidth: large ? .infinity : nil, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// One reading on a master strip: the label, then its value, on one line.
struct AOMPlateReading: View {
    let label: String
    let value: String
    var live: Color?
    var emphasized = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: AOMSpace.x1 + AOMSpace.x0_5) {
            if let live {
                Circle().fill(live).frame(width: AOMIcon.dot, height: AOMIcon.dot)
                    .shadow(color: live.opacity(0.8), radius: 3)
                    .accessibilityHidden(true)
            }
            Text(label)
                .font(AOMFont.caption)
                .foregroundStyle(Color.white.opacity(0.68))
            Text(value)
                .font(emphasized ? AOMFont.headline : AOMFont.metric)
                .foregroundStyle(.white)
                .lineLimit(1)
                .truncationMode(.middle)
                .contentTransition(.numericText())
        }
        .accessibilityElement(children: .combine)
    }
}

/// Audio's master line (7.34, spec §06): where the sound goes, how loud,
/// what is playing and whether AOM processes it, on one dark strip above
/// the channels. Read every 2 s while the page is on screen.
struct AudioConsolePlate: View {
    @ObservedObject var service: AppAudioMixerService

    var body: some View {
        AOMPageTimeline(every: 2) { _ in
            let output = Self.outputName() ?? "No output"
            let volume = AudioOutputService.currentVolume().map { "\(Int(($0 * 100).rounded()))%" } ?? "—"
            let playing = service.apps.filter(\.isPlaying)
            AOMDisplayPlate(compact: true) {
                AOMPlateReading(label: "Output", value: output, emphasized: true)
                    .layoutPriority(1)
                Spacer(minLength: AOMSpace.x2)
                AOMPlateReading(label: "Volume", value: volume)
                AOMPlateReading(label: "Playing", value: "\(playing.count)",
                                live: playing.isEmpty ? nil : AOMColor.success)
                AOMPlateReading(label: "App audio", value: service.soundEnabled ? "On" : "Off",
                                live: service.soundEnabled ? AOMModule.audio.hue : nil)
            }
        }
    }

    static func outputName() -> String? {
        guard let id = AudioOutputService.currentDeviceID() else { return nil }
        return AudioOutputService.devices().first { $0.id == id }?.name
    }
}

// MARK: - Automation: a row as a flow

/// 7.34 (Shortcuts, BetterTouchTool): an automation row reads as its flow,
/// the input that starts it, an arrow, and what it runs, then where and when.
struct AutomationFlowLine: View {
    let input: String?
    let action: String
    let meta: String?
    let enabled: Bool

    var body: some View {
        HStack(spacing: AOMSpace.x1) {
            if let input {
                chip(input, fill: AOMModule.automation.hue.opacity(enabled ? 0.16 : 0.08))
                Image(systemName: "arrow.right")
                    .font(AOMFont.badge)
                    .foregroundStyle(AOMColor.textSecondary)
                    .accessibilityHidden(true)
            }
            chip(action, fill: AOMColor.track)
            if let meta, !meta.isEmpty {
                Text(meta)
                    .font(AOMFont.caption)
                    .foregroundStyle(AOMColor.textSecondary)
                    .lineLimit(1)
                    .layoutPriority(-1)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([input.map { "\($0), then" }, action, meta].compactMap { $0 }.joined(separator: " "))
    }

    private func chip(_ text: String, fill: Color) -> some View {
        Text(text)
            .font(AOMFont.caption.weight(.medium))
            .foregroundStyle(enabled ? AOMColor.text : AOMColor.textSecondary)
            .lineLimit(1)
            .truncationMode(.tail)
            .padding(.horizontal, AOMSpace.x1 + AOMSpace.x0_5)
            .frame(height: AOMIcon.row + AOMSpace.x0_5)
            .background(fill, in: RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous))
    }
}
