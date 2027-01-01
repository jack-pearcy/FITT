import Foundation
import Testing
@testable import FittCore

@Suite("Food diary")
struct FoodDiaryTests {
    private let day = CalendarDate(year: 2027, month: 1, day: 1)
    private let id = UUID(uuidString: "6F9619FF-8B86-D011-B42D-00C04FC964FF")!

    private func dec(_ text: String) -> Decimal { Decimal(string: text)! }

    private func text(_ value: some Encodable) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try encoder.encode(value), as: UTF8.self)
    }

    private func entry(
        quantity: Decimal, unit: FoodUnit, label: String? = nil, basis: FoodBasis = .grams, basisAmount: Decimal, kcal: Decimal,
        ref: String? = "mine:1"
    ) -> DiaryEntry {
        DiaryEntry(
            id: 1, clientId: "c", date: day, meal: .lunch, foodRef: ref, name: "Food", quantity: quantity, unit: unit, unitLabel: label,
            basis: basis, basisAmount: basisAmount, nutrients: Nutrients(kcal: kcal))
    }

    @Test("decodes a day, with a goal that is partly set and a number nobody gave")
    func decodesDay() throws {
        let empty = #"{"count":0,"nutrients":{"kcal":0.000,"fiberG":0.000},"known":{"kcal":0,"fiberG":0}}"#
        let totals = #"{"count":1,"nutrients":{"kcal":146.000,"proteinG":20.000,"carbsG":null,"fatG":null,"fiberG":null,"sugarG":null,"saturatedFatG":null,"sodiumMg":null},"known":{"kcal":1,"proteinG":1,"carbsG":0,"fatG":0,"fiberG":0,"sugarG":0,"saturatedFatG":0,"sodiumMg":0}}"#
        let json = #"""
        {"date":"2027-01-01","goal":{"kcal":2400,"proteinG":null,"carbsG":null,"fatG":null},"totals":\#(totals),
         "remaining":{"kcal":2254.000,"proteinG":null,"carbsG":null,"fatG":null},
         "meals":[{"meal":"BREAKFAST","entries":[
             {"id":5,"clientId":"6f9619ff-8b86-d011-b42d-00c04fc964ff","date":"2027-01-01","meal":"BREAKFAST","foodRef":"usda:s1256","name":"Greek yogurt","brand":null,
              "quantity":200.000,"unit":"G","unitLabel":null,"basis":"G","basisAmount":200.000,"nutrients":{"kcal":146.000,"proteinG":20.000},"estimated":false}],"totals":\#(totals)},
            {"meal":"LUNCH","entries":[],"totals":\#(empty)},{"meal":"DINNER","entries":[],"totals":\#(empty)},{"meal":"SNACK","entries":[],"totals":\#(empty)}]}
        """#

        let decoded = try JSONDecoder().decode(DiaryDay.self, from: Data(json.utf8))

        #expect(decoded.date == day)
        #expect(decoded.goal == DailyFoodGoals(kcal: 2400))
        #expect(decoded.remaining.kcal == 2254)
        #expect(decoded.meals.map(\.meal) == Meal.allCases)
        #expect(decoded.meals[0].entries.first?.amount.text == "200 g")
        #expect(decoded.totals.nutrients.fiberG == nil)
        #expect(decoded.totals.missingText(.fiberG) == "1 of 1 food does not say")
        #expect(decoded.meals[1].totals.missingText(.kcal) == nil)
    }

    @Test("a food is sent with its amount and no numbers, since the server works those out")
    func encodesFood() throws {
        let entry = NewDiaryEntry(
            foodRef: "usda:s1", amount: FoodQuantity(quantity: dec("1.5"), unit: .cup), date: day, meal: .dinner, clientId: id)

        #expect(try text(entry) == #"{"clientId":"6f9619ff-8b86-d011-b42d-00c04fc964ff","date":"2027-01-01","estimated":false,"foodRef":"usda:s1","meal":"DINNER","quantity":1.5,"unit":"CUP"}"#)
    }

    @Test("a quick add is sent with its numbers and no amount")
    func encodesQuickAdd() throws {
        let entry = NewDiaryEntry(name: nil, nutrients: Nutrients(kcal: 300), date: day, meal: .snack, clientId: id)

        #expect(try text(entry) == #"{"clientId":"6f9619ff-8b86-d011-b42d-00c04fc964ff","date":"2027-01-01","estimated":false,"meal":"SNACK","nutrients":{"kcal":300}}"#)
    }

    @Test("an entry kept on the phone for a retry keeps its client id")
    func sameIdOnRetry() throws {
        let entry = NewDiaryEntry(foodRef: "usda:s1", amount: FoodQuantity(quantity: 1, unit: .cup), date: day, meal: .lunch)
        let copy = DiaryCopy(day: day, to: day)

        #expect(try JSONDecoder().decode(NewDiaryEntry.self, from: JSONEncoder().encode(entry)) == entry)
        #expect(try JSONDecoder().decode(DiaryCopy.self, from: JSONEncoder().encode(copy)) == copy)
    }

    @Test("a change sends the amount of a food, or the name and numbers of a quick add")
    func encodesChange() throws {
        #expect(try text(DiaryEntryChange(amount: FoodQuantity(quantity: 2, unit: .measure, unitLabel: "1 large"), date: day, meal: .lunch))
            == #"{"date":"2027-01-01","meal":"LUNCH","quantity":2,"unit":"MEASURE","unitLabel":"1 large"}"#)
        #expect(try text(DiaryEntryChange(name: "Lunch out", nutrients: Nutrients(kcal: 700), date: day, meal: .lunch))
            == #"{"date":"2027-01-01","meal":"LUNCH","name":"Lunch out","nutrients":{"kcal":700}}"#)
    }

    @Test("a copied day names no meal, a copied meal names both")
    func encodesCopy() throws {
        let yesterday = CalendarDate(year: 2026, month: 12, day: 31)

        #expect(try text(DiaryCopy(day: yesterday, to: day, clientId: id))
            == #"{"clientId":"6f9619ff-8b86-d011-b42d-00c04fc964ff","fromDate":"2026-12-31","toDate":"2027-01-01"}"#)
        #expect(try text(DiaryCopy(.lunch, on: yesterday, to: .dinner, on: day, clientId: id))
            == #"{"clientId":"6f9619ff-8b86-d011-b42d-00c04fc964ff","fromDate":"2026-12-31","fromMeal":"LUNCH","toDate":"2027-01-01","toMeal":"DINNER"}"#)
    }

    @Test("an entry whose food is gone can change in the unit it was logged in, and in weight")
    func storedFoodByMeasure() throws {
        let food = try #require(entry(quantity: 2, unit: .measure, label: "1 slice", basisAmount: 60, kcal: 150).storedFood)

        #expect(try food.nutrients(for: FoodQuantity(quantity: 3, unit: .measure, unitLabel: "1 slice")).kcal == 225)
        #expect(try food.nutrients(for: FoodQuantity(quantity: 90, unit: .g)).kcal == 225)
        #expect(food.choices(for: .metric).map { $0.unitLabel ?? $0.unit.rawValue } == ["1 slice", "G", "KG", "OZ", "LB"])
        #expect(throws: ValidationFailure.self) { try food.nutrients(for: FoodQuantity(quantity: 1, unit: .cup)) }
    }

    @Test("an entry logged in cups of a solid keeps its spoons, and offers the cup once")
    func storedFoodByCup() throws {
        let food = try #require(entry(quantity: dec("1.5"), unit: .cup, basisAmount: 237, kcal: 308).storedFood)

        #expect(try food.nutrients(for: FoodQuantity(quantity: dec("1.5"), unit: .cup)).kcal == 308)
        #expect(try food.nutrients(for: FoodQuantity(quantity: 3, unit: .cup)).kcal == 616)
        #expect(try food.basisAmount(of: FoodQuantity(quantity: 16, unit: .tbsp)) == 158)
        #expect(food.choices(for: .imperial).map(\.unit) == [.cup, .oz, .tbsp, .tsp, .flOz, .lb, .g, .ml, .kg, .l])
    }

    @Test("an amount worked back from an entry rounds like the server")
    func storedFoodRounding() throws {
        let cups = try #require(entry(quantity: 7, unit: .cup, basis: .milliliters, basisAmount: 1680, kcal: dec("638.44")).storedFood)
        #expect(try cups.nutrients(for: FoodQuantity(quantity: dec("3.5"), unit: .flOz)).kcal == dec("39.903"))

        let pieces = try #require(
            entry(quantity: 6, unit: .measure, label: "1 piece", basis: .serving, basisAmount: dec("20.161"), kcal: 100).storedFood)
        #expect(try pieces.basisAmount(of: FoodQuantity(quantity: 3, unit: .measure, unitLabel: "1 piece")) == dec("10.081"))
    }

    @Test("an entry of servings changes by servings, and a quick add has no food")
    func storedFoodByServing() throws {
        let food = try #require(entry(quantity: 1, unit: .serving, basis: .serving, basisAmount: 1, kcal: 640).storedFood)

        #expect(try food.nutrients(for: FoodQuantity(quantity: dec("0.5"), unit: .serving)).kcal == 320)
        #expect(food.choices(for: .metric).map(\.unit) == [.serving])
        let grams = try #require(entry(quantity: 80, unit: .g, basisAmount: 80, kcal: 300).storedFood)
        #expect(grams.choices(for: .metric).map(\.unit) == [.g, .kg, .oz, .lb])
        #expect(entry(quantity: 1, unit: .kcal, basis: .serving, basisAmount: 1, kcal: 300, ref: nil).storedFood == nil)
    }
}
