import Foundation
import Testing
@testable import FittCore

@Suite("Recipes")
struct RecipeTests {
    private let id = UUID(uuidString: "6F9619FF-8B86-D011-B42D-00C04FC964FF")!

    private func dec(_ text: String) -> Decimal { Decimal(string: text)! }

    private func oats(_ nutrients: Nutrients = Nutrients(kcal: 300, fiberG: 8)) -> RecipeDraft.Item {
        RecipeDraft.Item(foodRef: "usda:s1", name: "Oats", amount: FoodQuantity(quantity: 80, unit: .g), nutrients: nutrients)
    }

    private func draft(name: String = "Porridge", servings: String = "2", items: Int = 1) -> RecipeDraft {
        var draft = RecipeDraft(kind: .recipe, clientId: id)
        draft.name = name
        draft.servings = servings
        draft.items = (0..<items).map { _ in oats() }
        return draft
    }

    private func problems(_ draft: RecipeDraft) -> [String: String]? {
        do {
            _ = try draft.recipe()
            return nil
        } catch {
            return error.fields
        }
    }

    @Test("a draft sends a food by its amount, and typed numbers by their name")
    func encodes() throws {
        var draft = draft(name: "  Porridge ")
        draft.items.append(RecipeDraft.Item(
            foodRef: nil, name: "Topping", amount: FoodQuantity(quantity: 1, unit: .kcal), nutrients: Nutrients(kcal: 50), estimated: true))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]

        #expect(String(decoding: try encoder.encode(draft.recipe()), as: UTF8.self)
            == #"{"clientId":"6f9619ff-8b86-d011-b42d-00c04fc964ff","items":[{"estimated":false,"foodRef":"usda:s1","quantity":80,"unit":"G"},{"estimated":true,"name":"Topping","nutrients":{"kcal":50}}],"kind":"RECIPE","name":"Porridge","servings":2}"#)
    }

    @Test("a name and at least one food are needed, and the limits are the server's")
    func limits() {
        #expect(problems(draft(name: "  ", items: 0)) == ["name": "Name is required", "items": "Add 1 to 50 foods"])
        #expect(problems(draft(name: String(repeating: "a", count: 201))) == ["name": "Name must be 200 characters or fewer"])
        #expect(problems(draft(items: 50)) == nil)
        #expect(problems(draft(items: 51)) == ["items": "Add 1 to 50 foods"])
        var long = draft()
        long.steps = String(repeating: "a", count: 10_001)
        #expect(problems(long) == ["steps": "Steps must be 10000 characters or fewer"])
    }

    @Test("servings are 0.1 to 1000 with at most two decimals", arguments: [
        ("0.1", true), ("1000", true), ("2,5", true), ("1.25", true), ("0.09", false), ("1000.01", false), ("1.255", false), ("", false), ("two", false),
    ])
    func servings(text: String, accepted: Bool) {
        #expect((problems(draft(servings: text)) == nil) == accepted)
        #expect((draft(servings: text).perServing != nil) == accepted)
    }

    @Test("one serving adds up what is known and says what is not")
    func perServing() throws {
        var draft = draft(servings: "3")
        draft.items.append(oats(Nutrients(kcal: 100)))

        let serving = try #require(draft.perServing)

        #expect(serving.nutrients.kcal == dec("133.333"))
        #expect(serving.nutrients.fiberG == dec("2.667"))
        #expect(serving.missingText(.fiberG) == "1 of 2 foods does not say")
        #expect(serving.nutrients.sodiumMg == nil)
    }

    @Test("an empty recipe adds up to zero, as an empty day does")
    func emptyPerServing() {
        #expect(draft(items: 0).perServing?.nutrients.sodiumMg == 0)
    }

    @Test("each of the eight numbers is added up on its own")
    func perServingOfAll() {
        let all = Nutrients(kcal: 1, proteinG: 2, carbsG: 3, fatG: 4, fiberG: 5, sugarG: 6, saturatedFatG: 7, sodiumMg: 8)
        var draft = draft(servings: "1", items: 0)
        draft.items = [oats(all)]

        #expect(draft.perServing?.nutrients == all)
    }

    @Test("a saved recipe opens in the form with every field, since saving replaces them all")
    func roundTrip() throws {
        let json = #"""
        {"id":4,"clientId":"c","kind":"MEAL","name":"Lunch","servings":1.50,"steps":"Boil.\nPeel.",
         "perServing":{"count":2,"nutrients":{"kcal":200},"known":{"kcal":2}},
         "items":[{"foodRef":"usda:s1","name":"Egg","brand":"Farm","quantity":2.000,"unit":"MEASURE","unitLabel":"1 large","basis":"G","basisAmount":100.000,"nutrients":{"kcal":143.000},"estimated":true},
                  {"foodRef":null,"name":"Sauce","brand":null,"quantity":1.000,"unit":"KCAL","unitLabel":null,"basis":"SERVING","basisAmount":1.000,"nutrients":{"kcal":157.000},"estimated":false}]}
        """#
        let draft = RecipeDraft(recipe: try JSONDecoder().decode(Recipe.self, from: Data(json.utf8)))

        #expect(draft.items.map(\.brand) == ["Farm", nil])
        #expect(draft.items.map(\.nutrients.kcal) == [143, 157])
        #expect(try draft.recipe() == NewRecipe(
            clientId: ClientId.text(draft.clientId), kind: .meal, name: "Lunch", servings: dec("1.5"), steps: "Boil.\nPeel.",
            items: [
                NewRecipe.Item(foodRef: "usda:s1", quantity: 2, unit: .measure, unitLabel: "1 large", name: nil, nutrients: nil, estimated: true),
                NewRecipe.Item(foodRef: nil, quantity: nil, unit: nil, unitLabel: nil, name: "Sauce", nutrients: Nutrients(kcal: 157), estimated: false),
            ]))
        #expect(try JSONDecoder().decode(RecipeDraft.self, from: JSONEncoder().encode(draft)) == draft)
    }
}
