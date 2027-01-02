import Foundation
import Testing
@testable import FittCore

@Suite("Meal draft")
struct MealDraftTests {
    private let date = CalendarDate(year: 2027, month: 1, day: 1)
    private let id = UUID(uuidString: "6F9619FF-8B86-D011-B42D-00C04FC964FF")!
    /// 158 g in a cup, 130 kcal per 100 g.
    private let rice = Food(
        ref: "usda:s1", name: "White rice, cooked", basis: .grams, nutrients: Nutrients(kcal: 130),
        measures: [FoodMeasure(label: "1 cup", unit: .cup, unitQuantity: 1, basisAmount: 158)], units: [.g, .oz, .cup, .tbsp])

    private func dec(_ text: String) -> Decimal { Decimal(string: text)! }
    private func amount(_ quantity: Decimal, _ unit: FoodUnit) -> MealDraft.Amount {
        MealDraft.Amount(food: rice, amount: FoodQuantity(quantity: quantity, unit: unit))
    }
    private func draft(_ content: MealDraft.Content) -> MealDraft {
        MealDraft(content, meal: .dinner, date: date, clientId: id)
    }

    @Test("an amount shows its numbers while it is typed, and none while it means nothing")
    func preview() {
        var typed = amount(dec("1.5"), .cup)
        #expect(typed.quantity == "1.5")
        #expect(typed.nutrients?.kcal == dec("308.1"))

        typed.quantity = "1,5"
        #expect(typed.nutrients?.kcal == dec("308.1"))
        for text in ["", "a", "0", "1.2345", "999999"] {
            typed.quantity = text
            #expect(typed.nutrients == nil, "\(text)")
        }
    }

    @Test("another unit keeps the real amount")
    func keepsAmount() {
        var typed = amount(237, .g)

        typed.choose(FoodQuantity(quantity: 1, unit: .cup))
        #expect(typed.quantity == "1.5")
        #expect(typed.unit == FoodQuantity(quantity: 1, unit: .cup))
        typed.choose(FoodQuantity(quantity: 1, unit: .g))
        #expect(typed.quantity == "237")
        // The same unit again leaves what was typed alone.
        typed.quantity = "100.123"
        typed.choose(FoodQuantity(quantity: 1, unit: .g))
        #expect(typed.quantity == "100.123")
    }

    @Test("units that divide evenly give round numbers", arguments: [(FoodUnit.tbsp, "40"), (.tsp, "120"), (.ml, "600"), (.l, "0.6"), (.g, "395")])
    func roundNumbers(unit: FoodUnit, expected: String) {
        var typed = amount(dec("2.5"), .cup)
        typed.choose(FoodQuantity(quantity: 1, unit: .tbsp))
        typed.choose(FoodQuantity(quantity: 1, unit: unit))
        #expect(typed.quantity == expected)
        #expect(typed.nutrients?.kcal == dec("513.5"))
    }

    @Test("another unit starts at one when nothing useful was typed")
    func startsAtOne() {
        var typed = amount(1, .g)
        typed.quantity = ""
        typed.choose(FoodQuantity(quantity: 1, unit: .cup))
        #expect(typed.quantity == "1")

        // Too little to show in the new unit.
        var crumb = amount(dec("0.1"), .g)
        crumb.choose(FoodQuantity(quantity: 1, unit: .kg))
        #expect(crumb.quantity == "")
        // Small, but it can be said.
        var pinch = amount(dec("4"), .g)
        pinch.choose(FoodQuantity(quantity: 1, unit: .kg))
        #expect(pinch.quantity == "0.004")
    }

