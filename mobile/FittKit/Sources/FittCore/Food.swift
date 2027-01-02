import Foundation

/// What the numbers of a food are for: 100 g, 100 ml, or one serving when
/// nobody said what a serving weighs.
public enum FoodBasis: String, Codable, Sendable {
    case grams = "G"
    case milliliters = "ML"
    case serving = "SERVING"
}

/// The units an amount of food can be in. Mirrors the backend `FoodUnit` enum.
/// Cups and spoons are the sizes US food labels use.
public enum FoodUnit: String, Codable, CaseIterable, Sendable {
    case g = "G"
    case kg = "KG"
    case oz = "OZ"
    case lb = "LB"
    case ml = "ML"
    case l = "L"
    case tsp = "TSP"
    case tbsp = "TBSP"
    case flOz = "FL_OZ"
    case cup = "CUP"
    /// One of the food's own measures, named by its label ("1 large").
    case measure = "MEASURE"
    case serving = "SERVING"
    /// Calories typed without a food. Never an amount of a food.
    case kcal = "KCAL"

    /// As written after a number. `quantity` picks "cup" or "cups".
    public func name(for quantity: Decimal = 1) -> String {
        switch self {
        case .g, .kg, .oz, .lb, .ml, .tsp, .tbsp, .kcal: rawValue.lowercased()
        case .l: "L"
        case .flOz: "fl oz"
        case .cup: quantity > 1 ? "cups" : "cup"
        case .serving: quantity > 1 ? "servings" : "serving"
        case .measure: ""
        }
    }
}

/// One of the eight numbers FITT keeps for a food, in the order they are shown.
/// The raw value is the name the API uses.
public enum Nutrient: String, CaseIterable, Sendable {
    case kcal, proteinG, carbsG, fatG, fiberG, sugarG, saturatedFatG, sodiumMg

    public var name: String {
        switch self {
        case .kcal: "Calories"
        case .proteinG: "Protein"
        case .carbsG: "Carbs"
        case .fatG: "Fat"
        case .fiberG: "Fiber"
        case .sugarG: "Sugar"
        case .saturatedFatG: "Saturated fat"
        case .sodiumMg: "Sodium"
        }
    }

    /// A value for display: calories and milligrams whole, grams to one place.
    /// Nil is not zero, the source did not say, so it shows as a dash.
    public func text(_ value: Decimal?) -> String {
        guard let value else { return "–" }
        switch self {
        case .kcal: return value.rounded(scale: 0).formatted()
        case .sodiumMg: return "\(value.rounded(scale: 0).formatted()) mg"
        default: return "\(value.rounded(scale: 1).formatted()) g"
        }
    }
}

/// Mirrors the backend `Nutrients` record. Only calories are always there.
public struct Nutrients: Codable, Equatable, Sendable {
    public var kcal: Decimal?
    public var proteinG: Decimal?
    public var carbsG: Decimal?
    public var fatG: Decimal?
    public var fiberG: Decimal?
    public var sugarG: Decimal?
    public var saturatedFatG: Decimal?
    public var sodiumMg: Decimal?

    public init(
        kcal: Decimal? = nil, proteinG: Decimal? = nil, carbsG: Decimal? = nil, fatG: Decimal? = nil,
        fiberG: Decimal? = nil, sugarG: Decimal? = nil, saturatedFatG: Decimal? = nil, sodiumMg: Decimal? = nil
    ) {
        self.kcal = kcal
        self.proteinG = proteinG
        self.carbsG = carbsG
        self.fatG = fatG
        self.fiberG = fiberG
        self.sugarG = sugarG
        self.saturatedFatG = saturatedFatG
        self.sodiumMg = sodiumMg
    }

    public subscript(_ nutrient: Nutrient) -> Decimal? {
        switch nutrient {
        case .kcal: kcal
        case .proteinG: proteinG
        case .carbsG: carbsG
        case .fatG: fatG
        case .fiberG: fiberG
        case .sugarG: sugarG
        case .saturatedFatG: saturatedFatG
        case .sodiumMg: sodiumMg
        }
    }

    /// Every number changed the same way. One that is not known stays that way.
    func map(_ change: (Decimal) -> Decimal) -> Nutrients {
        Nutrients(
            kcal: kcal.map(change), proteinG: proteinG.map(change), carbsG: carbsG.map(change), fatG: fatG.map(change),
            fiberG: fiberG.map(change), sugarG: sugarG.map(change), saturatedFatG: saturatedFatG.map(change),
            sodiumMg: sodiumMg.map(change))
    }
}

/// Mirrors the backend `NutrientTotals` record: a sum, and how many of its
/// foods had each number.
public struct NutrientTotals: Decodable, Equatable, Sendable {
    public let count: Int
    public let nutrients: Nutrients
    /// By API name, so a number a newer server adds does not break the read.
    public let known: [String: Int]

    public init(count: Int, nutrients: Nutrients, known: [String: Int]) {
        self.count = count
        self.nutrients = nutrients
        self.known = known
    }

