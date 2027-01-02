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
    var jumpToLog: (() -> Void)?
    var save: (() -> Void)?
    @Environment(\.aomContrast) private var contrast

    var body: some View {
        Group {
            if exporting {
                poster
            } else {
                overview
            }
        }
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("recap.poster", [
            "figures": recap.figures.count, "days": recap.days.count, "firstWeek": recap.isFirstWeek,
            "compared": recap.figures.allSatisfy { $0.change != nil }, "total": recap.total
        ])
#endif
    }

    /// Match the seven calendar-day poster, the 24-hour rolling report and
    /// retained all-time chart to the actual scope, not a shared generic label.
    static func periodTitle(_ span: AOMRecap.Span) -> String {
        switch span {
        case .day: "Last 24 hours"
        case .week: "Today and the previous 6 days"
        case .all: "Recorded history"
        }
    }

    static func chartTitle(_ span: AOMRecap.Span) -> String {
        switch span {
        case .day: "Activity by 3-hour interval"
        case .week: "Activity by day"
        case .all: "Recent weeks of activity"
        }
    }

    private var overview: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x3) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: AOMSpace.x4) {
                    summaryHeading.fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: AOMSpace.x2)
                    overviewActions
                }
                VStack(alignment: .leading, spacing: AOMSpace.x2) {
                    summaryHeading
                    overviewActions
                }
            }
            ViewThatFits(in: .horizontal) {
                metrics
                VStack(alignment: .leading, spacing: AOMSpace.x2) {
                    ForEach(recap.figures) { figure in
                        HStack(alignment: .firstTextBaseline) {
                            Text(figure.isDuration ? "Focus time" : figure.title)
                                .aomText(AOMFont.body, AOMColor.textGuide)
                            Spacer()
                            Text(figure.displayValue).aomText(AOMFont.metricLarge, AOMColor.text)
                            if let change = figure.change {
                                Text(change).aomText(AOMFont.callout, AOMColor.textGuide)
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            AOMDivider()
            VStack(alignment: .leading, spacing: AOMSpace.x2) {
                Text(Self.chartTitle(recap.span)).aomText(AOMFont.section, AOMColor.text)
                    .accessibilityAddTraits(.isHeader)
                bars
                Text(recap.span == .all
                     ? "Bars count retained runs, captures and copies from up to eight recent weeks; totals above cover recorded history."
                     : "Bars count automation runs, captures and copies, not focus minutes.")
                    .aomText(AOMFont.callout, AOMColor.textGuide)
                    .fixedSize(horizontal: false, vertical: true)
                if let chooseDay {
                    if let selectedDay {
                        AOMFlowLayout(spacing: AOMSpace.x2) {
                            Label("Event log: \(selectedDay.formatted(date: .abbreviated, time: .omitted))", systemImage: "line.3.horizontal.decrease.circle")
                                .aomText(AOMFont.callout, AOMColor.text)
                            Button("Clear Day Filter") { chooseDay(selectedDay) }
                                .buttonStyle(AOMSoftButtonStyle())
                        }
                    } else {
                        Text("Choose a day in the chart to see its automation events in the log.")
                            .aomText(AOMFont.callout, AOMColor.textGuide)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    private var summaryHeading: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x1) {
            Text("Activity Summary").aomText(AOMFont.headline, AOMColor.text)
                .accessibilityAddTraits(.isHeader)
            Text(Self.periodTitle(recap.span)).aomText(AOMFont.callout, AOMColor.textGuide)
        }
    }

    private var overviewActions: some View {
        AOMFlowLayout(spacing: AOMSpace.x2) {
            if let jumpToLog {
                Button("Event Log", systemImage: "list.bullet.rectangle", action: jumpToLog)
                    .buttonStyle(AOMSoftButtonStyle())
                    .help("Jump to recorded automation events")
            }
            if let showsHours {
                AOMFoldButton("Runs by Hour", isExpanded: showsHours)
                    .help("Show when automations ran by hour")
            }
            if let save {
                Button("Save as Image…", systemImage: "square.and.arrow.down", action: save)
                    .buttonStyle(AOMSoftButtonStyle())
                    .help("Save a poster without app names or window titles")
            }
        }
    }

    private var metrics: some View {
        HStack(alignment: .top, spacing: AOMSpace.x5) {
            ForEach(recap.figures) { figure in
                VStack(alignment: .leading, spacing: AOMSpace.x1) {
                    Text(figure.isDuration ? "Focus time" : figure.title).aomText(AOMFont.body, AOMColor.textGuide)
                    Text(figure.displayValue).aomText(AOMFont.display, AOMColor.text)
                    if let change = figure.change { Text(change).aomText(AOMFont.callout, AOMColor.textGuide) }
                }
                .fixedSize(horizontal: true, vertical: false)
                .frame(maxWidth: .infinity, alignment: .leading)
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
