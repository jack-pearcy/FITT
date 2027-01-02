import Foundation
import Testing
@testable import FittCore

/// The cases and expected numbers are those of the server's `AmountConverterTest`
/// and `NutrientsTest`, so the preview and the stored entry agree.
@Suite("Food amounts")
struct FoodAmountTests {
    private static let flour = FoodMeasure(label: "1 cup", unit: .cup, unitQuantity: 1, basisAmount: 125)
    private static let egg = FoodMeasure(label: "1 large", basisAmount: 50)

    private func dec(_ text: String) -> Decimal { Decimal(string: text)! }

    private func food(
        _ basis: FoodBasis, _ measures: FoodMeasure..., nutrients: Nutrients = Nutrients(kcal: 100), units: [FoodUnit] = []
    ) -> Food {
        Food(ref: "usda:s1", name: "Food", basis: basis, nutrients: nutrients, measures: measures, units: units)
    }

    private func convert(_ food: Food, _ quantity: String, _ unit: FoodUnit, label: String? = nil) throws -> Decimal {
        try food.basisAmount(of: FoodQuantity(quantity: dec(quantity), unit: unit, unitLabel: label))
    }

    private func refusal(_ food: Food, _ quantity: String, _ unit: FoodUnit, label: String? = nil) -> [String: String]? {
        do {
            _ = try food.nutrients(for: FoodQuantity(quantity: dec(quantity), unit: unit, unitLabel: label))
            return nil
        } catch {
            return error.fields
        }
    }

    @Test("a unit of the same kind uses its size", arguments: [
        (.grams, "250", .g, "250"), (.grams, "1.5", .kg, "1500"), (.grams, "1", .oz, "28.35"), (.grams, "4", .oz, "113.398"),
        (.grams, "1", .lb, "453.592"), (.milliliters, "330", .ml, "330"), (.milliliters, "1.5", .l, "1500"),
        (.milliliters, "1", .tsp, "5"), (.milliliters, "2", .tbsp, "30"), (.milliliters, "12", .flOz, "360"),
        (.milliliters, "0.5", .cup, "120"), (.serving, "1.5", .serving, "1.5"),
    ] as [(FoodBasis, String, FoodUnit, String)])
    func sameKind(basis: FoodBasis, quantity: String, unit: FoodUnit, expected: String) throws {
        #expect(try convert(food(basis), quantity, unit) == dec(expected))
    }

    @Test("the volume of a solid goes through its own cup", arguments: [
        ("1", .cup, "125"), ("1", .tbsp, "7.813"), ("1", .tsp, "2.604"), ("2", .flOz, "31.25"), ("100", .ml, "52.083"),
    ] as [(String, FoodUnit, String)])
    func volumeOfSolid(quantity: String, unit: FoodUnit, expected: String) throws {
        #expect(try convert(food(.grams, Self.flour), quantity, unit) == dec(expected))
    }

    @Test("a measure of part of a unit, a weighed drink and a serving with a cup all convert")
    func otherBridges() throws {
        let cereal = food(.grams, FoodMeasure(label: "0.75 cup", unit: .cup, unitQuantity: dec("0.75"), basisAmount: 30))
        #expect(try convert(cereal, "1", .cup) == 40)

        let syrup = food(.milliliters, FoodMeasure(label: "100 g", unit: .g, unitQuantity: 100, basisAmount: 75))
        #expect(try convert(syrup, "1", .kg) == 750)

        let soup = food(.serving, FoodMeasure(label: "1 cup", unit: .cup, unitQuantity: 1, basisAmount: 1))
        #expect(try convert(soup, "4", .tbsp) == dec("0.25"))
        #expect(try convert(soup, "1", .tsp) == dec("0.021"))
        #expect(refusal(soup, "1", .ml) == ["quantity": "That amount is too small"])
    }

