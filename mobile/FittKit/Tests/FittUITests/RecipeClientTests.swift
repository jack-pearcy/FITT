import FittCore
import Foundation
import Testing
@testable import FittAPI
@testable import FittUI

@Suite("Recipe client")
struct RecipeClientTests {
    private static let perServing = #"{"count":1,"nutrients":{"kcal":300},"known":{"kcal":1}}"#
    private static let recipeJSON = #"{"id":4,"clientId":"c","kind":"RECIPE","name":"Porridge","servings":2,"steps":"Stir","perServing":\#(perServing),"items":[]}"#

    private let server = StubServer()
    private var backend: Backend { server.backend(tokenStore: InMemoryTokenStore(token: "stored")) }

    private var sent: [String] {
        server.requests.map { "\($0.method) \($0.path)" + ($0.query.map { "?\($0)" } ?? "") }
    }

    @Test("the list can ask for one kind or for both")
    func list() async throws {
        server.respond { _ in
            .json(200, #"{"recipes":[{"id":4,"kind":"RECIPE","name":"Porridge","servings":2.00,"perServing":\#(Self.perServing)}]}"#)
        }

        #expect(try await backend.recipes(.recipe, userId: 7).map(\.name) == ["Porridge"])
        _ = try await backend.recipes(userId: 7)

        #expect(sent == ["GET /api/users/7/nutrition/recipes?kind=RECIPE", "GET /api/users/7/nutrition/recipes"])
    }

    @Test("a recipe is read, made, changed and deleted on its own routes")
    func changes() async throws {
        server.respond { request in
            request.method == "DELETE" ? StubResponse(status: 204) : .json(request.method == "POST" ? 201 : 200, Self.recipeJSON)
        }
        var draft = RecipeDraft(kind: .recipe)
        draft.name = "Porridge"
        draft.items = [RecipeDraft.Item(
            foodRef: "usda:s1", name: "Oats", amount: FoodQuantity(quantity: 80, unit: .g), nutrients: Nutrients(kcal: 300))]

        let made = try await backend.createRecipe(draft.recipe(), userId: 7)
        #expect(try await backend.recipe(made.id, userId: 7) == made)
        _ = try await backend.updateRecipe(draft.recipe(), recipeId: made.id, userId: 7)
        try await backend.deleteRecipe(made.id, userId: 7)

        #expect(sent == [
            "POST /api/users/7/nutrition/recipes", "GET /api/users/7/nutrition/recipes/4",
            "PUT /api/users/7/nutrition/recipes/4", "DELETE /api/users/7/nutrition/recipes/4",
        ])
    }

    @Test("logging sends the servings, the day and the meal, and reads the entries it made")
    func log() async throws {
        server.respond { _ in
            .json(201, #"{"entries":[{"id":9,"clientId":"c","date":"2027-01-01","meal":"DINNER","foodRef":"recipe:4","name":"Porridge","brand":null,"quantity":1.500,"unit":"SERVING","unitLabel":null,"basis":"SERVING","basisAmount":1.500,"nutrients":{"kcal":450},"estimated":false}]}"#)
        }
        let log = RecipeLog(servings: Decimal(string: "1.5")!, date: CalendarDate(year: 2027, month: 1, day: 1), meal: .dinner)

        let entries = try await backend.logRecipe(log, recipeId: 4, userId: 7)

        #expect(entries.map(\.id) == [9])
        #expect(sent == ["POST /api/users/7/nutrition/recipes/4/log"])
        #expect(try JSONDecoder().decode(RecipeLog.self, from: server.requests[0].body) == log)
    }
}
