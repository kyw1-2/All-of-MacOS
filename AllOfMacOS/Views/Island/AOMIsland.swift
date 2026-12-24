import AOMCore
import AppKit
import SwiftUI

/// 9.0-b: the island's drawing. Black in every appearance, as the notch is,
/// so on a Mac with one it reads as the notch growing; a capsule under the
/// menu bar elsewhere. Its only colour of its own is a 1 pt rim in the
/// context's colour at 60 % (none under Increase Contrast), which pulses
/// once when something starts waiting for you.
struct AOMIslandView: View {
    @ObservedObject var controller: AOMIslandController
    @ObservedObject private var context = AOMContextStore.shared

    var body: some View {
        AOMIslandBody(mode: controller.mode, geometry: controller.geometry, activities: controller.activities,
                      transient: controller.transient, context: context.current, pulse: controller.pulse,
                      toggle: { controller.toggleWithVoiceOver() },
                      activate: { controller.activate($0, action: $1) })
    }
}

/// The island for given values, apart from the controller so the preview
/// gallery draws every state the same way.
struct AOMIslandBody: View {
    let mode: AOMIslandMode
    let geometry: AOMIslandGeometry
    let activities: [AOMLiveActivity]
    let transient: AOMIslandTransient?
    let context: AOMContextKind
    var pulse = 0
    /// VoiceOver's press on the closed island and its Escape on the open one.
    var toggle: () -> Void = {}
    var activate: (AOMLiveActivity, String) -> Void = { _, _ in }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.aomContrast) private var contrast
    @State private var rimBoost = 0.0

    private var rows: (rows: [AOMLiveActivity], more: Int) { AOMIslandModel.expanded(activities) }
    private var rect: CGRect {
        geometry.island(mode, rows: rows.rows.count,
                        wing: transient.map { AOMIslandGeometry.wing(for: $0.title) } ?? AOMIslandGeometry.compactWing)
    }
    private var radius: CGFloat {
        switch mode {
        case .expanded: AOMRadius.panel
        default: min(rect.height / 2, geometry.notched ? 12 : rect.height / 2)
        }
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if mode != .hidden {
                island
                    .frame(width: rect.width, height: rect.height)
                    .offset(x: rect.minX, y: rect.minY)
                    .transition(.opacity)
            }
            if let second = AOMIslandModel.detached(activities, mode: mode) {
                detached(second)
                    .offset(x: geometry.detached(beside: rect).minX, y: geometry.detached(beside: rect).minY)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .frame(width: geometry.panel.width, height: geometry.panel.height, alignment: .topLeading)
        .environment(\.colorScheme, .dark)
        .animation(reduceMotion ? AOMMotion.crossfade : AOMMotion.islandMorph, value: mode)
        .animation(reduceMotion ? AOMMotion.crossfade : AOMMotion.islandMorph, value: rows.rows.count)
        .onChange(of: pulse) { _, _ in pulseRim() }
    }

    private var shape: UnevenRoundedRectangle {
        let top: CGFloat = geometry.notched ? 0 : radius
        return UnevenRoundedRectangle(cornerRadii: .init(topLeading: top, bottomLeading: radius,
                                                         bottomTrailing: radius, topTrailing: top),
                                      style: .continuous)
    }

    private var island: some View {
        content
            .frame(width: rect.width, height: rect.height, alignment: .top)
            .background(shape.fill(AOMColor.island))
            .overlay(shape.strokeBorder(rim, lineWidth: 1))
            .clipShape(shape)
    }

    private var rim: Color {
        let increased = contrast == .increased
        let base = AOMContextKind.alpha(.islandRim, increaseContrast: increased)
        guard base > 0 else { return .clear }
        let rgb = context.rgb
        return Color(.sRGB, red: rgb.r, green: rgb.g, blue: rgb.b, opacity: base + (1 - base) * rimBoost)
    }

    /// 60 → 100 → 60 % over 0.9 s, once; a still rim under Reduce Motion.
    private func pulseRim() {
        guard !reduceMotion else { return }
        let half = AOMMotion.islandPulseSeconds / 2
        withAnimation(.easeInOut(duration: half)) { rimBoost = 1 }
        DispatchQueue.main.asyncAfter(deadline: .now() + half) {
            withAnimation(.easeInOut(duration: half)) { rimBoost = 0 }
        }
    }

    // MARK: Content

    @ViewBuilder private var content: some View {
        switch mode {
        case .hidden:
            EmptyView()
        case .minimal:
            if let first = AOMIslandModel.primary(activities) { minimal(first) }
        case .compact:
            if let first = AOMIslandModel.primary(activities) {
                wings(left: AnyView(leadingWing(symbol: first.symbol, text: first.leading, tone: first.tone)),
                      right: AnyView(trailingText(first.trailing, tone: first.tone)))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(compactLabel(first))
                    .modifier(opensWithVoiceOver)
            }
        case .transient:
            if let transient { transientWings(transient) }
        case .expanded:
            expanded
        }
    }

    private var opensWithVoiceOver: AOMIslandOpens { AOMIslandOpens(open: toggle) }

    private func compactLabel(_ first: AOMLiveActivity) -> String {
        let more = activities.count - 1
        return more > 0 ? "\(first.spoken), and \(more) more" : first.spoken
    }

    /// Two wings around the notch (or side by side on a capsule).
    private func wings(left: AnyView, right: AnyView) -> some View {
        let wing = geometry.notched ? max(0, (rect.width - geometry.notch.width) / 2) : rect.width / 2
        return HStack(spacing: 0) {
            // The inset is part of the wing. Added outside it, both wings ran
            // 12 pt over and the glyph and the clock touched the edges.
            left.padding(.leading, AOMSpace.x3).frame(width: wing, alignment: .leading)
            if geometry.notched { Color.clear.frame(width: geometry.notch.width) }
            right.padding(.trailing, AOMSpace.x3).frame(width: wing, alignment: .trailing)
        }
        .frame(width: rect.width, height: rect.height)
    }

    private func leadingWing(symbol: String, text: String, tone: AOMLiveActivity.Tone) -> some View {
        let glyph = Image(systemName: symbol).font(AOMFont.callout.weight(.semibold)).foregroundStyle(Self.color(tone))
        // A name that doesn't fit gives way to its symbol, never "Record…".
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: AOMSpace.x1 + AOMSpace.x0_5) {
                glyph
                Text(text).font(AOMFont.callout.weight(.semibold)).foregroundStyle(AOMColor.islandInk).lineLimit(1).fixedSize()
            }
            glyph
        }
        .padding(.trailing, AOMSpace.x1)
    }

    private func trailingText(_ text: String, tone: AOMLiveActivity.Tone) -> some View {
        Text(text).font(AOMFont.islandCompact).foregroundStyle(Self.color(tone)).lineLimit(1)
            .contentTransition(.numericText())
            .padding(.leading, AOMSpace.x1)
    }

    private func minimal(_ first: AOMLiveActivity) -> some View {
        HStack(spacing: 0) {
            if geometry.notched {
                Color.clear.frame(width: geometry.notch.width)
                dot(first.tone).frame(width: AOMIslandGeometry.minimalWing)
            } else {
                Image(systemName: first.symbol).font(AOMFont.callout).foregroundStyle(AOMColor.islandInk)
                dot(first.tone).padding(.leading, AOMSpace.x1)
            }
        }
        .frame(width: rect.width, height: rect.height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(compactLabel(first))
        .modifier(opensWithVoiceOver)
    }

    private func dot(_ tone: AOMLiveActivity.Tone) -> some View {
        Circle().fill(Self.color(tone == .neutral ? .done : tone)).frame(width: AOMSize.islandDot, height: AOMSize.islandDot)
    }

    private func transientWings(_ change: AOMIslandTransient) -> some View {
        wings(left: AnyView(HStack(spacing: AOMSpace.x1) {
                  Image(systemName: change.symbol).font(AOMFont.callout.weight(.semibold))
                      .foregroundStyle(AOMColor.islandInk)
                  Text(change.title).font(AOMFont.callout.weight(.semibold)).foregroundStyle(AOMColor.islandInk).lineLimit(1)
              }),
              right: AnyView(HStack(spacing: AOMSpace.x2) {
                  if let value = change.value {
                      Capsule().fill(Color.white.opacity(0.22)).frame(width: AOMSize.islandBar.width, height: AOMSize.islandBar.height)
                          .overlay(alignment: .leading) {
                              Capsule().fill(AOMColor.islandInk).frame(width: AOMSize.islandBar.width * value, height: AOMSize.islandBar.height)
                                  .animation(reduceMotion ? nil : AOMMotion.quickCurve, value: value)
                          }
                  }
                  Text(change.trailing).font(AOMFont.islandCompact)
                      .foregroundStyle(AOMColor.islandInkSecondary).lineLimit(1)
              }))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(change.spoken)
    }

    private var expanded: some View {
        VStack(spacing: 0) {
            if geometry.notched { Color.clear.frame(height: geometry.barHeight) }
            VStack(spacing: 0) {
                ForEach(Array(rows.rows.enumerated()), id: \.element.id) { index, activity in
                    AOMIslandRow(activity: activity, header: index == 0, activate: activate)
                }
            }
            .padding(.horizontal, AOMSpace.x3)
            .padding(.vertical, AOMIslandGeometry.expandedPadding)
        }
        .frame(width: rect.width, height: rect.height, alignment: .top)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(rows.more > 0 ? "Island, \(rows.more) more not shown" : "Island")
        .accessibilityAction(.escape, toggle)
    }

    private func detached(_ activity: AOMLiveActivity) -> some View {
        Button { activate(activity, "open") } label: {
            Circle().fill(AOMColor.island)
                .overlay(Image(systemName: activity.symbol).font(AOMFont.badge).foregroundStyle(Self.color(activity.tone == .neutral ? .done : activity.tone)))
                .frame(width: AOMIslandGeometry.detachedSize, height: AOMIslandGeometry.detachedSize)
        }
        .buttonStyle(.plain)
        .help(activity.spoken)
        .accessibilityLabel(activity.spoken)
    }

    static func tint(_ tone: AOMLiveActivity.Tone) -> AOMTint {
        switch tone {
        case .neutral: .blue
        case .attention: .orange
        case .live: .red
        case .done: .green
        }
    }

    /// Status by word first; the colour only repeats it.
    static func color(_ tone: AOMLiveActivity.Tone) -> Color {
        switch tone {
        case .neutral: AOMColor.islandInk
        case .attention: AOMColor.warning
        case .live: AOMColor.recording
        case .done: AOMColor.success
        }
    }
}

