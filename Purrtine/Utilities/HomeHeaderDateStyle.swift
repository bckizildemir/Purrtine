import Foundation

extension FormatStyle where Self == Date.FormatStyle {
    /// "Saturday, December 26" in English, "26 Aralık Cumartesi" in Turkish.
    nonisolated static var homeHeader: Date.FormatStyle {
        .dateTime.weekday(.wide).month(.wide).day()
    }
}
