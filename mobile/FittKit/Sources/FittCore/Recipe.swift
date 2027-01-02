import Foundation

/// A recipe is logged as one food. A saved meal is logged as the foods in it.
public enum RecipeKind: String, Codable, CaseIterable, Sendable {
    case meal = "MEAL"
    case recipe = "RECIPE"
}

/// One row of the list. Mirrors the backend `RecipeSummaryResponse` record.
public struct RecipeSummary: Decodable, Equatable, Identifiable, Sendable {
    public let id: Int64
    public let kind: RecipeKind
    public let name: String
    /// How many servings all the items together make.
    public let servings: Decimal
    /// Here `count` is the number of items.
    public let perServing: NutrientTotals
}

/// A food inside a recipe, with its own copy of the numbers. `nutrients` are for
/// the whole amount of the item.
public struct RecipeItem: Decodable, Equatable, Sendable {
    /// Nil for an item typed in as numbers.
    public let foodRef: String?
    public let name: String
    public let brand: String?
    public let quantity: Decimal
    public let unit: FoodUnit
    public let unitLabel: String?
    public let basis: FoodBasis
    public let basisAmount: Decimal
    public let nutrients: Nutrients
    public let estimated: Bool

    public var amount: FoodQuantity { FoodQuantity(quantity: quantity, unit: unit, unitLabel: unitLabel) }
}

/// Mirrors the backend `RecipeResponse` record.
public struct Recipe: Decodable, Equatable, Identifiable, Sendable {
    public let id: Int64
    public let clientId: String
    public let kind: RecipeKind
    public let name: String
    public let servings: Decimal
    public let steps: String?
    public let perServing: NutrientTotals
    public let items: [RecipeItem]
}

/// The body of `POST /recipes` and `PUT /recipes/{id}`: always the whole recipe.
public struct NewRecipe: Encodable, Equatable, Sendable {
    /// A food with an amount, or the numbers themselves with a name.
    public struct Item: Encodable, Equatable, Sendable {
        public let foodRef: String?
        public let quantity: Decimal?
        public let unit: FoodUnit?
        public let unitLabel: String?
        public let name: String?
        public let nutrients: Nutrients?
        public let estimated: Bool
    }

    /// Made once per new recipe. A change names its recipe in the path instead.
    public let clientId: String
    public let kind: RecipeKind
    public let name: String
    public let servings: Decimal
    public let steps: String?
    public let items: [Item]
}

/// The body of `POST /recipes/{id}/log`. Every retry sends the same client id.
public struct RecipeLog: Codable, Equatable, Sendable {
    public let clientId: String
    public let date: CalendarDate
    public let meal: Meal
    /// How many servings were eaten, of the number the recipe makes.
    public let servings: Decimal

    public init(servings: Decimal, date: CalendarDate, meal: Meal, clientId: UUID = UUID()) {
        self.clientId = ClientId.text(clientId)
        self.date = date
        self.meal = meal
        self.servings = servings
    }
}

/// A recipe or saved meal being built. `recipe()` turns it into a request or says
/// which fields are wrong, under the server's names. It is Codable so that an
/// unsaved one can be kept on the device, with the client id it will be sent with.
public struct RecipeDraft: Codable, Equatable, Sendable {
    public static let maxNameLength = 200
    public static let maxStepsLength = 10_000
    public static let maxItems = 50
    public static let servings: ClosedRange<Decimal> = Decimal(string: "0.1")!...1000

    /// `nutrients` are for the whole amount: what the screen adds up while the
    /// user builds. Only an item without a food sends them.
    public struct Item: Codable, Equatable, Identifiable, Sendable {
        public let id: UUID
        public let foodRef: String?
        public let name: String
        public let brand: String?
        public var amount: FoodQuantity
        public var nutrients: Nutrients
        public let estimated: Bool

        public init(
            id: UUID = UUID(), foodRef: String?, name: String, brand: String? = nil,
            amount: FoodQuantity, nutrients: Nutrients, estimated: Bool = false
        ) {
            self.id = id
            self.foodRef = foodRef
            self.name = name
            self.brand = brand
            self.amount = amount
            self.nutrients = nutrients
            self.estimated = estimated
        }
    }