/// The closed island is a button to VoiceOver, as a click opens it for others.
private struct AOMIslandOpens: ViewModifier {
    let open: () -> Void

    func body(content: Content) -> some View {
        content.accessibilityAddTraits(.isButton).accessibilityHint("Opens the island").accessibilityAction(.default, open)
    }
}

/// One expanded row: what, how, and the button for what a click on it does.
/// The first row is the header, with its figure large. 9.2 (re-review 04-36):
/// the header had neither its detail nor its button.
struct AOMIslandRow: View {
    let activity: AOMLiveActivity
    let header: Bool
    let activate: (AOMLiveActivity, String) -> Void

    var body: some View {
        HStack(spacing: AOMSpace.x2) {
            Button { activate(activity, "open") } label: {
                HStack(spacing: AOMSpace.x2) {
                    ZStack {
                        if let progress = activity.progress {
                            FocusRing(progress: progress, lineWidth: 2.5, isBreak: activity.tone == .done)
                            Image(systemName: activity.symbol).font(AOMFont.badge).foregroundStyle(AOMIslandBody.color(activity.tone))
                        } else {
                            AOMIconTile(activity.symbol, tint: AOMIslandBody.tint(activity.tone))
                        }
                    }
                    .frame(width: AOMIcon.sidebarTile, height: AOMIcon.sidebarTile)
                    Text(activity.leading)
                        .font(header ? AOMFont.headline : AOMFont.body)
                        .foregroundStyle(AOMColor.islandInk)
                        .lineLimit(1)
                        .layoutPriority(1)
                    let detail = header ? activity.headerDetail : activity.detail
                    if !detail.isEmpty {
                        ViewThatFits(in: .horizontal) {
                            ForEach(AOMLiveActivity.shorter(detail), id: \.self) { Text($0) }
                        }
                        .font(AOMFont.callout)
                        .foregroundStyle(AOMColor.islandInkSecondary)
                        .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    if header, !activity.trailing.isEmpty {
                        // A figure is large; a word ("Waiting") reads with the row.
                        Text(activity.trailing)
                            .font(activity.trailing.contains(where: \.isNumber) ? AOMFont.boardValue : AOMFont.islandCompact)
                            .foregroundStyle(AOMIslandBody.color(activity.tone))
                            .lineLimit(1)
                            .fixedSize()
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(AOMIslandButtonStyle())
            .help(activity.actions.first?.title ?? activity.leading)
            .accessibilityLabel(activity.spoken)
            .accessibilityHint(activity.actions.first?.title ?? "")
            if let action = activity.actions.first {
                Button(action.title) { activate(activity, action.id) }
                    .buttonStyle(AOMIslandCapsuleStyle())
                    .accessibilityLabel("\(action.title), \(activity.leading)")
            }
            if activity.actions.count > 1, let second = activity.actions.last {
                Button { activate(activity, second.id) } label: {
                    Image(systemName: second.id == "repeat" ? "arrow.clockwise" : "xmark")
                        .font(AOMFont.badge).foregroundStyle(AOMColor.islandInkSecondary)
                        .frame(width: AOMSpace.x5, height: AOMSpace.x5).contentShape(Rectangle())
                }
                .buttonStyle(AOMIslandButtonStyle())
                .help(second.title)
                .accessibilityLabel("\(second.title) \(activity.leading)")
            }
        }
        .frame(height: AOMIslandGeometry.rowHeight)
    }
}

/// A soft fill on hover and press, and the 97 % dip.
struct AOMIslandButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { AOMIslandButtonBody(configuration: configuration) }
}

private struct AOMIslandButtonBody: View {
    let configuration: ButtonStyle.Configuration
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        configuration.label
            .padding(.horizontal, AOMSpace.x1)
            .background(RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous)
                .fill(Color.white.opacity(configuration.isPressed ? 0.16 : hovering ? 0.08 : 0)))
            .scaleEffect(configuration.isPressed && !reduceMotion ? AOMMotion.pressScale : 1)
            .animation(reduceMotion ? nil : AOMMotion.hoverCurve, value: configuration.isPressed)
            .onHover { hovering = $0 }
    }
}

/// The row's one action: a white capsule, the island's only filled control.
struct AOMIslandCapsuleStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(AOMFont.callout.weight(.semibold))
            .foregroundStyle(Color.black)
            .padding(.horizontal, AOMSpace.x3)
            .frame(height: AOMSize.islandCapsule)
            .background(Capsule().fill(Color.white.opacity(configuration.isPressed ? 0.8 : 1)))
            .scaleEffect(configuration.isPressed ? AOMMotion.pressScale : 1)
    }
}

