import FittCore
import Foundation
import Testing
@testable import FittAPI
@testable import FittUI

@Suite("Food client")
struct FoodClientTests {
    private static let foodJSON = #"{"ref":"mine:12","name":"Bread","brand":null,"source":"MINE","basis":"G","nutrients":{"kcal":253},"measures":[],"units":["G"]}"#
    private static let ownJSON = #"{"id":12,"ref":"mine:12","clientId":"6f9619ff-8b86-d011-b42d-00c04fc964ff","name":"Bread","brand":null,"gtin":null,"servingLabel":"2 slices","servingAmount":43.500,"servingUnit":"G","nutrients":{"kcal":110.000}}"#

    private let server = StubServer()
    private var backend: Backend { server.backend(tokenStore: InMemoryTokenStore(token: "stored")) }

    private var sent: [String] {
        server.requests.map { "\($0.method) \($0.path)" + ($0.query.map { "?\($0)" } ?? "") }
    }

    @Test("a search sends the text as typed and reads the rows in the server's order")
    func search() async throws {
        server.respond { _ in
            .json(200, #"""
            {"foods":[{"ref":"mine:12","name":"Bread","brand":null,"source":"MINE","basis":"G","defaultAmount":{"quantity":1,"unit":"MEASURE","unitLabel":"2 slices"},"kcalForDefault":110},
                      {"ref":"usda:s1","name":"Bread, rye","brand":null,"source":"USDA","basis":"G","defaultAmount":{"quantity":100,"unit":"G","unitLabel":null},"kcalForDefault":259}]}
            """#)
        }

        let rows = try await backend.searchFoods("mac & cheese", userId: 7)

        #expect(rows.map(\.ref) == ["mine:12", "usda:s1"])
        #expect(rows[1].defaultAmount == FoodQuantity(quantity: 100, unit: .g))
        #expect(sent == ["GET /api/users/7/nutrition/foods/search?q=mac%20%26%20cheese&limit=25"])
    }

    @Test("a food is asked for by its reference, and one that is gone is nil, not an error")
    func food() async throws {
        server.respond { _ in .json(200, Self.foodJSON) }
        #expect(try await backend.food("mine:12", userId: 7)?.name == "Bread")
        #expect(sent == ["GET /api/users/7/nutrition/foods/mine:12"])

        server.respond { _ in .json(404, #"{"status":404,"title":"Food Not Found"}"#) }
        #expect(try await backend.food("mine:12", userId: 7) == nil)

        server.respond { _ in StubResponse(status: 500) }
        await #expect(throws: BackendError.unexpectedStatus(500)) { try await backend.food("mine:12", userId: 7) }
    }

    @Test("a barcode is sent with its type, because eight digits can mean two things")
    func barcode() async throws {
        server.respond { _ in .json(200, Self.foodJSON) }

        guard case .found(let food) = try await backend.food(barcode: "04252614", type: .upcE, userId: 7) else {
            Issue.record("expected a food")
            return
        }

        #expect(food.ref == "mine:12")
        #expect(sent == ["GET /api/users/7/nutrition/foods/barcode/04252614?symbology=UPCE"])
    }

    @Test("a typed barcode is sent without a type, since the user cannot know it")
    func typedBarcode() async throws {
        server.respond { _ in .json(200, Self.foodJSON) }

        _ = try await backend.food(barcode: "04252614", type: nil, userId: 7)

        #expect(sent == ["GET /api/users/7/nutrition/foods/barcode/04252614"])
    }

    @Test("an unknown barcode gives the number for a new food")
    func unknownBarcode() async throws {
        server.respond { _ in
            .json(404, #"{"status":404,"properties":{"code":"BARCODE_UNKNOWN","gtin":"00042100005264"}}"#)
        }

        #expect(try await backend.food(barcode: "04252614", type: .upcE, userId: 7) == .unknown(gtin: "00042100005264"))
    }

    @Test("a barcode nobody could be asked about is not an unknown one, and neither is a route the server lacks")
    func barcodeUnavailable() async {
        server.respond { _ in
            .json(503, #"{"status":503,"properties":{"code":"BARCODE_UNAVAILABLE","gtin":"00042100005264"}}"#)
        }
        await #expect(throws: BackendError.problem(
            status: 503, APIProblem(status: 503, code: "BARCODE_UNAVAILABLE", gtin: "00042100005264"))
        ) { try await backend.food(barcode: "04252614", type: .upcE, userId: 7) }

        server.respond { _ in .json(404, #"{"status":404,"title":"Not Found"}"#) }
        await #expect(throws: BackendError.problem(status: 404, APIProblem(status: 404, title: "Not Found"))) {
            try await backend.food(barcode: "04252614", type: .upcE, userId: 7)
        }
    }

    @Test("own foods are listed, made, changed and deleted on their own routes")
    func ownFoods() async throws {
        server.respond { request in
            switch request.method {
            case "GET": .json(200, #"{"foods":[\#(Self.ownJSON)]}"#)
            case "DELETE": StubResponse(status: 204)
            default: .json(request.method == "POST" ? 201 : 200, Self.ownJSON)
            }
        }
        let bread = NewOwnFood(
            name: "Bread", servingLabel: "2 slices", servingAmount: Decimal(string: "43.5")!, servingUnit: .g,
            nutrients: Nutrients(kcal: 110), clientId: UUID(uuidString: "6F9619FF-8B86-D011-B42D-00C04FC964FF")!)

        let listed = try await backend.ownFoods(userId: 7)
        let made = try await backend.createFood(bread, userId: 7)
        let changed = try await backend.updateOwnFood(bread, foodId: made.id, userId: 7)
        try await backend.deleteOwnFood(made.id, userId: 7)

        #expect(listed == [made])
        #expect(changed.servingAmount == Decimal(string: "43.5"))
        #expect(made.ref == "mine:12")
        #expect(sent == [
            "GET /api/users/7/nutrition/my-foods", "POST /api/users/7/nutrition/my-foods",
            "PUT /api/users/7/nutrition/my-foods/12", "DELETE /api/users/7/nutrition/my-foods/12",
        ])
        #expect(try JSONDecoder().decode(NewOwnFood.self, from: server.requests[1].body) == bread)
    }

    @Test("stars are read as references, and set or taken away one by one")
    func favorites() async throws {
        server.respond { request in
            request.method == "GET" ? .json(200, #"{"refs":["usda:s1","recipe:4"]}"#) : StubResponse(status: 204)
        }

        #expect(try await backend.favoriteFoods(userId: 7) == ["usda:s1", "recipe:4"])
        try await backend.setFavorite(true, food: "recipe:4", userId: 7)
        try await backend.setFavorite(false, food: "usda:s1", userId: 7)

        #expect(sent == [
            "GET /api/users/7/nutrition/favorites", "PUT /api/users/7/nutrition/favorites/recipe:4",
            "DELETE /api/users/7/nutrition/favorites/usda:s1",
        ])
    }
}
