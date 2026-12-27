import Foundation
import Testing
@testable import Purrtine

struct HomeHeaderDateStyleTests {
    @Test(arguments: [("en_US", "Saturday, December 26"), ("tr_TR", "26 Aralık Cumartesi")])
    func theHeaderDateFollowsTheOrderOfTheLanguage(locale: String, expected: String) throws {
        let day = DateComponents(year: 2026, month: 12, day: 26, hour: 12)
        let date = try #require(Calendar(identifier: .gregorian).date(from: day))

        #expect(date.formatted(.homeHeader.locale(Locale(identifier: locale))) == expected)
    }
}
