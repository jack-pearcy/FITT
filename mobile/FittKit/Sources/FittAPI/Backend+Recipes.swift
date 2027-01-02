import FittCore
import Foundation

/// Saved meals and recipes.
extension Backend {
    /// By name. No `kind` gives both.
    public func recipes(_ kind: RecipeKind? = nil, userId: Int64) async throws -> [RecipeSummary] {
        let response: Recipes = try await get(
            "\(nutrition(userId))/recipes", query: kind.map { [URLQueryItem(name: "kind", value: $0.rawValue)] } ?? [])
        return response.recipes
    }

    public func recipe(_ recipeId: Int64, userId: Int64) async throws -> Recipe {
        try await get("\(nutrition(userId))/recipes/\(recipeId)")
    }

    /// Safe to repeat with the same recipe: its client id is known. The server then
    /// answers with the recipe as it was first stored, so a form that was changed
    /// after a lost answer has to follow with `updateRecipe`.
    public func createRecipe(_ recipe: NewRecipe, userId: Int64) async throws -> Recipe {
        try await send("POST", "\(nutrition(userId))/recipes", body: recipe, authenticated: true)
    }

    /// Replaces the whole recipe. Days that already have it keep their numbers.
    public func updateRecipe(_ recipe: NewRecipe, recipeId: Int64, userId: Int64) async throws -> Recipe {
        try await send("PUT", "\(nutrition(userId))/recipes/\(recipeId)", body: recipe, authenticated: true)
    }

    public func deleteRecipe(_ recipeId: Int64, userId: Int64) async throws {
        _ = try await perform("DELETE", "\(nutrition(userId))/recipes/\(recipeId)", body: nil as NoBody?, authenticated: true)
    }

    /// Adds a recipe as one entry, or the foods of a saved meal. Safe to repeat
    /// with the same client id, also when the recipe has changed since.
    public func logRecipe(_ log: RecipeLog, recipeId: Int64, userId: Int64) async throws -> [DiaryEntry] {
        let response: DiaryEntries = try await send(
            "POST", "\(nutrition(userId))/recipes/\(recipeId)/log", body: log, authenticated: true)
        return response.entries
    }

    private struct Recipes: Decodable {
        let recipes: [RecipeSummary]
    }
}
