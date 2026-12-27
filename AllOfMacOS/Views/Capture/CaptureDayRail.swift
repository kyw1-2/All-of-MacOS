import AOMCore
import SwiftUI

/// The days there are captures of, down the gallery's edge (9.4): a line for
/// each, as long as there is much of it, with the date where a month or a week
/// begins. A press or a drag goes to that day. A scroll bar says how far down
/// one is, not when.
struct CaptureDayRail: View {
    let days: [AOMDayRail.Day]
    let go: (AOMDayRail.Day) -> Void
    @State private var under: Int?
    @State private var last: Int?
    /// The day VoiceOver is at.
    @State private var spoken = 0

    static let width: CGFloat = 44
    private static let tallest: CGFloat = 26

    var body: some View {
        GeometryReader { geometry in
            let step = min(Self.tallest, geometry.size.height / CGFloat(max(1, days.count)))
            let most = Double(days.map(\.count).max() ?? 1)
            VStack(alignment: .trailing, spacing: 0) {
                ForEach(Array(days.enumerated()), id: \.element.id) { index, day in
                    HStack(spacing: AOMSpace.x1) {
                        if under == index || isNamed(index, step: step) {
                            Text(name(day)).aomText(under == index ? AOMFont.caption.weight(.semibold) : AOMFont.caption,
                                                    under == index ? AOMColor.text : AOMColor.textGuide)
                                .monospacedDigit().fixedSize()
                        }
                        Capsule().fill(under == index ? AOMColor.accent : AOMColor.openTick)
                            .frame(width: 6 + 12 * CGFloat(Double(day.count) / most), height: 2)
                    }
                    .frame(height: step)
                }
            }
            .frame(width: Self.width, alignment: .trailing)
            .frame(maxHeight: .infinity, alignment: .top)
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                if case .active(let point) = phase { under = AOMDayRail.index(at: point.y, step: step, count: days.count) } else { under = nil }
            }
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                guard let index = AOMDayRail.index(at: value.location.y, step: step, count: days.count), index != last else { return }
                under = index
                last = index
                go(days[index])
            }.onEnded { _ in last = nil })
        }
        .frame(width: Self.width)
        .padding(.vertical, AOMSpace.x4)
        .help(under.flatMap { days.indices.contains($0) ? days[$0] : nil }.map(words) ?? "Days with captures")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Go to a day")
        // 9.6.2: every day, one after the other; there were actions for twelve.
        .accessibilityValue(days.indices.contains(spoken) ? words(days[spoken]) : "")
        .accessibilityAdjustableAction { direction in
            let next = min(max(spoken + (direction == .increment ? 1 : -1), 0), days.count - 1)
            guard days.indices.contains(next), next != spoken else { return }
            spoken = next
            go(days[next])
        }
    }

    /// The first, and then where there is room and a week or more has passed.
    private func isNamed(_ index: Int, step: CGFloat) -> Bool {
        let every = max(1, Int((18 / max(1, step)).rounded(.up)))
        return index % every == 0
    }

    private func name(_ day: AOMDayRail.Day) -> String { day.day.formatted(.dateTime.month(.defaultDigits).day()) }

    private func words(_ day: AOMDayRail.Day) -> String {
        "\(day.day.formatted(date: .abbreviated, time: .omitted)), \(day.count) \(day.count == 1 ? "capture" : "captures")"
    }
}
