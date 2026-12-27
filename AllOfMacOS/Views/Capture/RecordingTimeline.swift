import AOMCore
import AVFoundation
import SwiftUI

/// Where the player stands, in the recording's own time. AVPlayer tells it
/// while it plays and when it jumps; nothing asks.
@MainActor
final class RecordingPlayhead: ObservableObject {
    @Published private(set) var time = 0.0
    /// The parts that play one after another, when that is what plays.
    var sequence: [AOMStudioClip] = [] { didSet { (wanted, output) = (nil, 0) } }
    /// Goes back to the recording itself, for a moment the parts don't have.
    var leaveSequence: () -> Void = {}
    /// Where the player stands in what plays.
    private var output = 0.0

    private weak var player: AVPlayer?
    private var observer: Any?
    private var wanted: Double?
    private var isSeeking = false

    func follow(_ player: AVPlayer) {
        rest()
        self.player = player
        observer = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 15), queue: .main) { [weak self] time in
            MainActor.assumeIsolated { self?.hear(time.seconds) }
        }
    }

    func rest() {
        if let observer { player?.removeTimeObserver(observer) }
        observer = nil
        player = nil
    }

    private func hear(_ seconds: Double) {
        guard !isSeeking, wanted == nil, seconds.isFinite else { return }
        output = seconds
        let now = sequence.isEmpty ? seconds : AOMStudioClip.sourceTime(at: seconds, clips: sequence) ?? sequence.last?.end ?? 0
        if abs(now - time) > 0.001 { time = now }
    }

    /// Shows the frame at `time`. While a drag asks for more than the player
    /// can follow, only the last one is looked up.
    func show(_ time: Double) {
        self.time = time
        player?.pause()
        // 9.6.2: the parts have a time of their own; the recording's was asked
        // of them, and the picture was another one than the playhead's.
        var place = time
        if !sequence.isEmpty {
            if let there = AOMStudioClip.outputTime(of: time, clips: sequence, near: output) { place = there } else { leaveSequence() }
        }
        output = place
        wanted = place
        seek()
    }

    private func seek() {
        guard !isSeeking, let wanted, let player else { return }
        self.wanted = nil
        isSeeking = true
        let near = CMTime(value: 1, timescale: 60)
        player.seek(to: CMTime(seconds: wanted, preferredTimescale: 600), toleranceBefore: near, toleranceAfter: near) { [weak self] _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self?.isSeeking = false
                    self?.seek()
                }
            }
        }
    }
}

/// 9.4 (U9; DaVinci Resolve): the whole recording in a low band and the part
/// around the playhead in a high one, right under the player. Parts, shortcut
/// labels and zooms are moved where they are; numbers are nowhere to type.
struct RecordingTimeline: View {
    @ObservedObject var playhead: RecordingPlayhead
    let duration: Double
    let clips: [AOMStudioClip]
    /// Found in the sound, cut only when asked. `spared`: those clicked away.
    let pauses: [ClosedRange<Double>]
    let spared: Set<Int>
    @Binding var keys: [AOMKeystrokeEvent]
    @Binding var zooms: [AOMStudioZoomKeyframe]
    let showsKeys: Bool
    @Binding var showsCuts: Bool
    /// The parts after an edit. Edits of one drag come one by one.
    let edit: ([AOMStudioClip]) -> Void
    let toggle: (Int) -> Void
    let split: () -> Void

    private enum Grab: Equatable { case playhead, edge(UUID, AOMTimelineEdit.Edge), key(UUID, by: Double), keyEnd(UUID), zoom(UUID) }
    @State private var grab: Grab?
    /// The enlarged stretch stands still under a drag.
    @State private var held: ClosedRange<Double>?
    @State private var note: String?
    @State private var hovered: Double?
    @FocusState private var hasKeys: Bool

