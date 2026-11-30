import SwiftUI

// AOM 7.32 "Character" (docs/design-7.32.md): the pieces that let a page show
// its subject instead of describing it — a week of activity as a line, a
// gauge for a live quantity — drawn in the tool's own hue (colour as meaning,
// at most a handful of marks per view), with rounded numerals.

/// Pure: how many of `dates` fall on each of the last `days` calendar days,
/// oldest first, today last.
enum AOMDailyCounts {
    static func counts<S: Sequence>(_ dates: S, days: Int = 7, now: Date = Date(),
                                    calendar: Calendar = .current) -> [Int] where S.Element == Date {
        guard days > 0 else { return [] }
        let today = calendar.startOfDay(for: now)
        guard let first = calendar.date(byAdding: .day, value: -(days - 1), to: today) else { return Array(repeating: 0, count: days) }
        var counts = Array(repeating: 0, count: days)
        for date in dates where date >= first {
            let day = calendar.startOfDay(for: date)
            guard let offset = calendar.dateComponents([.day], from: first, to: day).day,
                  counts.indices.contains(offset) else { continue }
            counts[offset] += 1
        }
        return counts
    }

    /// "12 this week" style total for accessibility and help text.
    static func total(_ counts: [Int]) -> Int { counts.reduce(0, +) }
}

/// A week (or a minute) of values as a small line: wide and short, the last
/// value marked with a dot (dashboard practice: a sparkline beside its KPI,
/// endpoint dot, no axes). Nothing yet is a flat, faint baseline.
struct AOMSparkline: View {
    let values: [Double]
    var tint: Color = AOMColor.accent
    var lineWidth: CGFloat = 1.5
    /// Fixed top of the scale (CPU: 100); nil scales to the largest value.
    var ceiling: Double?

    init(_ values: [Double], tint: Color = AOMColor.accent, lineWidth: CGFloat = 1.5, ceiling: Double? = nil) {
        self.values = values
        self.tint = tint
        self.lineWidth = lineWidth
        self.ceiling = ceiling
    }

    init(counts: [Int], tint: Color = AOMColor.accent) {
        self.init(counts.map(Double.init), tint: tint)
    }

    private var isFlat: Bool { values.allSatisfy { $0 == 0 } }

    var body: some View {
        GeometryReader { geometry in
            let points = Self.points(values, in: geometry.size, ceiling: ceiling, inset: lineWidth + 2)
            ZStack {
                if points.count > 1 {
                    // The area under the line, very faint: weight without a second colour.
                    Path { path in
                        path.move(to: CGPoint(x: points[0].x, y: geometry.size.height))
                        points.forEach { path.addLine(to: $0) }
                        path.addLine(to: CGPoint(x: points[points.count - 1].x, y: geometry.size.height))
                        path.closeSubpath()
                    }
                    .fill(LinearGradient(colors: [tint.opacity(isFlat ? 0 : 0.18), tint.opacity(0)],
                                         startPoint: .top, endPoint: .bottom))
                    Path { path in
                        path.move(to: points[0])
                        points.dropFirst().forEach { path.addLine(to: $0) }
                    }
                    .stroke(isFlat ? AOMColor.textTertiary.opacity(0.6) : tint,
                            style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
                }
                if let last = points.last, !isFlat {
                    Circle().fill(tint).frame(width: lineWidth * 2.6, height: lineWidth * 2.6).position(last)
                }
            }
        }
        .accessibilityHidden(true)
    }

    /// Pure: the line's points in `size`, inset so the stroke and the dot fit.
    static func points(_ values: [Double], in size: CGSize, ceiling: Double? = nil, inset: CGFloat = 3) -> [CGPoint] {
        guard values.count > 1, size.width > inset * 2, size.height > inset * 2 else { return [] }
        let top = max(ceiling ?? (values.max() ?? 0), 1)
        let width = size.width - inset * 2, height = size.height - inset * 2
        return values.enumerated().map { index, value in
            let x = inset + width * CGFloat(index) / CGFloat(values.count - 1)
            let y = inset + height * (1 - CGFloat(min(max(value, 0), top) / top))
            return CGPoint(x: x, y: y)
        }
    }
}

/// A live quantity as a ring (Activity rings, iStat Menus): the value in
/// rounded numerals inside, the name under it. The ring turns to the warning
/// or danger colour past its thresholds, with the word in the label.
struct AOMRingGauge: View {
    let title: String
    /// 0…1.
    let fraction: Double
    let valueText: String
    var detail: String?
    var tint: Color = AOMColor.accent
    var warnAt: Double = 0.8
    var dangerAt: Double = 0.95
    var diameter: CGFloat = 64

    private var color: Color {
        fraction >= dangerAt ? AOMColor.danger : (fraction >= warnAt ? AOMColor.warning : tint)
    }

    var body: some View {
        VStack(spacing: AOMSpace.x2) {
            ZStack {
                Circle().stroke(AOMColor.track, lineWidth: 6)
                Circle()
                    .trim(from: 0, to: CGFloat(min(max(fraction, 0), 1)))
                    .stroke(color, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text(valueText)
                    .font(AOMFont.gaugeValue)
                    .foregroundStyle(AOMColor.text)
                    .minimumScaleFactor(0.7)
                    .lineLimit(1)
                    .padding(.horizontal, AOMSpace.x2)
            }
            .frame(width: diameter, height: diameter)
            VStack(spacing: 0) {
                Text(title).font(AOMFont.bodyEmphasis).foregroundStyle(AOMColor.text)
                if let detail {
                    Text(detail).font(AOMFont.callout).foregroundStyle(AOMColor.textSecondary).lineLimit(1)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue([valueText, detail].compactMap { $0 }.joined(separator: ", "))
    }
}

/// 7.32 (design-7.32 §2): a page's figures read as one phrase — "15 items,
/// 2 pinboards and 10 pinned" — instead of the middle-dot meta strings
/// ("15 items · 2 pinboards · 10 pinned") that read as template chrome.
enum AOMMeta {
    static func phrase(_ parts: [String]) -> String {
        ListFormatter.localizedString(byJoining: parts.filter { !$0.isEmpty })
    }
}

/// 7.32 (code-health compile timing): `cond ? [.isSelected, .isButton] : .isButton`
/// mixes an array literal and an implicit member in one ternary, which sent
/// the type checker through every `ExpressibleByArrayLiteral` overload — up to
/// 4.4 s for one view body on CI. One typed call says the same thing.
extension AccessibilityTraits {
    /// `base`, plus `.isSelected` when `selected`.
    static func aomSelected(_ selected: Bool, base: AccessibilityTraits = []) -> AccessibilityTraits {
        selected ? base.union(.isSelected) : base
    }

    /// `traits` when `condition`, none otherwise.
    static func aomIf(_ condition: Bool, _ traits: AccessibilityTraits) -> AccessibilityTraits {
        condition ? traits : []
    }
}
