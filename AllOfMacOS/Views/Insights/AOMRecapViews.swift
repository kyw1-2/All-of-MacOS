import AOMCore
import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// 9.0: Recap's poster — the page's one hero. One sentence, three big numbers
/// each against your own last week, and the seven days as columns (9.4: or
/// whichever period the page shows), in white on
/// Recap's rose (Fitness and Apple Music's Replay tell a week this way).
/// Second pass: the first was a grey box, half of it empty.
struct AOMRecapPoster: View {
    let recap: AOMRecap
    /// Drawn for a saved image: no button, nothing from other apps.
    var exporting = false
    /// In a low window: the run list under it stays in sight.
    var isLow = false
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
        .padding(isLow ? AOMSpace.x4 : AOMSpace.x6)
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
                .help("Save the poster as a PNG; it has no app names or window titles")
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
        isLow && recap.total > 0 ? recap.figures.filter { $0.value != recap.total } : recap.figures
    }

    private var bars: some View {
        let busiest = max(recap.days.map(\.count).max() ?? 0, 1)
        let tall = isLow ? AOMSize.recapBarsLow : AOMSize.recapBars.height
        return HStack(alignment: .bottom, spacing: AOMSpace.x2) {
            ForEach(Array(recap.days.enumerated()), id: \.element.id) { index, day in
                let isLast = index == recap.days.count - 1
                VStack(spacing: AOMSpace.x1) {
                    Text(day.count > 0 ? day.count.formatted() : " ").font(AOMFont.callout.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.7)
                    RoundedRectangle(cornerRadius: AOMRadius.well, style: .continuous)
                        .fill(.white.opacity(isLast ? 1 : day.count > 0 ? 0.62 : 0.22))
                        .frame(maxWidth: AOMSize.recapColumnMax)
                        .frame(height: max(AOMSpace.x1, tall * CGFloat(day.count) / CGFloat(busiest)))
                    Text(recap.span.barTitle(day.start, isLast: isLast))
                        .font(AOMFont.callout.weight(isLast ? .bold : .regular))
                        .fixedSize()
                }
                .frame(maxWidth: .infinity)
            }
        }
        .frame(height: tall + AOMSpace.x12, alignment: .bottom)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(recap.span.barsTitle)
        .accessibilityValue(recap.days.map { "\(recap.span.barTitle($0.start, isLast: false)) \($0.count)" }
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
