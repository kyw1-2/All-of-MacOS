import AOMCore
import SwiftUI

/// 9.0 (second pass): Today opens on the sky at this hour — the greeting and
/// the date in white, what comes next on the right, and the day from 09 to 24
/// along the bottom, with the sun or moon where it is. The one hero of the
/// page; everything under it is a plain white card.
struct AOMSkyCard: View {
    let now: Date
    let greeting: String
    /// "4 modules on", "Paused": the engine in words.
    let status: String
    let blocks: [AOMRibbonBlock]
    let nowHour: Double
    let next: AOMBoardItem?
    let open: (AOMBoardItem) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x5) {
            HStack(alignment: .top, spacing: AOMSpace.x5) {
                VStack(alignment: .leading, spacing: AOMSpace.x1) {
                    Text(greeting)
                        .font(AOMFont.greeting)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Text(now.formatted(.dateTime.weekday(.wide).month(.wide).day()))
                        .font(AOMFont.section)
                    Text(status)
                        .font(AOMFont.callout)
                        .padding(.top, AOMSpace.x0_5)
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if let next { nextButton(next) }
            }
            AOMSkyRibbon(blocks: blocks, nowHour: nowHour)
        }
        .foregroundStyle(.white)
        .padding(AOMSpace.x5)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background { AOMSkyBackdrop(sky: AOMDaySky.at(now)) }
        .clipShape(RoundedRectangle(cornerRadius: AOMRadius.hero, style: .continuous))
        .shadow(color: AOMColor.cardShadow.opacity(0.16), radius: 14, y: 6)
        .accessibilityElement(children: .contain)
#if DEBUG || AOM_INTERNAL_PREVIEWS
        .aomPreviewSection("today.sky", ["phase": AOMDaySky.at(now).phase.rawValue, "next": next != nil, "blocks": blocks.count])
#endif
    }

    private func nextButton(_ item: AOMBoardItem) -> some View {
        Button { open(item) } label: {
            VStack(alignment: .leading, spacing: AOMSpace.x0_5) {
                Text(item.status == .now ? "Now" : item.status == .waiting ? "Waiting for you" : "Next")
                    .font(AOMFont.callout.weight(.semibold))
                HStack(alignment: .firstTextBaseline, spacing: AOMSpace.x2) {
                    Text(item.timeLabel(now: now)).font(AOMFont.focusNumber)
                    if let wait = AOMTodayBoard.countdown(to: item, now: now) { Text(wait).font(AOMFont.callout) }
                }
                Text(item.title).font(AOMFont.section).lineLimit(1)
                if !item.detail.isEmpty { Text(item.detail).font(AOMFont.callout).lineLimit(1) }
            }
            .padding(.horizontal, AOMSpace.x4)
            .padding(.vertical, AOMSpace.x3)
            .frame(width: AOMSize.skyNext, alignment: .leading)
            .background(.black.opacity(0.24), in: RoundedRectangle(cornerRadius: AOMRadius.card, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: AOMRadius.card, style: .continuous).strokeBorder(.white.opacity(0.18), lineWidth: 0.5)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(LauncherChipPressStyle())
        .accessibilityElement(children: .combine)
    }
}

/// The gradient, the stars and the sun or moon; plain colour with Increase
/// Contrast. Drawn once per minute at most, so it costs nothing at rest.
private struct AOMSkyBackdrop: View {
    let sky: AOMDaySky
    @Environment(\.colorSchemeContrast) private var contrast

    private func color(_ rgb: AOMRGB) -> Color { Color(.sRGB, red: rgb.r, green: rgb.g, blue: rgb.b) }

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .topLeading) {
                LinearGradient(colors: contrast == .increased ? [color(sky.top), color(sky.top)] : [color(sky.top), color(sky.bottom)],
                               startPoint: .top, endPoint: .bottom)
                if contrast != .increased {
                    if sky.starlight > 0 { stars }
                    // Between the greeting and the next thing, never behind type.
                    light.position(x: proxy.size.width * (0.44 + 0.18 * sky.x), y: proxy.size.height * (0.56 - 0.36 * sky.y))
                }
            }
        }
        .accessibilityHidden(true)
    }

    /// Only in the open sky between the greeting and the next thing, above the
    /// day: a star beside a word reads as a full stop.
    private var stars: some View {
        Canvas { context, size in
            let clear = CGRect(x: AOMSize.skyNext + AOMSpace.x10, y: 0,
                               width: size.width - 2 * (AOMSize.skyNext + AOMSpace.x10), height: size.height * 0.56)
            guard clear.width > 0 else { return }
            for star in AOMDaySky.stars {
                let spot = CGRect(x: clear.minX + star.x * clear.width, y: star.y * clear.height, width: star.size, height: star.size)
                context.fill(Path(ellipseIn: spot), with: .color(.white.opacity(0.8 * sky.starlight)))
            }
        }
    }

    @ViewBuilder private var light: some View {
        if sky.isSun {
            Circle()
                .fill(RadialGradient(colors: [.white, Color(.sRGB, red: 1, green: 0.93, blue: 0.68)], center: .center,
                                     startRadius: 0, endRadius: AOMSize.skyLight / 2))
                .frame(width: AOMSize.skyLight, height: AOMSize.skyLight)
                .shadow(color: Color(.sRGB, red: 1, green: 0.88, blue: 0.55, opacity: 0.9), radius: 22)
                .shadow(color: Color(.sRGB, red: 1, green: 0.88, blue: 0.55, opacity: 0.5), radius: 60)
        } else {
            Image(systemName: "moon.fill")
                .font(AOMFont.hero)
                .foregroundStyle(.white)
                .shadow(color: .white.opacity(0.6), radius: 16)
        }
    }
}

