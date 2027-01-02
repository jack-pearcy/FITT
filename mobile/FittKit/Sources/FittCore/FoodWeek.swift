import Foundation

/// What the week screen says about seven days of food.
extension FoodSummaryOfDays {
    /// An average of one day is that day, so it is shown from two days on.
    public var hasAverage: Bool { daysLogged >= 2 }

    /// "2,126", or a dash.
    public var averageText: String { Nutrient.kcal.text(hasAverage ? averages.kcal : nil) }

    /// "6 of 7 days logged, today so far included"
    public func loggedText(today: CalendarDate) -> String {
        let logged = "\(daysLogged) of \(days.count) days logged"
        return days.contains { $0.date == today && $0.kcal != nil } ? "\(logged), today so far included" : logged
    }

    /// Protein, carbs and fat a day. A number that fewer than two days know is not
    /// an average, so it is a dash.
    public var averageMacros: [(nutrient: Nutrient, text: String)] {
        let macros: [(Nutrient, KeyPath<Day, Decimal?>)] = [(.proteinG, \.proteinG), (.carbsG, \.carbsG), (.fatG, \.fatG)]
        return macros.map { nutrient, value in
            let known = days.count { $0[keyPath: value] != nil }
            return (nutrient, nutrient.text(known >= 2 ? averages[nutrient] : nil))
        }
    }

    /// "Goal: 2,400", or "Goal: 2,200 to 2,400" when it changed in the week. Nil
    /// when no day has one.
    public var goalText: String? {
        let goals = days.compactMap(\.goalKcal)
        guard let low = goals.min(), let high = goals.max() else { return nil }
        return low == high ? "Goal: \(low.formatted())" : "Goal: \(low.formatted()) to \(high.formatted())"
    }

    /// The top of the chart: the highest day or goal, with some air above it.
    public var chartTop: Double {
        let highest = (days.compactMap(\.kcal) + days.compactMap(\.goalKcal).map { Decimal($0) }).max() ?? 0
        return max(NSDecimalNumber(decimal: highest).doubleValue, 1) * 1.05
    }
}

extension FoodSummaryOfDays.Day {
    /// "1,256 kcal", or "Nothing logged".
    public var kcalText: String { kcal == nil ? "Nothing logged" : "\(Nutrient.kcal.text(kcal)) kcal" }

    /// "Yesterday: 1,256 calories, goal 2,400"
    public func spoken(today: CalendarDate) -> String {
        let eaten = kcal == nil ? "nothing logged" : "\(Nutrient.kcal.text(kcal)) calories"
        return "\(date.relativeText(to: today)): \(eaten)" + (goalKcal.map { ", goal \($0.formatted())" } ?? "")
    }
}

extension CalendarDate {
    /// "Fri", for the days under a chart.
    public var weekdayText: String { text(Date.FormatStyle().weekday(.abbreviated)) }

    /// "Last 7 days", or "Dec 24 to Dec 30" for seven days that ended before today.
    public func weekText(today: CalendarDate) -> String {
        if self == today { return "Last 7 days" }
        let day = Date.FormatStyle().month(.abbreviated).day()
        let from = adding(days: -6)
        return "\(from.text(from.year == year ? day : day.year())) to \(text(year == today.year && from.year == year ? day : day.year()))"
    }
}
