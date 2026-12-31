import SwiftUI

/// 9.16: a day from a month, drawn like the panel's own. macOS's graphical
/// picker stands in a square white box with small figures. The arrow keys move
/// by a day and a week, as in macOS's.
struct AOMDayPicker: View {
    /// The time of the day is kept.
    @Binding var date: Date
    @State private var month: Date
    @FocusState private var focused: Bool
    private var calendar: Calendar { .current }

    init(date: Binding<Date>) {
        _date = date
        _month = State(initialValue: date.wrappedValue)
    }

    /// Pure: `day` at `date`'s time; nil before `today`.
    static func moved(_ date: Date, to day: Date, today: Date, calendar: Calendar = .current) -> Date? {
        guard calendar.startOfDay(for: day) >= calendar.startOfDay(for: today) else { return nil }
        let time = calendar.dateComponents([.hour, .minute], from: date)
        return calendar.date(bySettingHour: time.hour ?? 0, minute: time.minute ?? 0, second: 0, of: day)
    }

    private func choose(_ day: Date) {
        guard let new = Self.moved(date, to: day, today: Date(), calendar: calendar) else { return }
        date = new
        month = new
    }

    private func turn(_ months: Int) {
        if let new = calendar.date(byAdding: .month, value: months, to: month) { month = new }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AOMSpace.x1) {
            HStack(spacing: AOMSpace.x1) {
                Text(month, format: .dateTime.month(.wide).year()).aomText(AOMFont.body.weight(.semibold), AOMColor.text)
                Spacer(minLength: AOMSpace.x2)
                AOMIconButton("chevron.left", label: "Previous Month") { turn(-1) }
                    .disabled(calendar.compare(month, to: Date(), toGranularity: .month) != .orderedDescending)
                AOMIconButton("chevron.right", label: "Next Month") { turn(1) }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: AOMSpace.x0_5) {
                ForEach(Array(PanelCalendar.weekdaySymbols(calendar: calendar).enumerated()), id: \.offset) { _, name in
                    Text(name).aomText(AOMFont.callout, AOMColor.textGuide).accessibilityHidden(true)
                }
                // Always six weeks, so the window stands still from month to month.
                let cells = PanelCalendar.cells(for: month, calendar: calendar)
                ForEach(0..<42, id: \.self) { index in
                    if index < cells.count, let day = cells[index] { cell(day) } else {
                        Color.clear.frame(height: AOMSpace.x8).accessibilityHidden(true)
                    }
                }
            }
            .focusable()
            .focused($focused)
            .focusEffectDisabled()
            .onMoveCommand { direction in
                let days = switch direction { case .left: -1; case .right: 1; case .up: -7; case .down: 7; @unknown default: 0 }
                if let day = calendar.date(byAdding: .day, value: days, to: date) { choose(day) }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Day")
    }

    private func cell(_ day: Date) -> some View {
        let chosen = calendar.isDate(day, inSameDayAs: date), isToday = calendar.isDateInToday(day)
        let past = calendar.startOfDay(for: day) < calendar.startOfDay(for: Date())
        return Button { choose(day) } label: {
            Text("\(calendar.component(.day, from: day))")
                .aomText(AOMFont.body.monospacedDigit().weight(chosen || isToday ? .semibold : .regular),
                         chosen ? AOMColor.onAccent(AOMColor.accent) : isToday ? AOMColor.accent : AOMColor.text)
                .frame(width: AOMSpace.x8, height: AOMSpace.x8)
                .background(chosen ? AOMColor.accent : Color.clear, in: Circle())
                .overlay { if chosen, focused { Circle().strokeBorder(AOMColor.focusRing, lineWidth: 2).padding(-2) } }
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(past)
        .opacity(past ? AOMDim.off : 1)
        .accessibilityLabel(Text(day, format: .dateTime.weekday(.wide).month(.wide).day()))
        .accessibilityAddTraits(.aomSelected(chosen))
    }
}