    @Test("a measure in the same unit wins over an earlier one of the same kind")
    func sameUnitWins() throws {
        let oats = food(
            .grams, FoodMeasure(label: "1 tbsp", unit: .tbsp, unitQuantity: 1, basisAmount: 6),
            FoodMeasure(label: "1 cup", unit: .cup, unitQuantity: 1, basisAmount: 81))

        #expect(try convert(oats, "1", .cup) == 81)
        #expect(try convert(oats, "1", .tbsp) == 6)
        #expect(try convert(oats, "3", .tsp) == 6)
    }

    @Test("a measure of the food is found by its label, or refused")
    func namedMeasure() throws {
        let eggs = food(.grams, Self.egg, FoodMeasure(label: "1 medium", basisAmount: 44))

        #expect(try convert(eggs, "3", .measure, label: "1 medium") == 132)
        #expect(refusal(eggs, "1", .measure, label: "1 huge") == ["unitLabel": "This food does not have that measure"])
        #expect(refusal(eggs, "1", .measure) == ["unitLabel": "This food does not have that measure"])
    }

    @Test("a solid with no measured volume takes no volume: nothing is treated as water",
          arguments: [FoodUnit.ml, .l, .tsp, .tbsp, .flOz, .cup, .serving, .kcal])
    func neverWater(unit: FoodUnit) {
        #expect(refusal(food(.grams, Self.egg), "1", unit) == ["unit": "This food cannot be entered in \(unit.name())"])
    }

    @Test("the limits of an amount are the server's")
    func limits() throws {
        let range = ["quantity": "Quantity must be above 0 and at most 99999"]
        let plain = food(.grams, nutrients: Nutrients(kcal: 0))
        #expect(refusal(plain, "0", .g) == range)
        #expect(refusal(plain, "-1", .g) == range)
        #expect(refusal(plain, "99999.001", .g) == range)
        #expect(refusal(plain, "0.0004", .kg) == ["quantity": "Quantity can have at most 3 decimal places"])
        #expect(refusal(plain, "0.099", .g) == ["quantity": "That amount is too small"])
        #expect(refusal(plain, "100.001", .kg) == ["quantity": "That amount is too large"])
        #expect(try convert(plain, "0.1", .g) == dec("0.1"))
        #expect(try convert(plain, "100", .kg) == 100_000)
    }