// MARK: - Preview gallery

/// 9.0-b: every state of the island on one sheet, for the snapshots and
/// Settings: minimal, compact with a detached circle, transient, expanded,
/// and the capsule a display without a notch gets.
struct AOMIslandGallery: View {
    static let sample: [AOMLiveActivity] = [
        AOMLiveActivity(id: "focus", kind: .focus, symbol: "moon.fill", leading: "Focus", trailing: "42:10",
                        detail: "Round 3 of 4", tone: .attention, progress: 0.4, actions: [.init(id: "open", title: "Open")]),
        AOMLiveActivity(id: "agent.1", kind: .agentWaiting, symbol: "hand.raised.fill", leading: "Claude Code",
                        trailing: "Waiting", detail: "Approval · Terminal 2", tone: .attention,
                        actions: [.init(id: "open", title: "Go"), .init(id: "dismiss", title: "Dismiss")]),
        AOMLiveActivity(id: "class.1", kind: .classSoon, symbol: "calendar", leading: "English class", trailing: "12m",
                        detail: "Starts in 12 min · Zoom", actions: [.init(id: "open", title: "Join")]),
        AOMLiveActivity(id: "recording", kind: .recording, symbol: "record.circle.fill", leading: "Recording",
                        trailing: "03:12", detail: "03:12 · Full Screen", tone: .live, actions: [.init(id: "open", title: "Stop")]),
    ]

