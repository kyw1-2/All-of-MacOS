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
    @State private var page = 0

    private var rows: (rows: [AOMLiveActivity], more: Int) { AOMIslandModel.expanded(activities, page: page) }
    private var primaryActivity: AOMLiveActivity? { AOMIslandModel.primary(activities) }
    private var rect: CGRect {
        if mode == .compact { return geometry.compactIsland(trailing: primaryActivity?.trailing ?? "") }
        return geometry.island(mode, rows: rows.rows.count,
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
            .overlay {
                // The edge is the gauge (9.4): what is done of what runs.
                if mode == .compact || mode == .expanded, let first = AOMIslandModel.primary(activities), let progress = first.progress {
                    AOMIslandEdge(radius: radius).trim(from: 0, to: progress)
                        .stroke(Self.color(first.tone), style: .init(lineWidth: AOMSize.islandEdge, lineCap: .round))
                        .padding(AOMSize.islandEdge / 2)
                        .animation(reduceMotion ? nil : AOMMotion.quickCurve, value: progress)
                        .allowsHitTesting(false)
                }
            }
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
        let sizes: (leading: CGFloat, trailing: CGFloat)
        if mode == .compact {
            sizes = AOMIslandGeometry.compactWings(for: primaryActivity?.trailing ?? "",
                                                   notchWidth: geometry.notched ? geometry.notch.width : 0)
        } else {
            let wing = geometry.notched ? max(0, (rect.width - geometry.notch.width) / 2) : rect.width / 2
            sizes = (wing, wing)
        }
        return HStack(spacing: 0) {
            // The inset is part of the wing. Added outside it, both wings ran
            // 12 pt over and the glyph and the clock touched the edges.
            left.padding(.leading, AOMSpace.x3).frame(width: sizes.leading, alignment: .leading)
            if geometry.notched { Color.clear.frame(width: geometry.notch.width) }
            right.padding(.trailing, AOMSpace.x3).frame(width: sizes.trailing, alignment: .trailing)
        }
        .frame(width: rect.width, height: rect.height)
    }

    private func leadingWing(symbol: String, text: String, tone: AOMLiveActivity.Tone) -> some View {
        let glyph = Image(systemName: symbol).font(AOMFont.callout.weight(.semibold)).foregroundStyle(Self.color(tone))
        // A name that doesn't fit gives way to its symbol, never "Record…".
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: AOMSpace.x1 + AOMSpace.x0_5) {
                glyph
                Text(text).font(AOMFont.glance(text, AOMFont.callout, korean: AOMFont.body).weight(.semibold)).foregroundStyle(AOMColor.islandInk).lineLimit(1).fixedSize()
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
                  Text(change.title).font(AOMFont.glance(change.title, AOMFont.callout, korean: AOMFont.body).weight(.semibold)).foregroundStyle(AOMColor.islandInk).lineLimit(1)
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

    /// 9.4: an instrument, not a list. The most urgent thing has the left side
    /// with its figure as large as it goes and its buttons; the others are
    /// small rows beside it. The names stand beside the notch, where there was
    /// nothing before.
    private var expanded: some View {
        let shown = rows.rows
        return VStack(spacing: 0) {
            if let first = shown.first {
                names(first, more: rows.more)
                HStack(spacing: AOMSpace.x3) {
                    AOMIslandHero(activity: first, activate: activate)
                    if shown.count > 1 {
                        Divider().overlay(AOMColor.islandInkSecondary.opacity(0.25))
                            .padding(.vertical, AOMSpace.x3).accessibilityHidden(true)
                        VStack(spacing: 0) { ForEach(shown.dropFirst()) { AOMIslandRow(activity: $0, activate: activate) } }
                            .frame(width: AOMSize.islandRows)
                    }
                }
                .padding(.horizontal, AOMSpace.x4)
                .padding(.bottom, AOMSpace.x1)
                .frame(height: AOMIslandGeometry.heroHeight)
            }
        }
        .frame(width: rect.width, height: rect.height, alignment: .top)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(rows.more > 0 ? "Island, \(rows.more) more not shown" : "Island")
        .accessibilityAction(.escape, toggle)
        .onDisappear { page = 0 }
    }

    /// What it is, and how or where, either side of the notch.
    private func names(_ first: AOMLiveActivity, more: Int) -> some View {
        let height = geometry.notched ? geometry.barHeight : AOMIslandGeometry.heroNames
        let ear = geometry.notched ? max(0, (rect.width - geometry.notch.width) / 2) : rect.width / 2
        return HStack(spacing: 0) {
            HStack(spacing: AOMSpace.x1 + AOMSpace.x0_5) {
                Image(systemName: first.symbol).foregroundStyle(Self.color(first.tone))
                Text(first.leading).foregroundStyle(AOMColor.islandInk).truncationMode(.middle)
            }
            .accessibilityHidden(true)
            .font(AOMFont.headline)
            .padding(.leading, AOMSpace.x4)
            .frame(width: ear, alignment: .leading)
            if geometry.notched { Color.clear.frame(width: geometry.notch.width) }
            // A stack, which keeps its place with nothing in it. As a group this
            // side was gone and the name slid towards the notch (9.9).
            HStack(spacing: 0) {
                if more > 0 {
                    Button { page += 1 } label: {
                        HStack(spacing: AOMSpace.x1) {
                            Text("\(more) more")
                            Image(systemName: "chevron.down").font(AOMFont.badge)
                        }
                        .font(AOMFont.callout.weight(.medium)).foregroundStyle(AOMColor.islandInkSecondary)
                        .padding(.vertical, AOMSpace.x1).padding(.leading, AOMSpace.x3)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Shows the next ones")
                    .accessibilityLabel("Show the next activities, \(more) more")
                }
            }
            .padding(.trailing, AOMSpace.x4)
            .frame(width: ear, alignment: .trailing)
        }
        .lineLimit(1)
        .frame(height: height)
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

/// The bottom of the island from one side to the other, round its corners: the
/// line its progress is drawn on.
struct AOMIslandEdge: Shape {
    let radius: CGFloat

    func path(in rect: CGRect) -> Path {
        let r = min(radius, rect.height, rect.width / 2)
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY - r))
        path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.maxY), tangent2End: CGPoint(x: rect.minX + r, y: rect.maxY), radius: r)
        path.addLine(to: CGPoint(x: rect.maxX - r, y: rect.maxY))
        path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.maxY), tangent2End: CGPoint(x: rect.maxX, y: rect.maxY - r), radius: r)
        return path
    }
}