    /// "2 of 5 foods do not say", or nil when every food has the number.
    public func missingText(_ nutrient: Nutrient) -> String? {
        let missing = count - (known[nutrient.rawValue] ?? 0)
        guard missing > 0 else { return nil }
        return "\(missing) of \(count) \(count == 1 ? "food" : "foods") \(missing == 1 ? "does" : "do") not say"
    }
}

/// How much of a food: 1.5 cups, 200 g, 2 of its own "1 large".
public struct FoodQuantity: Codable, Hashable, Sendable {
    public var quantity: Decimal
    public var unit: FoodUnit
    /// The label of the measure. Only a `measure` has one.
    public var unitLabel: String?

    public init(quantity: Decimal, unit: FoodUnit, unitLabel: String? = nil) {
        self.quantity = quantity
        self.unit = unit
        self.unitLabel = unit == .measure ? unitLabel : nil
    }

    /// "150 g", "1.5 cups", "1 large", "2 × 1 large". Nil for a quick add, which has no amount.
    public var text: String? {
        switch unit {
        case .kcal: nil
        case .measure: quantity == 1 ? unitLabel : "\(quantity.formatted()) × \(unitLabel ?? "")"
        default: "\(quantity.formatted()) \(unit.name(for: quantity))"
        }
    }
}

/// A measure the food itself comes with. `basisAmount` is what the whole label
/// comes to, in the food's basis. `unit` and `unitQuantity` say the same in a
/// unit FITT knows, and are `measure` and nil when the label is no such unit.
public struct FoodMeasure: Codable, Equatable, Sendable {
    public let label: String
    public let unit: FoodUnit
    public let unitQuantity: Decimal?
    public let basisAmount: Decimal

    public init(label: String, unit: FoodUnit = .measure, unitQuantity: Decimal? = nil, basisAmount: Decimal) {
        self.label = label
        self.unit = unit
        self.unitQuantity = unitQuantity
        self.basisAmount = basisAmount
    }
}

/// A food with everything the Amount screen needs. `nutrients` are per 100 g,
/// per 100 ml or per serving, as `basis` says.
public struct Food: Codable, Equatable, Identifiable, Sendable {
    /// Names the food on the server, such as `usda:s01123`. Sent back as it came.
    public let ref: String
    public let name: String
    public let brand: String?
    /// Kept as text, so a source a newer server adds does not break the read.
    public let source: String?
    public let basis: FoodBasis
    public let nutrients: Nutrients
    public let measures: [FoodMeasure]
    /// The units the server takes for this food.
    public let units: [FoodUnit]

    public var id: String { ref }

    public init(
        ref: String, name: String, brand: String? = nil, source: String? = nil, basis: FoodBasis,
        nutrients: Nutrients, measures: [FoodMeasure] = [], units: [FoodUnit]
    ) {
        self.ref = ref
        self.name = name
        self.brand = brand
        self.source = source
        self.basis = basis
        self.nutrients = nutrients
        self.measures = measures
        self.units = units
    }

    /// The licence of Open Food Facts asks for its name beside the food.
    public var needsOpenFoodFactsCredit: Bool { source == "OPEN_FOOD_FACTS" }
}

/// One row of a search.
public struct FoodSummary: Decodable, Equatable, Identifiable, Sendable {
    public let ref: String
    public let name: String
    public let brand: String?
    public let source: String?
    /// What one tap on the plus adds, and its calories.
    public let defaultAmount: FoodQuantity
    public let kcalForDefault: Decimal

    public var id: String { ref }

    public init(
        ref: String, name: String, brand: String? = nil, source: String? = nil,
        defaultAmount: FoodQuantity, kcalForDefault: Decimal
    ) {
        self.ref = ref
        self.name = name
        self.brand = brand
        self.source = source
        self.defaultAmount = defaultAmount
        self.kcalForDefault = kcalForDefault
    }
}

extension FoodSummary {
    /// The parts a search result is shown in, in this order.
    public enum Group: String, CaseIterable, Sendable {
        case own = "My foods"
        case plain = "Foods"
        case brands = "Brands"
    }

    public var group: Group {
        if source == "MINE" || source == "RECIPE" { return .own }
        return brand == nil ? .plain : .brands
    }

    public var needsOpenFoodFactsCredit: Bool { source == "OPEN_FOOD_FACTS" }

    /// "Brand name, 3 oz, 110 kcal"
    public var detailText: String { Self.detail(brand, defaultAmount, kcalForDefault) }

    static func detail(_ brand: String?, _ amount: FoodQuantity?, _ kcal: Decimal?) -> String {
        [brand, amount?.text, kcal.map { "\(Nutrient.kcal.text($0)) kcal" }].compactMap { $0 }.joined(separator: ", ")
    }
}

extension FoodSuggestion {
    /// "1 cup, 205 kcal". Only the brand, or nothing, for a food that was never logged.
    public var detailText: String { FoodSummary.detail(brand, amount, kcal) }
}
