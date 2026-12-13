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

    // The absolute range comparison always uses the host time zone, so this case keeps the
    // host zone on the Buddhist user calendar instead of Auckland.
    @Test func parsedIsoRangeMatchesGregorianDaysUnderBuddhistCalendar() throws {
        let hostZone = Calendar.current.timeZone
        var buddhist = Calendar(identifier: .buddhist)
        buddhist.timeZone = hostZone
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = hostZone

        let from = try #require(DateFilterHelpers.dateFromString("2026-08-03", userCalendar: buddhist))
        let toDate = try #require(DateFilterHelpers.dateFromString("2026-08-04", userCalendar: buddhist))
        let range = DateFilterHelpers.DateRange.absolute(from: from, toDate: toDate)

        func noon(_ day: Int) throws -> Date {
            try #require(gregorian.date(from: DateComponents(year: 2026, month: 8, day: day, hour: 12)))
        }

        #expect(DateFilterHelpers.dateInRange(try noon(3), range: range))
        #expect(DateFilterHelpers.dateInRange(try noon(4), range: range))
        #expect(!DateFilterHelpers.dateInRange(try noon(2), range: range))
        #expect(!DateFilterHelpers.dateInRange(try noon(5), range: range))
    }
}