    @Test("numbers are per 100 for weight and volume, per one for servings, and a missing one stays missing")
    func numbers() throws {
        let oats = Nutrients(
            kcal: 379, proteinG: dec("13.15"), carbsG: dec("67.7"), fatG: dec("6.52"), fiberG: dec("10.1"),
            sugarG: dec("0.99"), saturatedFatG: dec("1.11"))
        let expected = Nutrients(
            kcal: dec("151.6"), proteinG: dec("5.26"), carbsG: dec("27.08"), fatG: dec("2.608"), fiberG: dec("4.04"),
            sugarG: dec("0.396"), saturatedFatG: dec("0.444"))

        #expect(try food(.grams, nutrients: oats).nutrients(for: FoodQuantity(quantity: 40, unit: .g)) == expected)
        #expect(try food(.milliliters, nutrients: oats).nutrients(for: FoodQuantity(quantity: 40, unit: .ml)) == expected)
        #expect(try food(.serving, nutrients: Nutrients(kcal: 250)).nutrients(for: FoodQuantity(quantity: dec("1.5"), unit: .serving))
            == Nutrients(kcal: 375))
        #expect(try food(.grams, nutrients: Nutrients(kcal: dec("0.05"), fatG: 0)).nutrients(for: FoodQuantity(quantity: 1, unit: .g))
            == Nutrients(kcal: dec("0.001"), fatG: 0))
    }

    @Test("more than one entry can hold is refused, in calories and in any other number")
    func entrySize() {
        #expect(refusal(food(.grams, nutrients: Nutrients(kcal: 884)), "2300", .g) == ["quantity": "One entry can have at most 20000 kcal"])
        #expect(refusal(food(.grams, nutrients: Nutrients(kcal: 0, sodiumMg: 38758)), "3000", .g)
            == ["quantity": "That amount is too large for one entry"])
        #expect(refusal(food(.serving, nutrients: Nutrients(kcal: 20000)), "1", .serving) == nil)
    }

    @Test("the food's own measures come first, then the units the user is used to")
    func choices() {
        let sliced = FoodMeasure(label: "1 cup, sliced", unit: .cup, unitQuantity: 1, basisAmount: 110)
        let units: [FoodUnit] = [.g, .kg, .oz, .lb, .ml, .l, .tsp, .tbsp, .flOz, .cup, .measure]
        let apple = food(.grams, Self.egg, sliced, Self.egg, units: units)

        let metric = apple.choices(for: .metric).map { $0.unitLabel ?? $0.unit.rawValue }
        #expect(metric == ["1 large", "1 cup, sliced", "G", "ML", "KG", "L", "TBSP", "TSP", "CUP", "OZ", "LB", "FL_OZ"])
        #expect(apple.choices(for: .imperial).map { $0.unitLabel ?? $0.unit.rawValue }
            == ["1 large", "1 cup, sliced", "CUP", "OZ", "TBSP", "TSP", "FL_OZ", "LB", "G", "ML", "KG", "L"])
    }

    @Test("a measure that only says 1 cup is not offered next to the unit cup, unless the cup means another measure")
    func plainCup() {
        let units: [FoodUnit] = [.g, .cup, .measure]
        #expect(food(.grams, Self.flour, units: units).choices(for: .metric).map(\.unit) == [.g, .cup])

        let sifted = FoodMeasure(label: "1 cup, sifted", unit: .cup, unitQuantity: 1, basisAmount: 115)
        #expect(food(.grams, sifted, Self.flour, units: units).choices(for: .metric).map { $0.unitLabel ?? $0.unit.rawValue }
            == ["1 cup, sifted", "1 cup", "G", "CUP"])
    }

    @Test("an amount that starts in a plain measure becomes its unit, and stays the same amount")
    func plainAmount() throws {
        let units: [FoodUnit] = [.g, .oz, .cup, .measure]
        let ounce = FoodMeasure(label: "1 oz", unit: .oz, unitQuantity: 1, basisAmount: 28)
        let flour = food(.grams, Self.flour, Self.egg, ounce, units: units)
        let cup = FoodQuantity(quantity: 1, unit: .measure, unitLabel: "1 cup")
        let large = FoodQuantity(quantity: 1, unit: .measure, unitLabel: "1 large")
        let labelOunce = FoodQuantity(quantity: 1, unit: .measure, unitLabel: "1 oz")

        #expect(flour.plain(cup) == FoodQuantity(quantity: 1, unit: .cup))
        #expect(try flour.basisAmount(of: flour.plain(cup)) == flour.basisAmount(of: cup))
        #expect(flour.plain(large) == large)
        // 28 g on the label, 28.35 g as the unit: not the same, so both are offered.
        #expect(flour.plain(labelOunce) == labelOunce)
        for amount in [cup, large, labelOunce] {
            #expect(flour.choices(for: .metric).contains(flour.plain(amount)))
        }
    }

    @Test("the unit an entry was logged in is always offered")
    func currentIsKept() {
        let flour = food(.grams, Self.flour, units: [.g, .cup, .measure])
        let logged = FoodQuantity(quantity: 1, unit: .measure, unitLabel: "1 cup")

        #expect(!flour.choices(for: .metric).contains(logged))
        #expect(flour.choices(for: .metric, current: logged).contains(logged))
    }

    @Test("every unit offered can be worked out")
    func choicesConvert() throws {
        let units: [FoodUnit] = [.g, .kg, .oz, .lb, .ml, .l, .tsp, .tbsp, .flOz, .cup, .measure]
        let flour = food(.grams, Self.flour, Self.egg, units: units)
        for choice in flour.choices(for: .metric) {
            #expect(throws: Never.self) { try flour.basisAmount(of: choice) }
        }
    }
}
