import Foundation
import Testing
@testable import Purrtine

struct HomeHeaderDateStyleTests {
    @Test(arguments: [("en_US", "Saturday, December 26"), ("tr_TR", "26 Aralık Cumartesi")])
    func theHeaderDateFollowsTheOrderOfTheLanguage(locale: String, expected: String) throws {
        let gregorian = Calendar(identifier: .gregorian)
        let date = try #require(gregorian.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 12)))
        var style = Date.FormatStyle.homeHeader.locale(Locale(identifier: locale))
        style.calendar = gregorian
        style.timeZone = gregorian.timeZone

        #expect(date.formatted(style) == expected)
    }
}