/// The most urgent thing: its figure large enough to read across a room, or
/// one sentence, how it is, and what can be done about it. A press on it does
/// what its first button does.
struct AOMIslandHero: View {
    let activity: AOMLiveActivity
    let activate: (AOMLiveActivity, String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x2) {
            Button { activate(activity, "open") } label: {
                HStack(alignment: .firstTextBaseline, spacing: AOMSpace.x3) {
                    Text(activity.trailing.isEmpty ? activity.leading : activity.trailing)
                        .font(activity.hasFigure ? AOMFont.islandFigure : AOMFont.islandWord)
                        .minimumScaleFactor(0.8)
                        .monospacedDigit()
                        .foregroundStyle(AOMIslandBody.color(activity.tone))
                        .contentTransition(.numericText())
                        .layoutPriority(1)
                    let detail = activity.headerDetail
                    if !detail.isEmpty {
                        // 9.14: with nothing as its last size, the place goes before the words in front are cut.
                        ViewThatFits(in: .horizontal) { ForEach(AOMLiveActivity.shorter(detail) + [""], id: \.self) { Text($0).fixedSize() } }
                            .font(AOMFont.body)
                            .foregroundStyle(AOMColor.islandInkSecondary)
                    }
                    Spacer(minLength: 0)
                }
                .lineLimit(1)
                .contentShape(Rectangle())
            }
            .buttonStyle(AOMIslandButtonStyle(inset: 0))
            .help(activity.actions.first?.title ?? activity.leading)
            .accessibilityLabel(activity.spoken)
            .accessibilityHint(activity.actions.first?.title ?? "")
            if !activity.actions.isEmpty {
                HStack(spacing: AOMSpace.x2) {
                    ForEach(Array(activity.actions.enumerated()), id: \.element.id) { index, action in
                        Button(action.title) { activate(activity, action.id) }
                            .buttonStyle(AOMIslandCapsuleStyle(isFilled: index == 0))
                            .accessibilityLabel("\(action.title), \(activity.leading)")
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Something less urgent: its symbol, its name and its figure. A press does
/// what its first action does. Never replace a clock with a hover label.
/// The secondary action has a dedicated target.
struct AOMIslandRow: View {
    let activity: AOMLiveActivity
    let activate: (AOMLiveActivity, String) -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 0) {
            Button { activate(activity, "open") } label: {
                HStack(spacing: AOMSpace.x2) {
                    Image(systemName: activity.symbol).font(AOMFont.callout.weight(.semibold))
                        .foregroundStyle(AOMIslandBody.color(activity.tone))
                        .frame(width: AOMIcon.row)
                    Text(activity.leading).font(AOMFont.glance(activity.leading, AOMFont.body, korean: AOMFont.title).weight(.medium)).foregroundStyle(AOMColor.islandInk).truncationMode(.middle)
                    Spacer(minLength: AOMSpace.x1)
                    Text(activity.trailing.isEmpty ? (activity.actions.first?.title ?? "") : activity.trailing)
                        .font(AOMFont.metric)
                        .monospacedDigit()
                        .foregroundStyle(hovering ? AOMColor.islandInk : AOMIslandBody.color(activity.tone))
                        .fixedSize()
                }
                .lineLimit(1)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(AOMIslandButtonStyle())
            .help([activity.actions.first?.title ?? activity.leading, activity.detail].filter { !$0.isEmpty }.joined(separator: ": "))
            .accessibilityLabel(activity.spoken)
            .accessibilityHint(activity.actions.first?.title ?? "")
            if activity.actions.count > 1, let second = activity.actions.last {
                Button { activate(activity, second.id) } label: {
                    Image(systemName: second.id == "repeat" ? "arrow.clockwise" : "xmark")
                        .font(AOMFont.badge).foregroundStyle(AOMColor.islandInkSecondary)
                        .frame(width: AOMSpace.x7, height: AOMSpace.x7).contentShape(Rectangle())
                }
                .buttonStyle(AOMIslandButtonStyle())
                .help(second.title)
                .accessibilityLabel("\(second.title) \(activity.leading)")
            }
        }
        .onHover { hovering = $0 }
        .frame(height: AOMIslandGeometry.rowHeight - AOMSpace.x0_5)
    }
}

/// A soft fill on hover and press, and the 97 % dip.
struct AOMIslandButtonStyle: ButtonStyle {
    var inset: CGFloat = AOMSpace.x1
    func makeBody(configuration: Configuration) -> some View { AOMIslandButtonBody(configuration: configuration, inset: inset) }
}

private struct AOMIslandButtonBody: View {
    let configuration: ButtonStyle.Configuration
    let inset: CGFloat
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        configuration.label
            .padding(.horizontal, inset)
            .background(RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous)
                .fill(configuration.isPressed ? AOMFill.dark(.pressed) : hovering ? AOMFill.dark(.rest) : .clear)
                // One without room of its own shows its fill around it.
                .padding(.horizontal, inset == 0 ? -AOMSpace.x2 : 0))
            .scaleEffect(configuration.isPressed && !reduceMotion ? AOMMotion.pressScale : 1)
            .animation(reduceMotion ? nil : AOMMotion.hoverCurve, value: configuration.isPressed)
            .onHover { hovering = $0 }
    }
}

/// What can be done: the first a white capsule, the island's only filled
/// control, and the second a quiet one beside it.
struct AOMIslandCapsuleStyle: ButtonStyle {
    var isFilled = true

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(AOMFont.body.weight(.semibold))
            .foregroundStyle(isFilled ? Color.black : AOMColor.islandInk)
            .padding(.horizontal, AOMSpace.x4)
            .frame(height: AOMSize.islandCapsule)
            .background(Capsule().fill(isFilled ? Color.white.opacity(configuration.isPressed ? AOMDim.pressed : 1) : AOMFill.dark(configuration.isPressed ? .chosen : .pressed)))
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
                        trailing: "Needs approval", detail: "Needs approval · Terminal 2", tone: .attention,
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
            stage("Expanded", geometry: notched, height: 160) {
                AOMIslandBody(mode: .expanded, geometry: notched, activities: Self.sample, transient: nil, context: .build)
            }
            stage("Expanded, one thing alone", geometry: notched, height: 160) {
                AOMIslandBody(mode: .expanded, geometry: notched, activities: [Self.sample[0]], transient: nil, context: .everyday)
            }
            stage("Expanded, without a notch", geometry: plain, height: 168) {
                AOMIslandBody(mode: .expanded, geometry: plain, activities: Array(Self.sample.dropFirst()), transient: nil, context: .classwork)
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
