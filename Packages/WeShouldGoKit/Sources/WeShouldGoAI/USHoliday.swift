import Foundation
import WeShouldGoDomain

/// US holidays people plan weekends around.
enum USHoliday: CaseIterable {
    case mlk, presidents, memorial, labor, columbus, thanksgiving

    var name: String {
        switch self {
        case .mlk: "MLK Day"
        case .presidents: "Presidents Day"
        case .memorial: "Memorial Day"
        case .labor: "Labor Day"
        case .columbus: "Columbus Day"
        case .thanksgiving: "Thanksgiving"
        }
    }

    private var pattern: String {
        switch self {
        case .mlk: #"\b(mlk|martin luther king)\b"#
        case .presidents: #"\bpresident'?s'? ?day\b|\bpresidents’ day\b"#
        case .memorial: #"\bmemorial day\b"#
        case .labor: #"\blabor day\b"#
        case .columbus: #"\b(columbus|indigenous peoples'?) day\b"#
        case .thanksgiving: #"\bthanksgiving\b"#
        }
    }

    static func mentioned(in lowercased: String) -> USHoliday? {
        allCases.first { lowercased.range(of: $0.pattern, options: .regularExpression) != nil }
    }

    /// Monday holidays run Friday to Monday; Thanksgiving runs Thursday to Sunday.
    func weekend(year: Int?, onOrAfter today: LocalDate) -> (start: LocalDate, end: LocalDate) {
        func dates(_ year: Int) -> (start: LocalDate, end: LocalDate) {
            let day = holiday(year)
            return self == .thanksgiving ? (day, day.adding(days: 3)) : (day.adding(days: -3), day)
        }
        if let year { return dates(year) }
        let current = dates(today.year)
        return current.start >= today ? current : dates(today.year + 1)
    }

    private func holiday(_ year: Int) -> LocalDate {
        switch self {
        case .mlk: Self.nth(3, weekday: 2, month: 1, year: year)
        case .presidents: Self.nth(3, weekday: 2, month: 2, year: year)
        case .memorial: Self.nth(1, weekday: 2, month: 6, year: year).adding(days: -7)
        case .labor: Self.nth(1, weekday: 2, month: 9, year: year)
        case .columbus: Self.nth(2, weekday: 2, month: 10, year: year)
        case .thanksgiving: Self.nth(4, weekday: 5, month: 11, year: year)
        }
    }

    /// The nth weekday (1 = Sunday) of a month.
    private static func nth(_ n: Int, weekday: Int, month: Int, year: Int) -> LocalDate {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let first = LocalDate(year: year, month: month, day: 1)
        let offset = (weekday - calendar.component(.weekday, from: first.floatingDate) + 7) % 7
        return first.adding(days: offset + 7 * (n - 1))
    }
}
