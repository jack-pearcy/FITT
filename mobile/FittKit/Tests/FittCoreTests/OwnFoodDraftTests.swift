import Foundation
import Testing
@testable import FittCore

@Suite("Own food form")
struct OwnFoodDraftTests {
    private func dec(_ text: String) -> Decimal { Decimal(string: text)! }

    private func bread() -> OwnFoodDraft {
        var draft = OwnFoodDraft(gtin: "00012345678905")
        draft.name = " Bread "
        draft[.kcal] = "110"
        return draft
    }

    private func problems(_ draft: OwnFoodDraft) -> [String: String]? {
        do {
            _ = try draft.food()
            return nil
        } catch {
            return error.fields
        }
    }

    @Test("a name and calories are enough, and what was left empty is not sent as zero")
    func smallest() throws {
        let draft = bread()
        let food = try draft.food()

        #expect(food == NewOwnFood(
            name: "Bread", gtin: "00012345678905", nutrients: Nutrients(kcal: 110), clientId: draft.clientId))
        #expect(food.servingUnit == nil)
    }

    @Test("a typed zero is a zero")
    func zero() throws {
        var draft = bread()
        draft[.fatG] = "0"

        #expect(try draft.food().nutrients == Nutrients(kcal: 110, fatG: 0))
    }

    @Test("a serving with a weight sends its unit")
    func serving() throws {
        var draft = bread()
        draft.servingLabel = "1 glass"
        draft.servingAmount = "250,5"
        draft.servingUnit = .ml
        let food = try draft.food()

        #expect(food.servingLabel == "1 glass")
        #expect(food.servingAmount == dec("250.5"))
        #expect(food.servingUnit == .ml)
    }

    @Test("every wrong field is named the way the server names it")
    func wrongFields() {
        var draft = OwnFoodDraft()
        draft.brand = String(repeating: "b", count: 121)
        draft.servingAmount = "0"
        draft[.sodiumMg] = "1.2345"
        draft[.fatG] = "-1"

        #expect(problems(draft)?.keys.sorted()
            == ["brand", "name", "nutrients.fatG", "nutrients.kcal", "nutrients.sodiumMg", "servingAmount"])
        #expect(problems(OwnFoodDraft()) == ["name": "Name is required", "nutrients.kcal": "Calories are required"])
    }

    @Test("calories stop at what one entry can hold")
    func calorieLimit() {
        var draft = bread()
        draft[.kcal] = "20000"
        #expect(problems(draft) == nil)
        draft[.kcal] = "20000.001"
        #expect(problems(draft)?.keys.sorted() == ["nutrients.kcal"])
    }

    @Test("a saved food opens in the form as typed, with every field, since saving replaces them all")
    func roundTrip() throws {
        let json = #"{"id":12,"ref":"mine:12","clientId":"c","name":"Shake","brand":"Brand","gtin":"00012345678905","servingLabel":"1 bottle","servingAmount":250.500,"servingUnit":"ML","nutrients":{"kcal":110.000,"proteinG":4.250,"carbsG":3,"fatG":4,"fiberG":5,"sugarG":6,"saturatedFatG":7,"sodiumMg":8}}"#
        let draft = OwnFoodDraft(food: try JSONDecoder().decode(OwnFood.self, from: Data(json.utf8)))

        #expect(draft[.proteinG] == "4.25")
        #expect(try draft.food() == NewOwnFood(
            name: "Shake", brand: "Brand", gtin: "00012345678905", servingLabel: "1 bottle", servingAmount: dec("250.5"), servingUnit: .ml,
            nutrients: Nutrients(
                kcal: 110, proteinG: dec("4.25"), carbsG: 3, fatG: 4, fiberG: 5, sugarG: 6, saturatedFatG: 7, sodiumMg: 8),
            clientId: draft.clientId))
        #expect(try JSONDecoder().decode(OwnFoodDraft.self, from: JSONEncoder().encode(draft)) == draft)
    }

    @Test("a number the saved food does not have opens empty")
    func missingOpensEmpty() throws {
        let json = #"{"id":12,"ref":"mine:12","clientId":"c","name":"Bread","brand":null,"gtin":null,"servingLabel":null,"servingAmount":null,"servingUnit":null,"nutrients":{"kcal":110,"fatG":null}}"#
        let draft = OwnFoodDraft(food: try JSONDecoder().decode(OwnFood.self, from: Data(json.utf8)))

        #expect(draft[.fatG] == "")
        #expect(try draft.food() == NewOwnFood(name: "Bread", nutrients: Nutrients(kcal: 110), clientId: draft.clientId))
    }
}
