import FittCore
import Foundation

/// Foods to pick from: the shared ones, the user's own, and a barcode.
extension Backend {
    // MARK: Foods

    /// The user's own foods first, then plain foods, then brands. The server
    /// wants 2 to 100 characters.
    public func searchFoods(_ text: String, userId: Int64, limit: Int = 25) async throws -> [FoodSummary] {
        let response: FoodsFound = try await get("\(nutrition(userId))/foods/search", query: [
            URLQueryItem(name: "q", value: text), URLQueryItem(name: "limit", value: String(limit)),
        ])
        return response.foods
    }

    /// Nil when the food is no longer there.
    public func food(_ ref: String, userId: Int64) async throws -> Food? {
        do {
            return try await get("\(nutrition(userId))/foods/\(ref)") as Food
        } catch BackendError.problem(status: 404, _), BackendError.unexpectedStatus(404) {
            return nil
        }
    }

    /// Looks a barcode up. `type` is what the scanner read, or nil for a number the
    /// user typed. Not knowing it is an answer, with the number to put into a new
    /// food. A 503 with the code `BARCODE_UNAVAILABLE` means it could not be asked
    /// just now, or this user asked too often, which is not the same.
    public func food(barcode digits: String, type: BarcodeType?, userId: Int64) async throws -> BarcodeAnswer {
        do {
            return .found(try await get(
                "\(nutrition(userId))/foods/barcode/\(digits)", query: type.map { [URLQueryItem(name: "symbology", value: $0.rawValue)] } ?? []))
        } catch BackendError.problem(status: 404, let problem) where problem.code == BarcodeAnswer.unknownCode {
            return .unknown(gtin: problem.gtin)
        }
    }

    // MARK: Own foods

    /// The foods this user typed in, by name.
    public func ownFoods(userId: Int64) async throws -> [OwnFood] {
        let response: OwnFoods = try await get("\(nutrition(userId))/my-foods")
        return response.foods
    }

    /// Safe to repeat with the same food: its client id is known. The server then
    /// answers with the food as it was first stored, so a form that was changed
    /// after a lost answer has to follow with `updateOwnFood`.
    public func createFood(_ food: NewOwnFood, userId: Int64) async throws -> OwnFood {
        try await send("POST", "\(nutrition(userId))/my-foods", body: food, authenticated: true)
    }

    /// Replaces every field. Days that already have the food keep their numbers.
    public func updateOwnFood(_ food: NewOwnFood, foodId: Int64, userId: Int64) async throws -> OwnFood {
        try await send("PUT", "\(nutrition(userId))/my-foods/\(foodId)", body: food, authenticated: true)
    }

    public func deleteOwnFood(_ foodId: Int64, userId: Int64) async throws {
        _ = try await perform("DELETE", "\(nutrition(userId))/my-foods/\(foodId)", body: nil as NoBody?, authenticated: true)
    }

    // MARK: Favorites

    /// The refs of every starred food, newest first.
    public func favoriteFoods(userId: Int64) async throws -> [String] {
        let response: FavoriteRefs = try await get("\(nutrition(userId))/favorites")
        return response.refs
    }

    public func setFavorite(_ favorite: Bool, food ref: String, userId: Int64) async throws {
        _ = try await perform(
            favorite ? "PUT" : "DELETE", "\(nutrition(userId))/favorites/\(ref)", body: nil as NoBody?, authenticated: true)
    }

    func nutrition(_ userId: Int64) -> String { "/api/users/\(userId)/nutrition" }

    private struct FoodsFound: Decodable {
        let foods: [FoodSummary]
    }

    private struct OwnFoods: Decodable {
        let foods: [OwnFood]
    }

    private struct FavoriteRefs: Decodable {
        let refs: [String]
    }
}