    private var window: ClosedRange<Double> { held ?? AOMTimelineEdit.window(around: playhead.time, duration: duration) }

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x1) {
            band(isWhole: true).frame(height: AOMFeatureSize.timelineWhole)
            band(isWhole: false).frame(height: AOMFeatureSize.timelineEnlarged)
                .aomActionMenu(ring: AOMRadius.control) { menu }
            HStack(spacing: AOMSpace.x3) {
                Text(Self.clock(playhead.time)).aomText(AOMFont.callout.monospacedDigit(), AOMColor.text)
                Text(note ?? hint).aomText(AOMFont.callout, AOMColor.textGuide).lineLimit(1)
                Spacer(minLength: AOMSpace.x2)
                Toggle("Show Cuts", isOn: $showsCuts).toggleStyle(.checkbox)
                    .help("Shows what is cut out, faintly. Click a cut to bring it back.")
            }
        }
        .focusable()
        .focused($hasKeys)
        .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow]) { press in move(press) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Timeline")
    }

    private var hint: String {
        showsCuts ? "Click a cut to bring it back. ↑ and ↓ go from seam to seam." : "Drag an end to trim. ↑ and ↓ go from seam to seam."
    }

    private func move(_ press: KeyPress) -> KeyPress.Result {
        switch press.key {
        case .upArrow, .downArrow:
            guard let seam = AOMTimelineEdit.seam(clips, from: playhead.time, forward: press.key == .downArrow) else { return .handled }
            playhead.show(seam)
        default:
            let step = press.modifiers.contains(.shift) ? 1.0 : 0.1
            playhead.show(min(duration, max(0, playhead.time + (press.key == .rightArrow ? step : -step))))
        }
        return .handled
    }

    private var menu: [AOMBarAction] {
        let time = hovered ?? playhead.time
        var lines: [AOMBarAction] = [.choice("Split at Playhead", symbol: "scissors") { split() }]
        if let clip = clips.first(where: { $0.start < playhead.time && $0.end > playhead.time }) {
            lines.append(.choice("Begin at Playhead", symbol: "arrow.right.to.line") { trim(clip.id, .start, to: playhead.time) })
            lines.append(.choice("End at Playhead", symbol: "arrow.left.to.line") { trim(clip.id, .end, to: playhead.time) })
        }
        if let cut = cuts.first(where: { $0.contains(time) }) {
            lines.append(.choice("Bring Back This Cut", symbol: "arrow.uturn.backward", startsGroup: true) { edit(AOMTimelineEdit.restoring(cut, in: clips)) })
        }
        if showsKeys, let key = keys.last(where: { $0.time...($0.time + $0.duration) ~= time }) {
            lines.append(.choice("Delete “\(key.label)”", symbol: "trash", startsGroup: true) { keys.removeAll { $0.id == key.id } })
        }
        return lines
    }

    private var cuts: [ClosedRange<Double>] { AOMTimelineEdit.cuts(clips, duration: duration) }

    private func trim(_ id: UUID, _ edge: AOMTimelineEdit.Edge, to time: Double) {
        let trim = AOMTimelineEdit.trimmed(clips, id: id, edge: edge, to: time, duration: duration)
        note = trim.isShortest ? "A part stays at least 0.2 seconds long." : nil
        if trim.clips != clips { edit(trim.clips) }
        if let clip = trim.clips.first(where: { $0.id == id }) { playhead.show(edge == .start ? clip.start : clip.end) }
    }

    // MARK: Bands

    private func band(isWhole: Bool) -> some View {
        GeometryReader { geometry in
            let shown = isWhole ? 0...max(duration, 0.1) : window
            let scale = geometry.size.width / max(0.001, shown.upperBound - shown.lowerBound)
            Canvas { context, size in draw(&context, size, from: shown.lowerBound, scale: scale, isWhole: isWhole) }
                .contentShape(Rectangle())
                .gesture(drag(from: shown.lowerBound, scale: scale, isWhole: isWhole))
                .onContinuousHover { phase in
                    guard !isWhole else { return }
                    if case .active(let point) = phase { hovered = shown.lowerBound + point.x / scale }
                }
        }
        .clipShape(RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous))
        .accessibilityElement()
        .accessibilityLabel(isWhole ? "Whole recording" : "Around the playhead")
        .accessibilityValue("\(Self.clock(playhead.time)) of \(Self.clock(duration)), \(clips.count) part\(clips.count == 1 ? "" : "s")")
        .accessibilityAdjustableAction { direction in
            playhead.show(min(duration, max(0, playhead.time + (direction == .increment ? 1 : -1))))
        }
    }

    private func draw(_ context: inout GraphicsContext, _ size: CGSize, from start: Double, scale: Double, isWhole: Bool) {
        func box(_ low: Double, _ high: Double, top: CGFloat = 0) -> CGRect {
            CGRect(x: (low - start) * scale, y: top, width: max(1, (high - low) * scale), height: size.height - top)
        }
        context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(AOMColor.track))
        let top = isWhole ? 0 : AOMFeatureSize.timelineLabels
        for clip in clips {
            let part = box(clip.start, clip.end, top: top)
            context.fill(Path(roundedRect: part, cornerRadius: AOMRadius.well / 2), with: .color(AOMColor.accent.opacity(0.35)))
            guard !isWhole else { continue }
            for x in [part.minX, part.maxX - 3] {
                context.fill(Path(roundedRect: CGRect(x: x, y: top, width: 3, height: part.height), cornerRadius: 1.5), with: .color(AOMColor.accent))
            }
        }
        if showsCuts { for cut in cuts { hatch(&context, box(cut.lowerBound, cut.upperBound, top: top), AOMColor.textGuide.opacity(0.4)) } }
        for (index, pause) in pauses.enumerated() {
            let rect = box(pause.lowerBound, pause.upperBound, top: top)
            if spared.contains(index) {
                context.stroke(Path(rect.insetBy(dx: 0.5, dy: 0.5)), with: .color(AOMColor.textGuide), style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
            } else {
                hatch(&context, rect, AOMColor.text.opacity(0.6))
            }
        }
        for zoom in zooms {
            let x = (zoom.time - start) * scale, side: CGFloat = isWhole ? 3 : 5, y = size.height - side - 2
            let mark = Path { $0.addLines([CGPoint(x: x, y: y - side), CGPoint(x: x + side, y: y), CGPoint(x: x, y: y + side), CGPoint(x: x - side, y: y)]); $0.closeSubpath() }
            context.fill(mark, with: .color(AOMColor.text))
        }
        if showsKeys, !isWhole {
            for key in keys where key.time + key.duration >= start && key.time <= start + size.width / scale {
                let pill = label(key, from: start, scale: scale)
                context.fill(Path(roundedRect: pill, cornerRadius: AOMRadius.well / 2), with: .color(AOMColor.raised))
                context.stroke(Path(roundedRect: pill.insetBy(dx: 0.5, dy: 0.5), cornerRadius: AOMRadius.well / 2), with: .color(AOMColor.hairline), lineWidth: 1)
                var inner = context
                inner.clip(to: Path(pill))
                inner.draw(Text(key.label).font(AOMFont.caption).foregroundStyle(AOMColor.text), at: CGPoint(x: pill.minX + AOMSpace.x1, y: pill.midY), anchor: .leading)
            }
        }
        if isWhole {
            let seen = window
            if seen.upperBound - seen.lowerBound < duration - 0.01 {
                context.stroke(Path(roundedRect: box(seen.lowerBound, seen.upperBound).insetBy(dx: 1, dy: 1), cornerRadius: AOMRadius.well / 2),
                               with: .color(AOMColor.textGuide), lineWidth: 1.5)
            }
        }
        context.fill(Path(CGRect(x: (playhead.time - start) * scale - 0.75, y: 0, width: 1.5, height: size.height)), with: .color(AOMColor.text))
    }

    private func label(_ key: AOMKeystrokeEvent, from start: Double, scale: Double) -> CGRect {
        CGRect(x: (key.time - start) * scale, y: 1, width: max(8, key.duration * scale), height: AOMFeatureSize.timelineLabels - 3)
    }

    private func hatch(_ context: inout GraphicsContext, _ rect: CGRect, _ color: Color) {
        context.drawLayer { layer in
            layer.clip(to: Path(rect))
            var lines = Path(), x = rect.minX - rect.height
            while x < rect.maxX {
                lines.move(to: CGPoint(x: x, y: rect.maxY))
                lines.addLine(to: CGPoint(x: x + rect.height, y: rect.minY))
                x += 5
            }
            layer.stroke(lines, with: .color(color), lineWidth: 1)
        }
    }

    // MARK: The hand

    private func drag(from start: Double, scale: Double, isWhole: Bool) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                if grab == nil {
                    hasKeys = true
                    note = nil
                    held = window
                    grab = hit(value.startLocation, from: start, scale: scale, isWhole: isWhole)
                    // A press on a pause or a cut is for it, not for the playhead.
                    if grab == .playhead, !isWhole, target(start + value.startLocation.x / scale) != nil { return }
                }
                let isClick = hypot(value.translation.width, value.translation.height) < 3
                let time = min(duration, max(0, start + value.location.x / scale))
                switch grab {
                case .edge(let id, let edge)? where !isClick: trim(id, edge, to: time)
                case .key(let id, let offset)? where !isClick:
                    guard let index = keys.firstIndex(where: { $0.id == id }) else { return }
                    keys[index] = AOMTimelineEdit.moved(keys[index], to: time - offset, duration: duration)
                    playhead.show(keys[index].time)
                case .keyEnd(let id)? where !isClick:
                    guard let index = keys.firstIndex(where: { $0.id == id }) else { return }
                    keys[index] = AOMTimelineEdit.ending(keys[index], at: time)
                    if keys[index].duration <= AOMTimelineEdit.shortest { note = "A label stays at least 0.2 seconds." }
                case .zoom(let id)? where !isClick:
                    guard let index = zooms.firstIndex(where: { $0.id == id }) else { return }
                    zooms[index].time = time
                    playhead.show(time)
                case .playhead? where !isClick || isWhole || target(time) == nil: playhead.show(time)
                default: break
                }
            }
            .onEnded { value in
                let time = start + value.startLocation.x / scale
                if grab == .playhead, !isWhole, hypot(value.translation.width, value.translation.height) < 3, let target = target(time) {
                    switch target {
                    case .pause(let index): toggle(index)
                    case .cut(let cut): edit(AOMTimelineEdit.restoring(cut, in: clips))
                    }
                }
                if case .zoom? = grab { zooms.sort { $0.time < $1.time } }
                grab = nil
                held = nil
            }
    }

    private enum Target { case pause(Int), cut(ClosedRange<Double>) }
    private func target(_ time: Double) -> Target? {
        if let index = pauses.firstIndex(where: { $0.contains(time) }) { return .pause(index) }
        return showsCuts ? cuts.first { $0.contains(time) }.map(Target.cut) : nil
    }

    private func hit(_ point: CGPoint, from start: Double, scale: Double, isWhole: Bool) -> Grab {
        let reach: CGFloat = 6
        if !isWhole, showsKeys, point.y < AOMFeatureSize.timelineLabels {
            for key in keys.reversed() {
                let pill = label(key, from: start, scale: scale)
                if abs(point.x - pill.maxX) < reach { return .keyEnd(key.id) }
                if pill.minX - 2...pill.maxX ~= point.x { return .key(key.id, by: start + point.x / scale - key.time) }
            }
        }
        if !isWhole, let zoom = zooms.first(where: { abs(($0.time - start) * scale - point.x) < reach }), point.y > AOMFeatureSize.timelineEnlarged - 16 {
            return .zoom(zoom.id)
        }
        // The nearest end within reach: two parts that touch have theirs side by side.
        let ends = clips.flatMap { clip in
            [(Grab.edge(clip.id, .start), (clip.start - start) * scale + 1), (Grab.edge(clip.id, .end), (clip.end - start) * scale - 1)]
        }
        if let near = ends.min(by: { abs($0.1 - point.x) < abs($1.1 - point.x) }), abs(near.1 - point.x) < reach { return near.0 }
        return .playhead
    }

    static func clock(_ time: Double) -> String {
        guard time.isFinite, time >= 0 else { return "0:00.0" }
        let tenths = Int((time * 10).rounded())
        return String(format: "%d:%02d.%d", tenths / 600, tenths / 10 % 60, tenths % 10)
    }
}