    @Test("a food becomes an entry with the amount and the id of the draft")
    func foodEntry() throws {
        let entry = try draft(.food(amount(dec("1.5"), .cup))).entry()

        #expect(entry == NewDiaryEntry(
            foodRef: "usda:s1", amount: FoodQuantity(quantity: dec("1.5"), unit: .cup), date: date, meal: .dinner, clientId: id))
    }

    @Test("an amount that is no number is turned down under the server's name", arguments: ["", "a", "0"])
    func badAmount(text: String) {
        var typed = amount(1, .g)
        typed.quantity = text
        do {
            _ = try draft(.food(typed)).entry()
            Issue.record("It was taken")
        } catch {
            #expect(Array(error.fields.keys) == ["quantity"])
        }
    }

    @Test("a quick add needs calories, and leaves out what was not typed")
    func quickAdd() throws {
        var typed = MealDraft.QuickAdd()
        #expect(throws: ValidationFailure(fields: ["nutrients.kcal": "Calories are required"])) { try draft(.quickAdd(typed)).entry() }

        typed.kcal = "350"
        typed.proteinG = "20,5"
        typed.name = "  "
        let entry = try draft(.quickAdd(typed)).entry()
        #expect(entry == NewDiaryEntry(
            name: nil, nutrients: Nutrients(kcal: 350, proteinG: dec("20.5")), date: date, meal: .dinner, clientId: id))

        typed.kcal = "20001"
        typed.fatG = "x"
        do {
            _ = try draft(.quickAdd(typed)).entry()
            Issue.record("It was taken")
        } catch {
            #expect(Set(error.fields.keys) == ["nutrients.kcal", "nutrients.fatG"])
        }
    }

    @Test("a kept draft comes back whole, with its id and what was sent")
    func codable() throws {
        var kept = draft(.food(amount(137, .g)))
        kept.unanswered = try kept.entry()

        let read = try JSONDecoder().decode(MealDraft.self, from: JSONEncoder().encode(kept))

        #expect(read == kept)
    }

    @Test("a change carries the content of the entry, for a food and for a quick add")
    func change() {
        let food = NewDiaryEntry(foodRef: "usda:s1", amount: FoodQuantity(quantity: 2, unit: .cup), date: date, meal: .lunch)
        let quick = NewDiaryEntry(name: "Soup", nutrients: Nutrients(kcal: 90), date: date, meal: .snack)

        #expect(DiaryEntryChange(food) == DiaryEntryChange(amount: FoodQuantity(quantity: 2, unit: .cup), date: date, meal: .lunch))
        #expect(DiaryEntryChange(quick) == DiaryEntryChange(name: "Soup", nutrients: Nutrients(kcal: 90), date: date, meal: .snack))
    }

    @Test("stored entries go into their meal, and a changed one moves")
    func stores() {
        func entry(_ id: Int64, _ meal: Meal, kcal: Decimal, on day: CalendarDate? = nil) -> DiaryEntry {
            DiaryEntry(
                id: id, clientId: "c", date: day ?? date, meal: meal, foodRef: "usda:s1", name: "Rice", quantity: 100, unit: .g,
                basis: .grams, basisAmount: 100, nutrients: Nutrients(kcal: kcal))
        }
        let none = NutrientTotals(of: [])
        let empty = DiaryDay(
            date: date, goal: DailyFoodGoals(kcal: 1000), totals: none, remaining: Nutrients(kcal: 1000),
            meals: Meal.allCases.map { DiaryDay.MealOfDay(meal: $0, entries: [], totals: none) })
        func ids(_ day: DiaryDay, _ meal: Meal) -> [Int64] { day.meals.first { $0.meal == meal }!.entries.map(\.id) }

        let two = empty.with([entry(1, .lunch, kcal: 100), entry(2, .lunch, kcal: 200)])
        #expect(ids(two, .lunch) == [1, 2])
        #expect(two.remaining.kcal == 700)
        #expect(two.totals.count == 2)

        // Changed in place, it keeps its row.
        let changed = two.with([entry(1, .lunch, kcal: 50)])
        #expect(ids(changed, .lunch) == [1, 2])
        #expect(changed.remaining.kcal == 750)

        let moved = two.with([entry(1, .dinner, kcal: 100)])
        #expect(ids(moved, .lunch) == [2])
        #expect(ids(moved, .dinner) == [1])

        let gone = two.with([entry(1, .lunch, kcal: 100, on: date.adding(days: 1))])
        #expect(ids(gone, .lunch) == [2])
        #expect(gone.remaining.kcal == 800)
        #expect(empty.with([entry(3, .lunch, kcal: 1, on: date.adding(days: 1))]) == empty)
    }
}
