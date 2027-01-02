import Foundation
import Testing
@testable import FittCore

@Suite("What a food day says")
struct FoodDayTextTests {
    private let date = CalendarDate(year: 2027, month: 1, day: 1)

    private func entry(_ id: Int64, _ meal: Meal, _ nutrients: Nutrients) -> DiaryEntry {
        DiaryEntry(
            id: id, clientId: "c\(id)", date: date, meal: meal, foodRef: "usda:s\(id)", name: "Food \(id)", quantity: 100, unit: .g,
            basis: .grams, basisAmount: 100, nutrients: nutrients)
    }

    /// Put together the way the server does it.
    private func day(_ entries: [DiaryEntry], goal: DailyFoodGoals = DailyFoodGoals()) -> DiaryDay {
        let totals = NutrientTotals(of: entries.map(\.nutrients))
        func left(_ goal: Int?, _ eaten: Decimal?) -> Decimal? { goal.flatMap { goal in eaten.map { Decimal(goal) - $0 } } }
        return DiaryDay(
            date: date, goal: goal, totals: totals,
            remaining: Nutrients(
                kcal: left(goal.kcal, totals.nutrients.kcal), proteinG: left(goal.proteinG, totals.nutrients.proteinG),
                carbsG: left(goal.carbsG, totals.nutrients.carbsG), fatG: left(goal.fatG, totals.nutrients.fatG)),
            meals: Meal.allCases.map { meal in
                let own = entries.filter { $0.meal == meal }
                return DiaryDay.MealOfDay(meal: meal, entries: own, totals: NutrientTotals(of: own.map(\.nutrients)))
            })
    }

    @Test("totals add what is known, and a number that no food has stays unknown")
    func totals() {
        let totals = NutrientTotals(of: [Nutrients(kcal: 100, proteinG: 5), Nutrients(kcal: 50)])

        #expect(totals.nutrients == Nutrients(kcal: 150, proteinG: 5))
        #expect(totals.count == 2)
        #expect(totals.known["kcal"] == 2)
        #expect(totals.known["proteinG"] == 1)
        #expect(totals.known["fatG"] == 0)
        // Nothing eaten is zero, not unknown.
        #expect(NutrientTotals(of: []).nutrients.fatG == 0)
    }

    @Test("a day without an entry has the numbers it would have if that was never logged")
    func without() {
        let eggs = entry(1, .breakfast, Nutrients(kcal: 150, proteinG: 12))
        let rice = entry(2, .lunch, Nutrients(kcal: 205, carbsG: 45))
        let goal = DailyFoodGoals(kcal: 300, proteinG: 100)
        let both = day([eggs, rice], goal: goal)

        #expect(both.remaining.kcal == -55)
        #expect(both.without([2]) == day([eggs], goal: goal))
        #expect(both.without([1, 2]) == day([], goal: goal))
        #expect(both.without([9]) == both)
    }

    @Test("calories are left, then over, in the same plain words")
    func calories() {
        let goal = DailyFoodGoals(kcal: 2400)
        let left = day([entry(1, .lunch, Nutrients(kcal: 1200))], goal: goal).calories
        let over = day([entry(1, .lunch, Nutrients(kcal: 2520))], goal: goal).calories

        #expect(left.title == "Calories left")
        #expect(left.number == 1200.formatted())
        #expect(left.fraction == 0.5)
        #expect(left.spoken == "Calories left: \(1200.formatted()). \(1200.formatted()) eaten, \(2400.formatted()) goal")
        #expect(over.title == "Calories over")
        #expect(over.number == "120")
    }

    @Test("exactly on the goal, and less than half a calorie past it, is nothing left and not over")
    func onTheGoal() {
        for eaten in [Decimal(2400), Decimal(string: "2400.4")!] {
            let calories = day([entry(1, .lunch, Nutrients(kcal: eaten))], goal: DailyFoodGoals(kcal: 2400)).calories
            #expect(calories.title == "Calories left")
            #expect(calories.number == "0")
        }
    }

