import Foundation
import Testing
@testable import Transit

@MainActor
struct DateFilterHelpersNonGregorianTests {
    // T-2082: ISO YYYY-MM-DD input must be Gregorian whatever calendar the device uses.
    // Before the fix a Buddhist calendar parsed "2026-08-03" as Gregorian 1483-08-03.
    private static let auckland = TimeZone(identifier: "Pacific/Auckland")!

    private static func userCalendar(_ identifier: Calendar.Identifier) -> Calendar {
        var calendar = Calendar(identifier: identifier)
        calendar.timeZone = auckland
        return calendar
    }

    private static func gregorianStartOfDay(_ year: Int, _ month: Int, _ day: Int) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = auckland
        return calendar.date(from: DateComponents(year: year, month: month, day: day))!
    }

    @Test("ISO date parses as a Gregorian day under non-Gregorian user calendars", arguments: [
        Calendar.Identifier.buddhist, .japanese, .islamicUmmAlQura, .republicOfChina, .persian
    ])
    func isoDateParsesAsGregorianUnderNonGregorianCalendars(identifier: Calendar.Identifier) {
        let parsed = DateFilterHelpers.dateFromString(
            "2026-08-03", userCalendar: Self.userCalendar(identifier)
        )
        #expect(parsed == Self.gregorianStartOfDay(2026, 8, 3))
    }

    @Test func isoDateRoundTripsThroughGregorianFormatterUnderBuddhistCalendar() throws {
        let parsed = try #require(DateFilterHelpers.dateFromString(
            "2026-08-03", userCalendar: Self.userCalendar(.buddhist)
        ))
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withFullDate]
        formatter.timeZone = Self.auckland
        #expect(formatter.string(from: parsed) == "2026-08-03")
    }

    @Test func isoLeapDayAndInvalidDatesUnderJapaneseCalendar() {
        let japanese = Self.userCalendar(.japanese)
        #expect(DateFilterHelpers.dateFromString("2028-02-29", userCalendar: japanese)
            == Self.gregorianStartOfDay(2028, 2, 29))
        #expect(DateFilterHelpers.dateFromString("2026-02-29", userCalendar: japanese) == nil)
    }
}