    public let clientId: UUID
    public let kind: RecipeKind
    public var name = ""
    /// As typed.
    public var servings = "1"
    public var steps = ""
    public var items: [Item] = []

    public init(kind: RecipeKind, clientId: UUID = UUID()) {
        self.kind = kind
        self.clientId = clientId
    }

    /// A saved recipe, for the edit form.
    public init(recipe: Recipe) {
        self.init(kind: recipe.kind)
        name = recipe.name
        servings = "\(recipe.servings)"
        steps = recipe.steps ?? ""
        items = recipe.items.map {
            Item(foodRef: $0.foodRef, name: $0.name, brand: $0.brand, amount: $0.amount, nutrients: $0.nutrients,
                 estimated: $0.estimated)
        }
    }

    public var canAddItem: Bool { items.count < Self.maxItems }

    /// One serving, as far as it is known. Nil while the servings are not a number
    /// the server takes.
    public var perServing: NutrientTotals? {
        guard let count = parsedServings else { return nil }
        return NutrientTotals(of: items.map(\.nutrients), dividedBy: count)
    }

    private var parsedServings: Decimal? {
        guard let value = DecimalInput.parse(servings), Self.servings.contains(value), value.rounded(scale: 2) == value
        else { return nil }
        return value
    }

    public func recipe() throws(ValidationFailure) -> NewRecipe {
        var problems: [String: String] = [:]

        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedName.isEmpty {
            problems["name"] = "Name is required"
        } else if trimmedName.utf16.count > Self.maxNameLength {
            problems["name"] = "Name must be \(Self.maxNameLength) characters or fewer"
        }
        let servings = parsedServings
        if servings == nil {
            problems["servings"] = "Enter servings from 0.1 to 1000, with at most 2 decimal places"
        }
        let trimmedSteps = steps.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedSteps.utf16.count > Self.maxStepsLength {
            problems["steps"] = "Steps must be \(Self.maxStepsLength) characters or fewer"
        }
        if items.isEmpty || items.count > Self.maxItems {
            problems["items"] = "Add 1 to \(Self.maxItems) foods"
        }

        guard problems.isEmpty, let servings else { throw ValidationFailure(fields: problems) }
        return NewRecipe(
            clientId: ClientId.text(clientId), kind: kind, name: trimmedName, servings: servings,
            steps: trimmedSteps.isEmpty ? nil : trimmedSteps,
            items: items.map { item in
                item.foodRef == nil
                    ? NewRecipe.Item(
                        foodRef: nil, quantity: nil, unit: nil, unitLabel: nil,
                        name: item.name, nutrients: item.nutrients, estimated: item.estimated)
                    : NewRecipe.Item(
                        foodRef: item.foodRef, quantity: item.amount.quantity, unit: item.amount.unit,
                        unitLabel: item.amount.unitLabel, name: nil, nutrients: nil, estimated: item.estimated)
            })
    }
}

extension NutrientTotals {
    /// Adds up what is known, as the server does: a number that no food has stays
    /// missing, and the sum of nothing is zero.
    init(of foods: [Nutrients], dividedBy parts: Decimal = 1) {
        func sum(_ nutrient: Nutrient) -> Decimal? {
            let values = foods.compactMap { $0[nutrient] }
            return values.isEmpty && !foods.isEmpty ? nil : (values.reduce(0, +) / parts).rounded(scale: 3)
        }
        self.init(
            count: foods.count,
            nutrients: Nutrients(
                kcal: sum(.kcal), proteinG: sum(.proteinG), carbsG: sum(.carbsG), fatG: sum(.fatG), fiberG: sum(.fiberG),
                sugarG: sum(.sugarG), saturatedFatG: sum(.saturatedFatG), sodiumMg: sum(.sodiumMg)),
            known: Dictionary(uniqueKeysWithValues: Nutrient.allCases.map { nutrient in
                (nutrient.rawValue, foods.count { $0[nutrient] != nil })
            }))
    }
}