    private var notched: AOMIslandGeometry {
        AOMIslandGeometry.place(screen: CGRect(x: 0, y: 0, width: 1512, height: 982), visibleTop: 945, safeTop: 37,
                                leftArea: 692, rightArea: 636)
    }

    private var plain: AOMIslandGeometry {
        AOMIslandGeometry.place(screen: CGRect(x: 0, y: 0, width: 1512, height: 982), visibleTop: 958, safeTop: 0,
                                leftArea: 0, rightArea: 0)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x4) {
            Text("Island").aomText(AOMFont.pageDisplay, AOMColor.text)
            stage("Minimal", geometry: notched, height: 48) {
                AOMIslandBody(mode: .minimal, geometry: notched,
                              activities: [Self.sample[3].with(trailing: "")], transient: nil, context: .build)
            }
            stage("Compact, with a second activity", geometry: notched, height: 48) {
                AOMIslandBody(mode: .compact, geometry: notched, activities: [Self.sample[0], Self.sample[3]],
                              transient: nil, context: .build)
            }
            stage("Transient: volume", geometry: notched, height: 48) {
                AOMIslandBody(mode: .transient, geometry: notched, activities: [],
                              transient: AOMIslandTransient(key: "volume", symbol: "speaker.wave.2", title: "Volume", value: 0.37),
                              context: .build)
            }
            stage("Expanded", geometry: notched, height: 200) {
                AOMIslandBody(mode: .expanded, geometry: notched, activities: Self.sample, transient: nil, context: .build)
            }
            stage("Without a notch", geometry: plain, height: 64) {
                AOMIslandBody(mode: .compact, geometry: plain, activities: [Self.sample[0]], transient: nil, context: .classwork)
            }
        }
        .padding(AOMSpace.pageMargin)
        .frame(minWidth: 720, alignment: .leading)
        .background(AOMColor.canvas)
    }

    private func stage<Island: View>(_ title: String, geometry: AOMIslandGeometry, height: CGFloat,
                                     @ViewBuilder island: () -> Island) -> some View {
        VStack(alignment: .leading, spacing: AOMSpace.titleGap) {
            Text(title).aomText(AOMFont.caption, AOMColor.textGuide)
            ZStack(alignment: .top) {
                // A menu bar for scale: the island sits in it.
                Rectangle().fill(Color(white: 0.2)).frame(height: max(geometry.barHeight, 24))
                    .frame(maxHeight: .infinity, alignment: .top)
                island()
            }
            .frame(width: geometry.panel.width, height: height, alignment: .top)
            .clipShape(RoundedRectangle(cornerRadius: AOMRadius.card, style: .continuous))
        }
    }
}

private extension AOMLiveActivity {
    func with(trailing: String) -> AOMLiveActivity {
        var copy = self
        copy.trailing = trailing
        return copy
    }
}
