import Foundation
import XCTest
@testable import AOMCore

final class FileReturnWordsTests: XCTestCase {
    private func previous(_ date: Date, now: Date, calendar: Calendar, locale: Locale) -> String {
        let f = DateFormatter()
        f.locale = locale
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        let day: String
        if calendar.isDate(date, inSameDayAs: now) {
            day = "Today"
        } else if calendar.isDate(date, inSameDayAs: FileReturnPlan.tomorrow(now, calendar: calendar)) {
            day = "Tomorrow"
        } else {
            f.setLocalizedDateFormatFromTemplate(calendar.isDate(date, equalTo: now, toGranularity: .year) ? "MMMd" : "yMMMd")
            day = f.string(from: date)
        }
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH:mm"
        let zone = calendar.timeZone
        return day + ", " + f.string(from: date) + (zone.identifier == TimeZone.current.identifier ? "" : " " + (zone.abbreviation(for: date) ?? zone.identifier))
    }

    func testTheTimeIsTheAppsOneClock() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 9)))
        let evening = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 19, minute: 51)))
        XCTAssertEqual(FileReturnPlan.words(evening, now: now, calendar: calendar, locale: Locale(identifier: "en_US")), "Today, 19:51")
    }

    func testDifferentZonesLocalesAndDates() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        for zone in ["Asia/Seoul", "America/New_York", TimeZone.current.identifier, "Europe/Paris"] {
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = try XCTUnwrap(TimeZone(identifier: zone))
            for lang in ["ko_KR", "en_US", "de_DE", "ja_JP"] {
                let locale = Locale(identifier: lang)
                for days in [-1, 0, 1, 3, 380] {
                    let when = now.addingTimeInterval(Double(days) * 86400)
                    XCTAssertEqual(FileReturnPlan.words(when, now: now, calendar: cal, locale: locale),
                                   previous(when, now: now, calendar: cal, locale: locale))
                }
            }
        }
    }

    func testFormatLauncherRows() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let dates = (0..<64).map { now.addingTimeInterval(27000 * Double($0)) }
        let calendar = Calendar.current, locale = Locale.current
        Speed99.compare("return-dates-64", before: {
            dates.map { self.previous($0, now: now, calendar: calendar, locale: locale) }
        }, after: {
            dates.map { FileReturnPlan.words($0, now: now, calendar: calendar, locale: locale) }
        })
    }
}
