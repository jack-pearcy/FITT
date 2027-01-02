import Foundation
import Testing
@testable import FittCore

@Suite("Food week")
struct FoodWeekTests {
    private let today = CalendarDate(year: 2027, month: 1, day: 2)

    /// Seven days up to today. Each has its calories as its protein, and only the first its fat.
    private func week(_ kcals: [Int?], goals: [Int?]? = nil) throws -> FoodSummaryOfDays {
        func json(_ value: Int?) -> String { value.map(String.init) ?? "null" }
        let days = kcals.enumerated().map { index, kcal in
            #"{"date":"\#(today.adding(days: index - 6).iso)","kcal":\#(json(kcal)),"proteinG":\#(json(kcal)),"carbsG":null,"fatG":\#(index == 0 ? "70" : "null"),"goalKcal":\#(json(goals?[index] ?? (goals == nil ? 2400 : nil)))}"#
        }
        let logged = kcals.compactMap(\.self)
        let average = logged.isEmpty ? "null" : "\(logged.reduce(0, +) / logged.count)"
        return try JSONDecoder().decode(FoodSummaryOfDays.self, from: Data(
            #"{"days":[\#(days.joined(separator: ","))],"averages":{"kcal":\#(average),"proteinG":120.25,"carbsG":null,"fatG":70},"daysLogged":\#(logged.count)}"#.utf8))
    }

    @Test("an average says how many days it is of, and that today is not over")
    func average() throws {
        let week = try week([2000, nil, 1800, 3000, nil, nil, 1200])
        #expect(week.averageText == "2,000")
        #expect(week.loggedText(today: today) == "4 of 7 days logged, today so far included")
        #expect(week.loggedText(today: today.adding(days: 1)) == "4 of 7 days logged")
        // Only one day says how much fat, which is no average.
        #expect(week.averageMacros.map(\.text) == ["120.3 g", "–", "–"])
        #expect(try self.week([2000, nil, nil, nil, nil, nil, nil]).averageText == "–")
        #expect(try self.week([nil, nil, nil, nil, nil, nil, nil]).averageText == "–")
    }

    @Test("the goal is one number, or a range when it changed")
    func goal() throws {
        #expect(try week(Array(repeating: nil, count: 7)).goalText == "Goal: 2,400")
        #expect(try week(Array(repeating: nil, count: 7), goals: [2200, 2200, 2400, nil, 2400, 2400, 2400]).goalText == "Goal: 2,200 to 2,400")
        #expect(try week(Array(repeating: nil, count: 7), goals: Array(repeating: nil, count: 7)).goalText == nil)
    }

    @Test("the chart holds the highest day and the goal, and has a height with neither")
    func top() throws {
        #expect(try week([2000, 3000, nil, nil, nil, nil, nil]).chartTop == 3150)
        #expect(try week([2000, nil, nil, nil, nil, nil, nil]).chartTop == 2520)
        #expect(try week(Array(repeating: nil, count: 7), goals: Array(repeating: nil, count: 7)).chartTop > 0)
    }

    @Test("a day is read out with its goal, and nothing logged is not zero")
    func spoken() throws {
        let days = try week([nil, nil, nil, nil, nil, nil, 1200]).days
        #expect(days[6].spoken(today: today) == "Today: 1,200 calories, goal 2,400")
        #expect(days[5].spoken(today: today) == "Yesterday: nothing logged, goal 2,400")
        #expect(days[5].kcalText == "Nothing logged")
        #expect(days[6].kcalText == "1,200 kcal")
    }

    @Test("seven days are named by their ends, with the year where it is not clear")
    func title() {
        #expect(today.weekText(today: today) == "Last 7 days")
        // The order of day and month is the phone's.
        func years(_ last: CalendarDate, on today: CalendarDate) -> [String] {
            last.weekText(today: today).split(separator: " to ").map { $0.contains("2026") ? "2026" : $0.contains("2027") ? "2027" : "" }
        }
        #expect(years(CalendarDate(year: 2026, month: 12, day: 30), on: today) == ["", "2026"])
        #expect(years(CalendarDate(year: 2027, month: 1, day: 3), on: today.adding(days: 30)) == ["2026", "2027"])
        #expect(years(CalendarDate(year: 2027, month: 1, day: 20), on: today.adding(days: 30)) == ["", ""])
        let january = CalendarDate(year: 2027, month: 1, day: 20).weekText(today: today.adding(days: 30))
        #expect(january.contains("14") && january.contains("20"))
        #expect(today.weekdayText == "Sat")
    }
}