    @Test("with no goal the card says what was eaten and draws no bar")
    func noGoal() {
        let calories = day([entry(1, .lunch, Nutrients(kcal: 640))]).calories

        #expect(calories == DayCalories(title: "Calories eaten", number: "640", fraction: nil, eaten: nil, goal: nil))
        #expect(calories.spoken == "Calories eaten: 640")
    }

    @Test("a macro says what is known, with a goal and without one")
    func macros() {
        let macros = day(
            [entry(1, .lunch, Nutrients(kcal: 1, proteinG: Decimal(string: "94.6")!, carbsG: 30)), entry(2, .lunch, Nutrients(kcal: 1, carbsG: 10))],
            goal: DailyFoodGoals(proteinG: 190, fatG: 70)
        ).macros

        #expect(macros.map(\.text) == ["95 / 190 g", "40 g", "– / 70 g"])
        #expect(macros.map(\.spoken) == ["Protein, 95 of 190 grams", "Carbs, 40 grams", "Fat, not known of 70 grams"])
        #expect(macros.map(\.missing) == ["1 of 2 foods does not say", nil, "2 of 2 foods do not say"])
        #expect(macros[0].fraction.map { abs($0 - 94.6 / 190) < 0.0001 } == true)
        #expect(macros[1].fraction == nil)
        #expect(macros[2].fraction == nil)
    }

    @Test("protein left is said until the goal is reached")
    func proteinLeft() {
        let goal = DailyFoodGoals(proteinG: 100)

        #expect(day([entry(1, .lunch, Nutrients(kcal: 1, proteinG: 25))], goal: goal).proteinLeftText == "75 g protein left")
        #expect(day([entry(1, .lunch, Nutrients(kcal: 1, proteinG: 100))], goal: goal).proteinLeftText == nil)
        #expect(day([entry(1, .lunch, Nutrients(kcal: 1))], goal: goal).proteinLeftText == nil)
        #expect(day([]).proteinLeftText == nil)
    }

    @Test("a day with a food from Open Food Facts gives the credit")
    func credit() {
        func day(ref: String?) -> DiaryDay {
            self.day([DiaryEntry(
                id: 1, clientId: "c", date: date, meal: .lunch, foodRef: ref, name: "Oats", quantity: 45, unit: .g,
                basis: .grams, basisAmount: 45, nutrients: Nutrients(kcal: 170))])
        }

        #expect(day(ref: "off:00012345678905").needsOpenFoodFactsCredit)
        #expect(!day(ref: "usda:s1").needsOpenFoodFactsCredit)
        #expect(!day(ref: nil).needsOpenFoodFactsCredit)
    }

    @Test("a long name is cut for a message, a short one is not")
    func shortName() {
        func name(_ text: String) -> String {
            DiaryEntry(
                id: 1, clientId: "c", date: date, meal: .lunch, foodRef: nil, name: text, quantity: 1, unit: .kcal,
                basis: .serving, basisAmount: 1, nutrients: Nutrients(kcal: 1)).shortName
        }

        #expect(name("Banana") == "Banana")
        #expect(name(String(repeating: "a", count: 40)).count == 40)
        #expect(name(String(repeating: "a", count: 200)) == String(repeating: "a", count: 39) + "…")
    }

    @Test("a row is read as one sentence")
    func row() {
        let bowl = DiaryEntry(
            id: 1, clientId: "c", date: date, meal: .lunch, foodRef: "recipe:4", name: "Burrito bowl", quantity: 1, unit: .serving,
            basis: .serving, basisAmount: 1, nutrients: Nutrients(kcal: Decimal(string: "640.4")!), estimated: true)
        let quick = DiaryEntry(
            id: 2, clientId: "c", date: date, meal: .lunch, foodRef: nil, name: "Quick add", quantity: 300, unit: .kcal,
            basis: .serving, basisAmount: 1, nutrients: Nutrients(kcal: 300))

        #expect(bowl.detailText == "1 serving, my recipe, estimate")
        #expect(bowl.spoken == "Burrito bowl, 1 serving, my recipe, estimate, 640 calories")
        #expect(quick.detailText == nil)
        #expect(quick.spoken == "Quick add, 300 calories")
    }
}
