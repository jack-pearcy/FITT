import Foundation
import Testing
@testable import FittCore

@Suite("Amount screen")
struct AmountScreenTests {
    private let date = CalendarDate(year: 2027, month: 1, day: 1)
    private let rice = Food(
        ref: "usda:s1", name: "White rice, cooked", basis: .grams, nutrients: Nutrients(kcal: 130),
        measures: [
            FoodMeasure(label: "1 cup", unit: .cup, unitQuantity: 1, basisAmount: 158),
            FoodMeasure(label: "1 bowl", basisAmount: 250),
        ], units: [.g, .oz, .cup, .tbsp])

    private func dec(_ text: String) -> Decimal { Decimal(string: text)! }
    private func amount(_ text: String, _ unit: FoodUnit, _ label: String? = nil) -> FoodQuantity {
        FoodQuantity(quantity: dec(text), unit: unit, unitLabel: label)
    }
    private func entry(
        _ amount: FoodQuantity, ref: String? = "usda:s1", size: Decimal = 158, nutrients: Nutrients = Nutrients(kcal: 205)
    ) -> DiaryEntry {
        DiaryEntry(
            id: 5, clientId: "6f9619ff-8b86-d011-b42d-00c04fc964ff", date: date, meal: .dinner, foodRef: ref, name: "Rice",
            quantity: amount.quantity, unit: amount.unit, unitLabel: amount.unitLabel, basis: .grams, basisAmount: size,
            nutrients: nutrients)
    }

    @Test("plus and minus go to the next mark, also from between two", arguments: [
        (FoodUnit.g, "137", "140", "135"), (.g, "100", "105", "95"), (.cup, "1.5", "1.75", "1.25"), (.cup, "0.333", "0.5", "0.25"),
        (.oz, "3", "3.5", "2.5"), (.tbsp, "1", "1.5", "0.5"), (.measure, "1", "1.25", "0.75"),
    ])
    func steps(unit: FoodUnit, from: String, up: String, down: String) {
        let scale = RulerScale.food(unit)
        #expect(scale.foodStepped(from, up: true) == up)
        #expect(scale.foodStepped(from, up: false) == down)
    }

    @Test("minus stops at the first mark, and plus goes on past the last one")
    func ends() {
        let grams = RulerScale.food(.g)
        #expect(grams.foodStepped("5", up: false) == "5")
        #expect(grams.foodStepped("2", up: false) == "5")
        #expect(grams.foodStepped("", up: false) == "5")
        #expect(grams.foodStepped("", up: true) == "5")
        #expect(grams.foodStepped("6000", up: true) == "6005")
        #expect(grams.foodStepped("99999", up: true) == "99999")
        #expect(grams.text(at: grams.marks.lowerBound) == "5")
    }

