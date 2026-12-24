import AOMCore
import SwiftUI

/// 9.0: when things ran, by hour: a dot whose area is the count, so the busy
/// hours stand out by size and not only by shade. 9.4 (U14): an hour without
/// runs has no dot, one in which the Mac slept is hatched, and the legend has
/// dots with their real counts. One thing to focus, not 168 buttons: the
/// arrows go from hour to hour and Return shows that hour in the log.
struct AOMRecapHeatmap: View {
    let heat: AOMRecap.Heat
    @Binding var chosen: AOMRecap.Slot?
    /// The same hours in figures.
    let isTable: Bool

    @State private var pointed: AOMRecap.Slot?
    @State private var cursor: AOMRecap.Slot?
    @FocusState private var isFocused: Bool

    private static let line = AOMSize.recapHeatCell + AOMSpace.x0_5

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
            HStack(alignment: .top, spacing: 0) {
                VStack(spacing: 0) {
                    ForEach(heat.rows.indices, id: \.self) { row in
                        Text(heat.rows[row].title)
                            .aomText(AOMFont.callout.weight(heat.rows[row].isToday ? .semibold : .regular), heat.rows[row].isToday ? AOMColor.text : AOMColor.textGuide)
                            .frame(width: AOMSize.recapHeatLabel, height: Self.line, alignment: .leading)
                    }
                }
                .accessibilityHidden(true)
                if isTable { figures } else { GeometryReader { proxy in dots(proxy.size) }.frame(height: Self.line * CGFloat(heat.rows.count)) }
            }
            hours
            legend.padding(.top, AOMSpace.x2)
        }
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("recap.heat", [
            "rows": heat.rows.count, "columns": heat.counts.first?.count ?? 0,
            "busiest": heat.busiest, "chosen": chosen != nil, "asTable": isTable, "legend": Self.legend(heat.busiest).count,
            "rests": heat.resting.joined().filter { $0 }.count
        ])
