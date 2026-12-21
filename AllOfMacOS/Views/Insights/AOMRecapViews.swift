import AOMCore
import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// 9.0-h (spec §7): Recap's poster, 280 pt high and the page's full width —
/// one sentence in pageDisplay, three big numbers each against your own last
/// week, the seven days as bars, and "Save as Image" at the top right.
struct AOMRecapPoster: View {
    let recap: AOMRecap
    /// Drawn for a saved image: no button, nothing from other apps.
    var exporting = false
    var save: (() -> Void)?
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x4) {
            HStack(alignment: .firstTextBaseline, spacing: AOMSpace.x3) {
                Text(recap.sentence)
                    .font(AOMFont.pageDisplay)
                    .foregroundStyle(AOMColor.text)
                    .lineLimit(2)
                    .minimumScaleFactor(0.75)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: AOMSpace.x3)
                if let save, !exporting {
                    Button("Save as Image", systemImage: "square.and.arrow.down", action: save)
                        .buttonStyle(AOMSoftButtonStyle())
                        .controlSize(.large)
                        .fixedSize()
                        .help("Save this week's poster as a PNG; it has no app names or window titles")
                }
            }
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .bottom, spacing: AOMSpace.x6) {
                    figures
                    Spacer(minLength: AOMSpace.x4)
                    bars
                }
                VStack(alignment: .leading, spacing: AOMSpace.x3) {
                    figures
                    bars
                }
            }
            Spacer(minLength: 0)
            if recap.isFirstWeek {
                Text("First week: comparisons start after seven days")
                    .aomText(AOMFont.caption, AOMColor.textGuide)
            }
        }
        .padding(AOMSpace.x6)
        .frame(maxWidth: .infinity, minHeight: AOMSize.recapPoster, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: AOMRadius.card, style: .continuous).fill(AOMColor.group))
        .overlay {
            if contrast == .increased {
                RoundedRectangle(cornerRadius: AOMRadius.card, style: .continuous)
                    .strokeBorder(AOMColor.text.opacity(0.5), lineWidth: 1)
            }
        }
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("recap.poster", [
            "figures": recap.figures.count, "days": recap.days.count, "firstWeek": recap.isFirstWeek,
            "compared": recap.figures.allSatisfy { $0.change != nil }, "total": recap.total
        ])
#endif
    }

    private var figures: some View {
        HStack(alignment: .top, spacing: AOMSpace.x6) {
            ForEach(recap.figures) { figure in
                VStack(alignment: .leading, spacing: AOMSpace.x1) {
                    Text(figure.title)
                        .aomText(AOMFont.callout, AOMColor.textGuide)
                    Text(figure.value.formatted())
                        .font(AOMFont.recapNumber)
                        .foregroundStyle(AOMColor.text)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    if let change = figure.change {
                        Text(change)
                            .aomText(AOMFont.caption, AOMColor.textGuide)
                    }
                }
                .fixedSize()
                .accessibilityElement(children: .combine)
            }
        }
    }

    private var bars: some View {
        let busiest = max(recap.days.map(\.count).max() ?? 0, 1)
        return HStack(alignment: .bottom, spacing: AOMSpace.x1) {
            ForEach(Array(recap.days.enumerated()), id: \.element.id) { index, day in
                let isToday = index == recap.days.count - 1
                VStack(spacing: AOMSpace.x1) {
                    Capsule()
                        .fill(isToday ? AOMColor.accent : AOMColor.textGuide.opacity(contrast == .increased ? 0.7 : 0.35))
                        .frame(width: AOMSize.recapBarWidth,
                               height: max(AOMSpace.x0_5, AOMSize.recapBars * CGFloat(day.count) / CGFloat(busiest)))
                        .frame(height: AOMSize.recapBars, alignment: .bottom)
                    Text(isToday ? "Today" : day.start.formatted(.dateTime.weekday(.abbreviated)))
                        .aomText(AOMFont.caption, isToday ? AOMColor.text : AOMColor.textGuide)
                        .fixedSize()
                }
                .frame(minWidth: AOMSize.recapBarWidth * 2)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("The last seven days")
        .accessibilityValue(recap.days.map { "\($0.start.formatted(.dateTime.weekday(.wide))) \($0.count)" }
            .joined(separator: ", "))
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
        panel.nameFieldStringValue = "Recap \(Date().formatted(.iso8601.year().month().day())).png"
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            done((try? png.write(to: url, options: .atomic)) != nil)
        }
    }
}