    @Test("numbers stand at every 50 g and every whole cup, ounce and serving")
    func namedMarks() {
        func named(_ unit: FoodUnit) -> [String] {
            let scale = RulerScale.food(unit)
            return scale.marks.filter(scale.isNamed).prefix(2).map(scale.text(at:))
        }
        #expect(named(.g) == ["50", "100"])
        for unit in [FoodUnit.cup, .oz, .tbsp, .serving, .measure] { #expect(named(unit) == ["1", "2"], "\(unit)") }
    }

    @Test("it opens with the amount that was asked for, while the food has that unit")
    func start() {
        #expect(rice.start(from: amount("150", .g)) == amount("150", .g))
        #expect(rice.start(from: amount("1", .measure, "1 bowl")) == amount("1", .measure, "1 bowl"))
        // A cup, and not 1 × "1 cup", so that it can become 1.5 cups.
        #expect(rice.start(from: amount("1", .measure, "1 cup")) == amount("1", .cup))
        #expect(rice.start(from: amount("2", .measure, "gone")) == amount("1", .cup))
        #expect(rice.start(from: nil) == amount("1", .cup))
        let plain = { (basis: FoodBasis) in Food(ref: "a", name: "A", basis: basis, nutrients: Nutrients(kcal: 1), units: []) }
        #expect(plain(.grams).start(from: nil) == amount("100", .g))
        #expect(plain(.milliliters).start(from: nil) == amount("100", .ml))
        #expect(plain(.serving).start(from: nil) == amount("1", .serving))
    }

    @Test("the unit and the size are said beside the number")
    func words() {
        var typed = MealDraft.Amount(food: rice, amount: amount("1.5", .cup))
        #expect(typed.unitText == "cups")
        #expect(typed.sizeText == "1.5 cups is 237 g")
        typed.quantity = "0"
        #expect(typed.sizeText == nil)
        typed = MealDraft.Amount(food: rice, amount: amount("2", .measure, "1 bowl"))
        #expect(typed.unitText == "× 1 bowl")
        #expect(typed.sizeText == "2 × 1 bowl is 500 g")
        #expect(MealDraft.Amount(food: rice, amount: amount("90", .g)).sizeText == nil)
    }

    @Test("going through the units and back gives the same number, until one is typed")
    func roundTrip() {
        var typed = MealDraft.Amount(food: rice, amount: amount("100", .g))
        for unit in [FoodUnit.oz, .cup, .tbsp, .g] { typed.choose(FoodQuantity(quantity: 1, unit: unit)) }
        #expect(typed.quantity == "100")

        typed.choose(FoodQuantity(quantity: 1, unit: .cup))
        typed.quantity = "1"
        typed.choose(FoodQuantity(quantity: 1, unit: .g))
        #expect(typed.quantity == "158")
    }

    @Test("one of a measure stays one of another measure, and becomes its weight in grams")
    func betweenMeasures() throws {
        let banana = Food(
            ref: "usda:b", name: "Banana", basis: .grams, nutrients: Nutrients(kcal: 100),
            measures: [FoodMeasure(label: "1 medium", basisAmount: 118), FoodMeasure(label: "1 large", basisAmount: 136)], units: [.g])
        var typed = MealDraft.Amount(food: banana, amount: amount("1", .measure, "1 medium"))
        typed.choose(amount("1", .measure, "1 large"))
        #expect(typed.quantity == "1")
        #expect(typed.nutrients?.kcal == 136)
        typed.choose(amount("1", .g))
        #expect(typed.quantity == "136")
    }

    @Test("an entry opens in its own amount, also when its food is gone")
    func changing() throws {
        let cups = entry(amount("2", .cup), size: 316)
        for food in [rice, nil] {
            let draft = try #require(MealDraft(changing: cups, food: food))
            guard case .food(let typed) = draft.content else { throw CancellationError() }
            #expect(typed.typed == amount("2", .cup))
            #expect(draft.meal == .dinner)
            #expect(draft.date == date)
        }
    }

    @Test("a quick add that is changed keeps the numbers the form does not show")
    func changingQuickAdd() throws {
        let quick = entry(amount("1", .kcal), ref: nil, nutrients: Nutrients(kcal: 350, proteinG: dec("12.5"), fiberG: 4, sodiumMg: 90))
        var draft = try #require(MealDraft(changing: quick, food: nil))
        guard case .quickAdd(var typed) = draft.content else { throw CancellationError() }
        #expect((typed.name, typed.kcal, typed.proteinG, typed.carbsG) == ("Rice", "350", "12.5", ""))
        typed.kcal = "400"
        draft.content = .quickAdd(typed)
        #expect(try draft.entry().nutrients == Nutrients(kcal: 400, proteinG: dec("12.5"), fiberG: 4, sodiumMg: 90))
    }

    @Test("what an amount leaves of the day is said in words")
    func leaves() {
        func day(_ left: Decimal?) -> DiaryDay {
            let none = NutrientTotals(count: 0, nutrients: Nutrients(), known: [:])
            return DiaryDay(date: date, goal: DailyFoodGoals(), totals: none, remaining: Nutrients(kcal: left), meals: [])
        }
        #expect(day(1084).leavesText(adding: dec("308.1")) == "Leaves 776 calories")
        #expect(day(100).leavesText(adding: dec("186.2")) == "86 calories over")
        #expect(day(100).leavesText(adding: 100) == "Leaves 0 calories")
        #expect(day(100).leavesText(adding: 99) == "Leaves 1 calorie")
        #expect(day(nil).leavesText(adding: 99) == nil)
    }
}