/// The day from 09 to 24 on the sky: what is still to come as white blocks
/// with dark type, what has passed as faint ones, the hour as a line.
private struct AOMSkyRibbon: View {
    let blocks: [AOMRibbonBlock]
    let nowHour: Double

    private var lanes: Int { min(AOMDayRibbon.laneLimit, (blocks.map(\.lane).max() ?? 0) + 1) }

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x1) {
            GeometryReader { geometry in
                let width = geometry.size.width
                ZStack(alignment: .topLeading) {
                    ForEach(blocks) { block in blockView(block, width: width) }
                    if AOMDayRibbon.hours.contains(nowHour) {
                        Capsule().fill(.white)
                            .frame(width: AOMSize.boardRule)
                            .shadow(color: .black.opacity(0.4), radius: 2)
                            .offset(x: width * AOMDayRibbon.position(nowHour))
                            .accessibilityLabel("Now, \(AOMDayRibbonView.clock(nowHour))")
                    }
                }
            }
            .frame(height: AOMSize.ribbonLane * CGFloat(max(1, lanes)))
            GeometryReader { geometry in
                ForEach(AOMDayRibbon.ticks, id: \.self) { tick in
                    Text(String(format: "%02d", tick))
                        .font(AOMFont.caption.monospacedDigit())
                        .fixedSize()
                        .offset(x: geometry.size.width * AOMDayRibbon.position(Double(tick)) - (tick == AOMDayRibbon.ticks.last ? AOMSpace.x4 : 0))
                }
            }
            .frame(height: AOMSpace.x4)
            .accessibilityHidden(true)
        }
        .padding(.horizontal, AOMSpace.x3)
        .padding(.top, AOMSpace.x2)
        .padding(.bottom, AOMSpace.x1)
        .background(.black.opacity(0.32), in: RoundedRectangle(cornerRadius: AOMRadius.dropZone, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Today from 09 to 24")
    }

    private func blockView(_ block: AOMRibbonBlock, width: CGFloat) -> some View {
        let past = block.end <= nowHour
        let x = width * AOMDayRibbon.position(block.start)
        let w = max(AOMSpace.x2, width * (AOMDayRibbon.position(block.end) - AOMDayRibbon.position(block.start)))
        return HStack(spacing: AOMSpace.x1) {
            Capsule().fill(AOMDayRibbonView.color(block.kind)).frame(width: 3)
            // Too narrow for a word: the bar and the tooltip name it.
            if w >= AOMSize.ribbonLabelMin {
                Text(block.title)
                    .font(AOMFont.caption.weight(.medium))
                    .foregroundStyle(past ? Color.white : Color.black.opacity(0.86))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, AOMSpace.x0_5)
        .padding(.vertical, 3)
        .frame(width: w, height: AOMSize.ribbonLane - AOMSpace.x0_5)
        .background(.white.opacity(past ? 0.18 : 0.94), in: RoundedRectangle(cornerRadius: AOMRadius.control, style: .continuous))
        .clipped()
        .offset(x: x, y: CGFloat(block.lane) * AOMSize.ribbonLane)
        .help("\(block.title), \(AOMDayRibbonView.clock(block.start)) to \(AOMDayRibbonView.clock(block.end))")
        .accessibilityElement()
        .accessibilityLabel("\(block.title), \(AOMDayRibbonView.clock(block.start)) to \(AOMDayRibbonView.clock(block.end))")
    }
}
