import AOMCore
import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// 9.0: Recap's poster — the page's one hero. One sentence, three big numbers
/// each against your own last week, and the seven days as columns, in white on
/// Recap's rose (Fitness and Apple Music's Replay tell a week this way).
/// Second pass: the first was a grey box, half of it empty.
struct AOMRecapPoster: View {
    let recap: AOMRecap
    /// Drawn for a saved image: no button, nothing from other apps.
    var exporting = false
    var save: (() -> Void)?
    @Environment(\.aomContrast) private var contrast

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .bottom, spacing: AOMSpace.x8) {
                words
                Spacer(minLength: 0)
                // Clear of the button in the corner.
                bars.frame(width: AOMSize.recapBars.width).padding(.top, save == nil || exporting ? 0 : AOMSpace.x7)
            }
            VStack(alignment: .leading, spacing: AOMSpace.x5) {
                words
                bars
            }
        }
        .foregroundStyle(.white)
        .padding(AOMSpace.x6)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background {
            RoundedRectangle(cornerRadius: AOMRadius.panel, style: .continuous)
                .fill(AOMTint.color(AOMTint.poster))
                .aomCardShadow(!exporting)
        }
        .overlay(alignment: .topTrailing) {
            if let save, !exporting {
                Button(action: save) {
                    Label("Save as Image", systemImage: "square.and.arrow.down").labelStyle(.iconOnly)
                        .font(AOMFont.section)
                        .foregroundStyle(.white)
                        .frame(width: AOMSpace.x8, height: AOMSpace.x8)
                        .background(.black.opacity(0.22), in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(LauncherChipPressStyle())
                .help("Save this week's poster as a PNG; it has no app names or window titles")
                .padding(AOMSpace.x4)
            }
        }
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("recap.poster", [
            "figures": recap.figures.count, "days": recap.days.count, "firstWeek": recap.isFirstWeek,
            "compared": recap.figures.allSatisfy { $0.change != nil }, "total": recap.total
        ])
#endif
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x6) {
            VStack(alignment: .leading, spacing: AOMSpace.x1) {
                Text(recap.sentence)
                    .font(AOMFont.greeting)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                if recap.isFirstWeek { Text("Comparisons start after seven days").font(AOMFont.body) }
            }
            .padding(.trailing, AOMSpace.x10)
            HStack(alignment: .top, spacing: AOMSpace.x7) {
                ForEach(recap.figures) { figure in
                    VStack(alignment: .leading, spacing: 0) {
                        Text(figure.value.formatted()).font(AOMFont.recapNumber).contentTransition(.numericText())
                        Text(figure.title).font(AOMFont.body.weight(.medium))
                        if let change = figure.change { Text(change).font(AOMFont.callout) }
                    }
                    .lineLimit(1)
                    .fixedSize()
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private var bars: some View {
        let busiest = max(recap.days.map(\.count).max() ?? 0, 1)
        return HStack(alignment: .bottom, spacing: AOMSpace.x2) {
            ForEach(Array(recap.days.enumerated()), id: \.element.id) { index, day in
                let isToday = index == recap.days.count - 1
                VStack(spacing: AOMSpace.x1) {
                    Text(day.count > 0 ? day.count.formatted() : " ").font(AOMFont.callout.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.7)
                    RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous)
                        .fill(.white.opacity(isToday ? 1 : day.count > 0 ? 0.62 : 0.22))
                        .frame(maxWidth: AOMSize.recapColumnMax)
                        .frame(height: max(AOMSpace.x1, AOMSize.recapBars.height * CGFloat(day.count) / CGFloat(busiest)))
                    Text(isToday ? "Today" : day.start.formatted(.dateTime.weekday(.abbreviated)))
                        .font(AOMFont.callout.weight(isToday ? .bold : .regular))
                        .fixedSize()
                }
                .frame(maxWidth: .infinity)
            }
        }
        .frame(height: AOMSize.recapBars.height + AOMSpace.x12, alignment: .bottom)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("The last seven days")
        .accessibilityValue(recap.days.map { "\($0.start.formatted(.dateTime.weekday(.wide))) \($0.count)" }
            .joined(separator: ", "))
    }

    /// Pure: "Recap 2026-12-24.png", by the date here. 9.3.1: it was Greenwich's,
    /// yesterday's in Korea until nine in the morning.
    static func fileName(for date: Date, calendar: Calendar = .current) -> String {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        let day = gregorian.dateComponents([.year, .month, .day], from: date)
        return String(format: "Recap %04d-%02d-%02d.png", day.year ?? 0, day.month ?? 0, day.day ?? 0)
    }

    /// Renders the poster alone (no button) and asks where to save it.
    @MainActor static func saveImage(_ recap: AOMRecap, scheme: ColorScheme, done: @escaping (Bool) -> Void) {
        let poster = AOMRecapPoster(recap: recap, exporting: true)
            .frame(width: AOMSize.recapExportWidth)
            .padding(AOMSpace.x4)
            .background(AOMColor.canvas)
            .environment(\.colorScheme, scheme)
        let renderer = ImageRenderer(content: poster)
        renderer.scale = 2
        guard let image = renderer.nsImage, let tiff = image.tiffRepresentation,
              let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else {
            done(false)
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = fileName(for: Date())
        AOMOverlayActivation.begin(panel) { response in
            guard response == .OK, let url = panel.url else { return }
            done((try? png.write(to: url, options: .atomic)) != nil)
        }
    }
}

/// 9.0: hour × day for the last seven days as a punch card — a dot that grows
/// with the count, so the busy hours stand out by size and not only by shade.
/// Choosing one narrows the log below to that hour.
struct AOMRecapHeatmap: View {
    let heat: AOMRecap.Heat
    let now: Date
    @Binding var chosen: Date?

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
            ForEach(heat.days.indices, id: \.self) { day in
                let isToday = day == heat.days.count - 1
                HStack(spacing: 0) {
                    Text(isToday ? "Today" : heat.days[day].formatted(.dateTime.weekday(.abbreviated).day()))
                        .aomText(AOMFont.callout.weight(isToday ? .semibold : .regular), isToday ? AOMColor.text : AOMColor.textGuide)
                        .frame(width: AOMSize.recapHeatLabel, alignment: .leading)
                    ForEach(0..<24, id: \.self) { hour in cell(day: day, hour: hour) }
                }
            }
            HStack(spacing: 0) {
                Color.clear.frame(width: AOMSize.recapHeatLabel, height: 0)
                ForEach([0, 6, 12, 18], id: \.self) { hour in
                    Text(Self.hourLabel(hour))
                        .aomText(AOMFont.caption, AOMColor.textGuide)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .accessibilityHidden(true)
            if heat.busiest > 0 { legend }
        }
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("recap.heat", [
            "rows": heat.days.count, "columns": heat.counts.first?.count ?? 0,
            "busiest": heat.busiest, "chosen": chosen != nil
        ])
#endif
    }

    /// What a dot's size means and that it can be chosen (9.3.1, lead 11-37).
    private var legend: some View {
        HStack(spacing: AOMSpace.x1) {
            Text("Click a dot to show its hour in the log")
            Spacer(minLength: AOMSpace.x2)
            HStack(spacing: AOMSpace.x1) {
                Text("Fewer runs")
                ForEach([1, 4, 9], id: \.self) { count in
                    Circle().fill(AOMTint.rose.tile)
                        .frame(width: Self.dot(count: count, busiest: 9), height: Self.dot(count: count, busiest: 9))
                }
                Text("More")
            }
            .accessibilityHidden(true)
        }
        .aomText(AOMFont.caption, AOMColor.textGuide)
        .lineLimit(1)
        .padding(.top, AOMSpace.x2)
    }

    private func cell(day: Int, hour: Int) -> some View {
        let count = heat.counts[day][hour]
        let start = heat.start(day: day, hour: hour)
        let selected = start != nil && start == chosen
        return Cell(start: start, count: count, side: Self.dot(count: count, busiest: heat.busiest),
                    selected: selected, future: start.map { $0 > now } ?? true) { chosen = selected ? nil : start }
            .equatable()
    }

    /// One hour, drawn (and named) again only when something about it changed.
    private struct Cell: View, Equatable {
        let start: Date?
        let count: Int
        let side: CGFloat
        let selected: Bool
        let future: Bool
        let choose: () -> Void
        @Environment(\.aomContrast) private var contrast

        static func == (a: Self, b: Self) -> Bool {
            a.start == b.start && a.count == b.count && a.side == b.side && a.selected == b.selected && a.future == b.future
        }

        var body: some View {
            let label = AOMRecapHeatmap.cellLabel(start: start, count: count)
            Button(action: choose) {
                ZStack {
                    if count > 0 {
                        Circle().fill(AOMTint.rose.tile)
                    } else {
                        Circle().fill(AOMColor.textGuide.opacity(future ? 0.10 : contrast == .increased ? 0.6 : 0.28))
                    }
                }
                .frame(width: side, height: side)
                .overlay {
                    if selected {
                        Circle().strokeBorder(AOMColor.text, lineWidth: AOMSize.boardRule)
                            .frame(width: AOMSize.recapHeatCell, height: AOMSize.recapHeatCell)
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: AOMSize.recapHeatCell + AOMSpace.x0_5)
                .contentShape(Rectangle())
            }
            .buttonStyle(LauncherChipPressStyle())
            .disabled(future)
            .help(label)
            .accessibilityLabel(label)
            .accessibilityAddTraits(selected ? .isSelected : [])
        }
    }

    /// Pure: a dot's side. Its area grows with the count, from 8 pt for one
    /// run to the whole cell for the busiest hour; an empty hour is 4 pt.
    static func dot(count: Int, busiest: Int) -> CGFloat {
        guard count > 0 else { return AOMSpace.x1 }
        let share = min(1, Double(count) / Double(max(busiest, 1)))
        return AOMSpace.x2 + (AOMSize.recapHeatCell - AOMSpace.x2) * CGFloat(share.squareRoot())
    }

    static func hourLabel(_ hour: Int) -> String {
        var parts = DateComponents()
        parts.hour = hour
        let date = Calendar.current.date(from: parts) ?? Date()
        return date.formatted(.dateTime.hour())
    }

    /// "Tuesday 3 PM: 12 runs" — the count in words, not only a shade.
    static func cellLabel(start: Date?, count: Int) -> String {
        guard let start else { return "" }
        let when = start.formatted(.dateTime.weekday(.wide).hour())
        return "\(when): \(count == 0 ? "no runs" : "\(count.formatted()) \(count == 1 ? "run" : "runs")")"
    }
}
