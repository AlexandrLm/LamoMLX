import Foundation
import Testing

@testable import LamoMLX

struct PromptClockTests {
    @Test func contextCarriesTheDateAndTimeInTheRequestedZone() throws {
        var calendar = Calendar(identifier: .gregorian)
        let zone = try #require(TimeZone(identifier: "Europe/Moscow"))
        calendar.timeZone = zone
        let date = try #require(
            calendar.date(
                from: DateComponents(
                    year: 2026, month: 11, day: 5, hour: 9, minute: 7)))

        let text = PromptClock.context(
            now: date,
            timeZone: zone,
            locale: Locale(identifier: "ru_RU"))

        #expect(text.contains("5 ноября 2026"))
        #expect(text.contains("09:07"))
        #expect(text.contains("Europe/Moscow"))
        #expect(text.contains("UTC+03:00"))
    }

    @Test func contextUsesNegativeOffsets() throws {
        var calendar = Calendar(identifier: .gregorian)
        let zone = try #require(TimeZone(identifier: "America/New_York"))
        calendar.timeZone = zone
        let date = try #require(
            calendar.date(
                from: DateComponents(
                    year: 2026, month: 1, day: 15, hour: 18, minute: 0)))

        let text = PromptClock.context(
            now: date,
            timeZone: zone,
            locale: Locale(identifier: "en_US"))

        #expect(text.contains("15 January 2026"))
        #expect(text.contains("18:00"))
        #expect(text.contains("UTC-05:00"))
    }
}