/// 9.0-h (spec §7; Timing's time axis): hour × day for the last seven days.
/// Each square is one real hour; choosing it narrows the log below to it.
struct AOMRecapHeatmap: View {
    let heat: AOMRecap.Heat
    let now: Date
    @Binding var chosen: Date?
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x1) {
            HStack(spacing: 0) {
                Color.clear.frame(width: AOMSize.recapHeatLabel, height: 0)
                ForEach([0, 6, 12, 18], id: \.self) { hour in
                    Text(Self.hourLabel(hour))
                        .aomText(AOMFont.caption, AOMColor.textGuide)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .accessibilityHidden(true)
            ForEach(heat.days.indices, id: \.self) { day in
                HStack(spacing: AOMSpace.x0_5) {
                    Text(day == heat.days.count - 1 ? "Today" : heat.days[day].formatted(.dateTime.weekday(.abbreviated).day()))
                        .aomText(AOMFont.callout, day == heat.days.count - 1 ? AOMColor.text : AOMColor.textGuide)
                        .frame(width: AOMSize.recapHeatLabel, alignment: .leading)
                    ForEach(0..<24, id: \.self) { hour in cell(day: day, hour: hour) }
                }
            }
            HStack(spacing: AOMSpace.x2) {
                Text("Each square is one hour; choose one to see what ran")
                    .aomText(AOMFont.caption, AOMColor.textGuide)
                Spacer(minLength: AOMSpace.x2)
                Text("Fewer").aomText(AOMFont.caption, AOMColor.textGuide)
                ForEach([0.0, 0.34, 0.67, 1.0], id: \.self) { share in
                    RoundedRectangle(cornerRadius: AOMRadius.keycap, style: .continuous)
                        .fill(fill(share: share, any: share > 0))
                        .frame(width: AOMSize.recapHeatCell * 0.6, height: AOMSize.recapHeatCell * 0.6)
                }
                .accessibilityHidden(true)
                Text("More").aomText(AOMFont.caption, AOMColor.textGuide)
            }
            .padding(.top, AOMSpace.x2)
        }
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("recap.heat", [
            "rows": heat.days.count, "columns": heat.counts.first?.count ?? 0,
            "busiest": heat.busiest, "chosen": chosen != nil
        ])
#endif
    }

    private func cell(day: Int, hour: Int) -> some View {
        let count = heat.counts[day][hour]
        let start = heat.start(day: day, hour: hour)
        let selected = start != nil && start == chosen
        let future = start.map { $0 > now } ?? true
        let label = Self.cellLabel(start: start, count: count)
        return Button {
            chosen = selected ? nil : start
        } label: {
            RoundedRectangle(cornerRadius: AOMRadius.keycap, style: .continuous)
                .fill(future ? Color.clear : fill(share: Double(count) / Double(max(heat.busiest, 1)), any: count > 0))
                .overlay {
                    if selected {
                        RoundedRectangle(cornerRadius: AOMRadius.keycap, style: .continuous)
                            .strokeBorder(AOMColor.text, lineWidth: AOMSize.boardRule)
                    } else if contrast == .increased || future {
                        RoundedRectangle(cornerRadius: AOMRadius.keycap, style: .continuous)
                            .strokeBorder(AOMColor.textGuide.opacity(0.4), lineWidth: 1)
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: AOMSize.recapHeatCell)
                .contentShape(Rectangle())
        }
        .buttonStyle(LauncherChipPressStyle())
        .disabled(future)
        .help(label)
        .accessibilityLabel(label)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func fill(share: Double, any: Bool) -> Color {
        guard any else { return AOMColor.groupHover }
        let floor = contrast == .increased ? 0.45 : 0.22
        return AOMColor.accent.opacity(floor + (1 - floor) * min(max(share, 0), 1))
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
