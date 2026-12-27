import AOMCore
import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The app shows its figures beside the chart. The coloured poster is
/// reserved for the exported PNG, without app names or window titles.
struct AOMRecapPoster: View {
    let recap: AOMRecap
    /// Drawn for a saved image: no button, nothing from other apps.
    var exporting = false
    /// In a low window: the run list under it stays in sight.
    var isLow = false
    var selectedDay: Date?
    var chooseDay: ((Date) -> Void)?
    var showsHours: Binding<Bool>?
    var save: (() -> Void)?
    @Environment(\.aomContrast) private var contrast

    var body: some View {
        Group {
            if exporting {
                poster
            } else {
                VStack(alignment: .leading, spacing: AOMSpace.x3) {
                    HStack {
                        Text(recap.span.barsTitle).aomText(AOMFont.cardTitle, AOMColor.text)
                            .accessibilityAddTraits(.isHeader)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: AOMSpace.x2)
                        if let showsHours {
                            AOMFoldButton("Runs by Hour", isExpanded: showsHours)
                                .help("Show when automations ran by hour")
                        }
                        if let save {
                            Button("Save as Image…", systemImage: "square.and.arrow.down", action: save)
                                .help("Save a poster without app names or window titles")
                        }
                    }
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: AOMSpace.x6) {
                            metrics.fixedSize()
                            Spacer(minLength: 0)
                            bars.frame(width: AOMSize.recapBars.width)
                        }
                        VStack(alignment: .leading, spacing: AOMSpace.x3) {
                            metrics
                            bars
                        }
                    }
                }
                .padding(.horizontal, AOMSpace.rowInset)
                .padding(.bottom, AOMSpace.x3)
                .overlay(alignment: .bottom) { Divider() }
            }
        }
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("recap.poster", [
            "figures": recap.figures.count, "days": recap.days.count, "firstWeek": recap.isFirstWeek,
            "compared": recap.figures.allSatisfy { $0.change != nil }, "total": recap.total
        ])
#endif
    }

    private var metrics: some View {
        HStack(alignment: .top, spacing: AOMSpace.x6) {
            ForEach(recap.figures) { figure in
                VStack(alignment: .leading, spacing: AOMSpace.x1) {
                    Text(figure.isDuration ? "Focus" : figure.title).aomText(AOMFont.body, AOMColor.textGuide)
                    Text(figure.displayValue).aomText(AOMFont.display, AOMColor.text)
                    if let change = figure.change { Text(change).aomText(AOMFont.callout, AOMColor.textGuide) }
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private var poster: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .bottom, spacing: AOMSpace.x8) {
                words
                Spacer(minLength: 0)
                bars.frame(width: AOMSize.recapBars.width)
            }
            VStack(alignment: .leading, spacing: AOMSpace.x5) {
                words
                bars
            }
        }
        .foregroundStyle(.white)
        .padding(isLow ? AOMSpace.x4 : AOMSpace.x6)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background {
            RoundedRectangle(cornerRadius: AOMRadius.panel, style: .continuous)
                .fill(AOMTint.color(AOMTint.poster))
                .aomCardShadow(!exporting)
        }
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: isLow ? AOMSpace.x3 : AOMSpace.x6) {
            VStack(alignment: .leading, spacing: AOMSpace.x1) {
                Text(recap.sentence)
                    .font(isLow ? AOMFont.sentence.weight(.bold) : AOMFont.greeting)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                if recap.isFirstWeek, recap.span != .all { Text("Comparisons start after seven days").font(AOMFont.body) }
            }
            .padding(.trailing, AOMSpace.x10)
            HStack(alignment: .top, spacing: AOMSpace.x7) {
                ForEach(Self.figures(recap, isLow: isLow)) { figure in
                    VStack(alignment: .leading, spacing: 0) {
                        Text(figure.value.formatted()).font(isLow ? AOMFont.sentence.weight(.bold) : AOMFont.recapNumber).contentTransition(.numericText())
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

    /// In a low window the total isn't told twice: the sentence has it.
    static func figures(_ recap: AOMRecap, isLow: Bool) -> [AOMRecap.Figure] {
        isLow && recap.total > 0 ? recap.figures.filter { $0.isDuration || $0.value != recap.total } : recap.figures
    }

    private var bars: some View {
        let busiest = max(recap.days.map(\.count).max() ?? 0, 1)
        let tall = exporting ? AOMSize.recapBars.height : isLow ? AOMSpace.x10 : AOMSize.recapBarsLow
        return HStack(alignment: .bottom, spacing: AOMSpace.x2) {
            ForEach(Array(recap.days.enumerated()), id: \.element.id) { index, day in
                let isLast = index == recap.days.count - 1
                let column = VStack(spacing: AOMSpace.x1) {
                    Text(day.count > 0 ? day.count.formatted() : " ").font(AOMFont.callout.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.7)
                    RoundedRectangle(cornerRadius: exporting ? AOMRadius.well : AOMRadius.control, style: .continuous)
                        .fill(exporting ? Color.white.opacity(isLast ? 1 : day.count > 0 ? 0.62 : 0.22)
                              : isLast ? AOMColor.accent : AOMColor.textGuide.opacity(contrast == .increased ? 1 : 0.55))
                        .frame(maxWidth: AOMSize.recapColumnMax)
                        .frame(height: day.count == 0 ? 1 : max(AOMSpace.x1, tall * CGFloat(day.count) / CGFloat(busiest)))
                    Text(recap.span.barTitle(day.start, isLast: isLast))
                        .font(AOMFont.callout.weight(isLast ? .bold : .regular))
                        .fixedSize()
                }
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
                if let chooseDay, !exporting {
                    Button { chooseDay(day.start) } label: { column }
                        .buttonStyle(.plain)
                        .overlay(alignment: .bottom) {
                            if selectedDay == day.start { Divider().overlay(AOMColor.accent) }
                        }
                        .accessibilityLabel(day.start.formatted(date: .abbreviated, time: .omitted))
                        .accessibilityValue("\(day.count) runs, captures and copies")
                        .accessibilityAddTraits(selectedDay == day.start ? .isSelected : [])
                        .help("Filter the event log to this day")
                } else { column }
            }
        }
        .foregroundStyle(exporting ? Color.white : AOMColor.text)
        .frame(height: tall + AOMSpace.x12, alignment: .bottom)
        .accessibilityElement(children: chooseDay == nil ? .ignore : .contain)
        .accessibilityLabel(recap.span.barsTitle)
        .accessibilityValue(chooseDay != nil ? "" : recap.days.map { "\(recap.span.barTitle($0.start, isLast: false)) \($0.count)" }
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
