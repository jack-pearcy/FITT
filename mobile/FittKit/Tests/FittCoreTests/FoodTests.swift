import Foundation
import Testing
@testable import FittCore

@Suite("Food")
struct FoodTests {
    private func decode<Value: Decodable>(_ json: String) throws -> Value {
        try JSONDecoder().decode(Value.self, from: Data(json.utf8))
    }

    private func dec(_ text: String) -> Decimal { Decimal(string: text)! }

    @Test("decodes a food; a number the source did not give is not zero")
    func decodesFood() throws {
        let food: Food = try decode(#"""
        {"ref":"usda:s20045","name":"White rice, cooked","brand":null,"source":"USDA","basis":"G",
         "nutrients":{"kcal":130.000,"proteinG":2.690,"carbsG":28.170,"fatG":0.280,"fiberG":0.400,"sugarG":null,"saturatedFatG":0.077,"sodiumMg":1.000},
         "measures":[{"label":"1 cup","unit":"CUP","unitQuantity":1.000,"basisAmount":158.000},
                     {"label":"1 bowl","unit":"MEASURE","unitQuantity":null,"basisAmount":250}],
         "units":["G","KG","OZ","LB","ML","L","TSP","TBSP","FL_OZ","CUP","MEASURE"]}
        """#)

        #expect(food.id == "usda:s20045")
        #expect(food.nutrients.proteinG == dec("2.69"))
        #expect(food.nutrients.sugarG == nil)
        #expect(food.measures == [
            FoodMeasure(label: "1 cup", unit: .cup, unitQuantity: 1, basisAmount: 158),
            FoodMeasure(label: "1 bowl", basisAmount: 250),
        ])
        #expect(food.units.count == 11)
        #expect(!food.needsOpenFoodFactsCredit)
    }

    @Test("a source this version does not know does not break the read, and only Open Food Facts gets its credit")
    func sources() throws {
        func food(_ source: String) throws -> Food {
            try decode(#"{"ref":"x:1","name":"A","source":"\#(source)","basis":"SERVING","nutrients":{"kcal":1},"measures":[],"units":["SERVING"]}"#)
        }

        #expect(try food("SOMETHING_NEW").needsOpenFoodFactsCredit == false)
        #expect(try food("OPEN_FOOD_FACTS").needsOpenFoodFactsCredit)
    }

    @Test("every unit and every number has the name the server uses")
    func serverNames() throws {
        #expect(FoodUnit.allCases.map(\.rawValue)
            == ["G", "KG", "OZ", "LB", "ML", "L", "TSP", "TBSP", "FL_OZ", "CUP", "MEASURE", "SERVING", "KCAL"])

        let values = Nutrients(kcal: 1, proteinG: 2, carbsG: 3, fatG: 4, fiberG: 5, sugarG: 6, saturatedFatG: 7, sodiumMg: 8)
        let sent = try JSONSerialization.jsonObject(with: JSONEncoder().encode(values)) as? [String: Int]
        #expect(sent == Dictionary(uniqueKeysWithValues: Nutrient.allCases.enumerated().map { ($1.rawValue, $0 + 1) }))
        #expect(Nutrient.allCases.map { values[$0] } == [1, 2, 3, 4, 5, 6, 7, 8])
    }

    @Test("calories and milligrams show whole, grams to one place, and a missing number as a dash")
    func display() {
        #expect(Nutrient.kcal.text(dec("307.5")) == "308")
        #expect(Nutrient.proteinG.text(dec("6.049")) == "\(dec("6").formatted()) g")
        #expect(Nutrient.fatG.text(dec("0.45")) == "\(dec("0.5").formatted()) g")
        #expect(Nutrient.sodiumMg.text(dec("2.4")) == "2 mg")
        #expect(Nutrient.fiberG.text(0) == "0 g")
        #expect(Nutrient.fiberG.text(nil) == "–")
    }

    @Test("a total says how many foods do not give a number", arguments: [
        (5, 5, nil), (5, 3, "2 of 5 foods do not say"), (5, 4, "1 of 5 foods does not say"),
        (1, 0, "1 of 1 food does not say"), (0, 0, nil),
    ] as [(Int, Int, String?)])
    func missing(count: Int, known: Int, expected: String?) {
        let totals = NutrientTotals(count: count, nutrients: Nutrients(), known: ["fiberG": known])

        #expect(totals.missingText(.fiberG) == expected)
    }

    @Test("an amount reads like a person would write it")
    func amountText() {
        #expect(FoodQuantity(quantity: 150, unit: .g).text == "150 g")
        #expect(FoodQuantity(quantity: 1, unit: .cup).text == "1 cup")
        #expect(FoodQuantity(quantity: dec("1.5"), unit: .cup).text == "\(dec("1.5").formatted()) cups")
        #expect(FoodQuantity(quantity: 2, unit: .serving).text == "2 servings")
        #expect(FoodQuantity(quantity: 12, unit: .flOz).text == "12 fl oz")
        #expect(FoodQuantity(quantity: 1, unit: .measure, unitLabel: "1 medium").text == "1 medium")
        #expect(FoodQuantity(quantity: 2, unit: .measure, unitLabel: "1 medium").text == "2 × 1 medium")
        #expect(FoodQuantity(quantity: 1, unit: .kcal).text == nil)
    }

    @Test("only a measure carries a label")
    func labelOnlyForMeasure() {
        #expect(FoodQuantity(quantity: 1, unit: .cup, unitLabel: "1 cup, sliced").unitLabel == nil)
        #expect(FoodQuantity(quantity: 1, unit: .measure, unitLabel: "1 cup, sliced").unitLabel == "1 cup, sliced")
    }

    @Test("decodes a search row")
    func decodesSummary() throws {
        let row: FoodSummary = try decode(#"""
        {"ref":"usda:b00012345678905","name":"Chicken strips","brand":"Brand","source":"USDA","basis":"G",
         "defaultAmount":{"quantity":1,"unit":"MEASURE","unitLabel":"3 oz"},"kcalForDefault":110.250}
        """#)

        #expect(row == FoodSummary(
            ref: "usda:b00012345678905", name: "Chicken strips", brand: "Brand", source: "USDA",
            defaultAmount: FoodQuantity(quantity: 1, unit: .measure, unitLabel: "3 oz"), kcalForDefault: dec("110.25")))
    }

    @Test("a food typed in sends what is on the label, and leaves out what was not typed")
    func encodesOwnFood() throws {
        let id = UUID(uuidString: "6F9619FF-8B86-D011-B42D-00C04FC964FF")!
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let food = NewOwnFood(
            name: "Bread", gtin: "00012345678905", servingLabel: "2 slices", servingAmount: dec("43.5"), servingUnit: .g,
            nutrients: Nutrients(kcal: 110, proteinG: 4), clientId: id)

        #expect(String(decoding: try encoder.encode(food), as: UTF8.self)
            == #"{"clientId":"6f9619ff-8b86-d011-b42d-00c04fc964ff","gtin":"00012345678905","name":"Bread","nutrients":{"kcal":110,"proteinG":4},"servingAmount":43.5,"servingLabel":"2 slices","servingUnit":"G"}"#)
        // A draft kept on the phone has to keep the same client id.
        #expect(try JSONDecoder().decode(NewOwnFood.self, from: encoder.encode(food)) == food)
    }

    @Test("search results are shown as the user's own, plain foods and brands")
    func groups() {
        func row(_ source: String?, brand: String? = nil) -> FoodSummary {
            FoodSummary(
                ref: "r", name: "Oats", brand: brand, source: source, defaultAmount: FoodQuantity(quantity: 3, unit: .oz), kcalForDefault: 110)
        }

        #expect(row("MINE", brand: "Mine").group == .own)
        #expect(row("RECIPE").group == .own)
        #expect(row("USDA").group == .plain)
        #expect(row("OPEN_FOOD_FACTS", brand: "Oat House").group == .brands)
        #expect(row("USDA", brand: "Oat House").detailText == "Oat House, 3 oz, 110 kcal")
        #expect(row("OPEN_FOOD_FACTS").needsOpenFoodFactsCredit)
        #expect(!row("USDA").needsOpenFoodFactsCredit)
    }

    @Test("a suggestion that was never logged has no amount to show")
    func suggestionDetail() throws {
        let json = #"[{"ref":"a","name":"Rice","brand":null,"quantity":1,"unit":"CUP","unitLabel":null,"kcal":205.4},{"ref":"off:b","name":"Oats","brand":"Oat House","quantity":null,"unit":null,"unitLabel":null,"kcal":null}]"#
        let read = try JSONDecoder().decode([FoodSuggestion].self, from: Data(json.utf8))

        #expect(read.map(\.detailText) == ["1 cup, 205 kcal", "Oat House"])
        #expect(read.map(\.needsOpenFoodFactsCredit) == [false, true])
    }
}
