import Foundation

/// What stands large on Today: the thing that is on, or the next one, with when
/// it is and how long there is until it. Pure.
public struct AOMTodayLead: Equatable {
    public let item: AOMBoardItem
    /// "in 35 min", "25 min left", "D-19", "Due".
    public let when: String
    /// "10:00–11:30", "18:30", "Jan 21"; empty for what has no time.
    public let span: String

    /// The first of the board that is on or to come. What waits for an answer
    /// stands over the page on its own, and what is over is no lead.
    /// - Parameter ends: when a thing of the board is over, by its id.
    public static func of(_ rows: [AOMBoardItem], ends: [String: Date] = [:], now: Date, calendar: Calendar = .current,
                          locale: Locale = .current) -> AOMTodayLead? {
        guard let item = rows.first(where: { $0.status != .waiting && $0.status != .past }) else { return nil }
        let end = ends[item.id]
        let time = item.date == nil ? "" : item.timeLabel(now: now, calendar: calendar, locale: locale)
        let span = if let date = item.date, let end, !item.allDay, end > date, calendar.isDate(date, inSameDayAs: now) {
            AOMDayRibbon.clock(of: date ..< end, calendar: calendar)
        } else { time }
        return AOMTodayLead(item: item, when: item.status == .now ? left(until: end, now: now) ?? item.status.word
                                : AOMTodayBoard.ending(of: item, now: now, calendar: calendar), span: span)
    }

    /// "25 min left", "1 h 5 min left"; nil without an end to come.
    static func left(until end: Date?, now: Date) -> String? {
        guard let end, end > now else { return nil }
        let minutes = Int((end.timeIntervalSince(now) / 60).rounded(.up))
        if minutes < 60 { return "\(minutes) min left" }
        return minutes % 60 == 0 ? "\(minutes / 60) h left" : "\(minutes / 60) h \(minutes % 60) min left"
    }
}