#endif
    }

    private var hours: some View {
        HStack(spacing: 0) {
            Color.clear.frame(width: AOMSize.recapHeatLabel, height: 0)
            ForEach([0, 6, 12, 18], id: \.self) { hour in
                Text(Self.hourLabel(hour))
                    .aomText(AOMFont.caption, AOMColor.textGuide)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if isTable { Text("All").aomText(AOMFont.caption, AOMColor.textGuide).frame(width: AOMSpace.x12, alignment: .trailing) }
        }
        .accessibilityHidden(true)
    }

    // MARK: Dots

    private func dots(_ size: CGSize) -> some View {
        Canvas { context, size in draw(context, size) }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let place): pointed = slot(at: place, size)
                case .ended: pointed = nil
                }
            }
            .gesture(SpatialTapGesture().onEnded { tap in
                isFocused = true
                guard let slot = slot(at: tap.location, size), heat.canChoose(slot) else { return }
                cursor = slot
                choose(slot)
            })
            .focusable()
            .focused($isFocused)
            .focusEffectDisabled()
            .aomFocusRing(isFocused, radius: AOMRadius.control)
            .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow], phases: [.down, .repeat], action: move)
            .onKeyPress(keys: [.return, .space]) { _ in
                guard let cursor, heat.canChoose(cursor) else { return .ignored }
                choose(cursor)
                return .handled
            }
            .onKeyPress(.escape) {
                guard chosen != nil else { return .ignored }
                chosen = nil
                return .handled
            }
            .accessibilityElement()
            .accessibilityLabel("What ran, by hour")
            .accessibilityValue(heat.words(cursor ?? chosen ?? heat.peak))
            .accessibilityHint("Return shows the hour in the log")
            .accessibilityAdjustableAction { direction in
                // From one hour with runs to the next.
                let busy = heat.busy, at = (cursor ?? chosen ?? heat.peak).flatMap { busy.firstIndex(of: $0) }
                guard let at else { cursor = busy.first; return }
                let next = direction == .increment ? at + 1 : at - 1
                if busy.indices.contains(next) { cursor = busy[next] }
            }
            .accessibilityAction { if let slot = cursor ?? heat.peak { choose(slot) } }
    }

    private func choose(_ slot: AOMRecap.Slot) { chosen = chosen == slot ? nil : slot }

    private func move(_ press: KeyPress) -> KeyPress.Result {
        guard !heat.rows.isEmpty else { return .ignored }
        guard var at = cursor ?? chosen else {
            cursor = heat.peak ?? .init(row: heat.rows.count - 1, hour: 0)
            return .handled
        }
        switch press.key {
        case .upArrow: at.row -= 1
        case .downArrow: at.row += 1
        case .leftArrow: at.hour -= 1
        default: at.hour += 1
        }
        // Past midnight is the next day.
        if at.hour < 0 { at = .init(row: at.row - 1, hour: 23) } else if at.hour > 23 { at = .init(row: at.row + 1, hour: 0) }
        guard heat.rows.indices.contains(at.row) else { return .handled }
        cursor = at
        return .handled
    }

    private func slot(at place: CGPoint, _ size: CGSize) -> AOMRecap.Slot? {
        let slot = AOMRecap.Slot(row: Int(place.y / Self.line), hour: Int(place.x / max(1, size.width / 24)))
        return heat.rows.indices.contains(slot.row) && (0..<24).contains(slot.hour) && place.x >= 0 && place.y >= 0 ? slot : nil
    }

    private func draw(_ context: GraphicsContext, _ size: CGSize) {
        let wide = size.width / 24
        for row in heat.rows.indices {
            let top = CGFloat(row) * Self.line
            context.fill(Path(CGRect(x: 0, y: top + Self.line - 1, width: size.width, height: 1)), with: .color(AOMColor.hairline))
            for hour in 0..<24 {
                let slot = AOMRecap.Slot(row: row, hour: hour), cell = CGRect(x: CGFloat(hour) * wide, y: top, width: wide, height: Self.line)
                let count = heat.counts[row][hour]
                if count == 0, heat.resting[row][hour] { Self.hatch(context, cell) }
                let side = Self.dot(count: count, busiest: heat.busiest)
                if side > 0 {
                    context.fill(Path(ellipseIn: CGRect(x: cell.midX - side / 2, y: cell.midY - side / 2, width: side, height: side)), with: .color(AOMTint.rose.tile))
                }
                if slot == chosen || slot == cursor && isFocused || slot == pointed && heat.canChoose(slot) {
                    let ring = CGRect(x: cell.midX - AOMSize.recapHeatCell / 2, y: cell.midY - AOMSize.recapHeatCell / 2,
                                      width: AOMSize.recapHeatCell, height: AOMSize.recapHeatCell).insetBy(dx: 1, dy: 1)
                    context.stroke(Path(roundedRect: ring, cornerRadius: AOMSpace.x1), with: .color(slot == chosen ? AOMColor.text : AOMColor.textGuide),
                                   lineWidth: slot == chosen ? AOMSize.boardRule : 1)
                }
            }
        }
    }

    /// Lines at a slant: nothing could run.
    static func hatch(_ context: GraphicsContext, _ cell: CGRect) {
        var lines = Path()
        let room = cell.insetBy(dx: 0, dy: AOMSpace.x1), step = AOMSpace.x1 + AOMSpace.x0_5
        // On one grid for all cells, so that neighbours join.
        var at = (room.minX / step).rounded(.down) * step - room.height
        while at < room.maxX {
            lines.move(to: CGPoint(x: at, y: room.maxY))
            lines.addLine(to: CGPoint(x: at + room.height, y: room.minY))
            at += step
        }
        var inside = context
        inside.clip(to: Path(room))
        inside.stroke(lines, with: .color(AOMColor.openTick), lineWidth: 1)
    }

    /// Pure: a dot's side. Its area is the count's share of the busiest
    /// hour's; no runs, no dot.
    static func dot(count: Int, busiest: Int) -> CGFloat {
        guard count > 0 else { return 0 }
        let share = min(1, Double(count) / Double(max(busiest, 1)))
        return max(AOMSpace.x1, AOMSize.recapHeatCell * CGFloat(share.squareRoot()))
    }

    // MARK: Figures

    private var figures: some View {
        VStack(spacing: 0) {
            ForEach(heat.rows.indices, id: \.self) { row in
                HStack(spacing: 0) {
                    ForEach(0..<24, id: \.self) { hour in
                        let count = heat.counts[row][hour]
                        Text(count > 0 ? count.formatted() : heat.resting[row][hour] ? "–" : "")
                            .aomText(AOMFont.caption.monospacedDigit(), count > 0 ? AOMColor.text : AOMColor.textGuide)
                            .minimumScaleFactor(0.7).frame(maxWidth: .infinity)
                    }
                    Text(heat.counts[row].reduce(0, +).formatted())
                        .aomText(AOMFont.headline.monospacedDigit(), AOMColor.text).frame(width: AOMSpace.x12, alignment: .trailing)
                }
                .lineLimit(1)
                .frame(height: Self.line)
                .overlay(alignment: .bottom) { Rectangle().fill(AOMColor.hairline).frame(height: 1) }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(heat.rows[row].spoken)
                .accessibilityValue(heat.spoken(row: row))
            }
        }
    }

    // MARK: What it means

    /// Pure: up to four counts whose dots stand beside each other.
    static func legend(_ busiest: Int) -> [Int] {
        guard busiest > 0 else { return [] }
        var counts: [Int] = []
        for count in [1, Int((Double(busiest) / 4).rounded()), Int((Double(busiest) / 2).rounded()), busiest] where count > (counts.last ?? 0) { counts.append(count) }
        return counts
    }

    /// The hour under the pointer or the keys, else what to do; then the sizes.
    private var legend: some View {
        HStack(spacing: AOMSpace.x3) {
            Text(pointed.map(heat.label) ?? (isFocused ? cursor.map(heat.label) : nil) ?? "Click an hour to show it in the log")
                .contentTransition(.identity)
            Spacer(minLength: AOMSpace.x2)
            if heat.resting.joined().contains(true) {
                HStack(spacing: AOMSpace.x1) {
                    if isTable { Text("–") } else {
                        Canvas { context, size in Self.hatch(context, CGRect(origin: .zero, size: size)) }
                            .frame(width: AOMSize.recapHeatCell, height: AOMSize.recapHeatCell)
                    }
                    Text("Asleep or closed")
                }
                .accessibilityElement(children: .combine)
            }
            if !isTable {
                ForEach(Self.legend(heat.busiest), id: \.self) { count in
                    HStack(spacing: AOMSpace.x1) {
                        Circle().fill(AOMTint.rose.tile).frame(width: Self.dot(count: count, busiest: heat.busiest), height: Self.dot(count: count, busiest: heat.busiest))
                        Text(count == heat.busiest ? "\(count.formatted()) \(count == 1 ? "run" : "runs")" : count.formatted()).monospacedDigit()
                    }
                }
                .accessibilityHidden(true)
            }
        }
        .aomText(AOMFont.caption, AOMColor.textGuide)
        .lineLimit(1)
        .frame(minHeight: AOMSize.recapHeatCell)
    }

    static func hourLabel(_ hour: Int) -> String {
        var parts = DateComponents()
        parts.hour = hour
        let date = Calendar.current.date(from: parts) ?? Date()
        return date.formatted(.dateTime.hour())
    }
}
