import Foundation

/// The four parts of a day, in the order a day shows them.
public enum Meal: String, Codable, CaseIterable, Sendable {
    case breakfast = "BREAKFAST"
    case lunch = "LUNCH"
    case dinner = "DINNER"
    case snack = "SNACK"

    public var name: String {
        switch self {
        case .breakfast: "Breakfast"
        case .lunch: "Lunch"
        case .dinner: "Dinner"
        case .snack: "Snacks"
        }
    }
}

/// Mirrors the backend `DiaryEntryResponse` record. The name and numbers are the
/// entry's own copy, so a past day never changes when the food does.
public struct DiaryEntry: Decodable, Equatable, Identifiable, Sendable {
    public let id: Int64
    public let clientId: String
    public let date: CalendarDate
    public let meal: Meal
    /// Nil for a quick add. The food can be gone: the entry still shows.
    public let foodRef: String?
    public let name: String
    public let brand: String?
    public let quantity: Decimal
    public let unit: FoodUnit
    public let unitLabel: String?
    public let basis: FoodBasis
    public let basisAmount: Decimal
    /// For the whole amount, not per 100.
    public let nutrients: Nutrients
    /// True when the amount is a guess.
    public let estimated: Bool

    public init(
        id: Int64, clientId: String, date: CalendarDate, meal: Meal, foodRef: String?, name: String, brand: String? = nil,
        quantity: Decimal, unit: FoodUnit, unitLabel: String? = nil, basis: FoodBasis, basisAmount: Decimal,
        nutrients: Nutrients, estimated: Bool = false
    ) {
        self.id = id
        self.clientId = clientId
        self.date = date
        self.meal = meal
        self.foodRef = foodRef
        self.name = name
        self.brand = brand
        self.quantity = quantity
        self.unit = unit
        self.unitLabel = unitLabel
        self.basis = basis
        self.basisAmount = basisAmount
        self.nutrients = nutrients
        self.estimated = estimated
    }

    public var isQuickAdd: Bool { unit == .kcal }
    public var amount: FoodQuantity { FoodQuantity(quantity: quantity, unit: unit, unitLabel: unitLabel) }

    /// Stands in for a food that is gone, so the amount can still be changed. The
    /// amount it was logged with is the one measure still known: "2 slices, 60 g"
    /// can become 3 slices or 90 g, but not cups. Nil for a quick add.
    public var storedFood: Food? {
        guard !isQuickAdd, let foodRef, quantity > 0, basisAmount > 0 else { return nil }
        let perOne = basisAmount / quantity
        // A unit of the food's own kind needs no measure: grams of a solid are grams.
        let logged: [FoodMeasure] = if unit == .measure {
            [FoodMeasure(label: unitLabel ?? "", basisAmount: perOne)]
        } else if unit.basis != basis {
            [FoodMeasure(label: "1 \(unit.name())", unit: unit, unitQuantity: 1, basisAmount: perOne)]
        } else {
            []
        }
        let factor = (basis == .serving ? 1 : 100) / basisAmount
        return Food(
            ref: foodRef, name: name, brand: brand, basis: basis, nutrients: nutrients.map { $0 * factor }, measures: logged,
            units: FoodUnit.allCases.filter { $0 == unit || ($0.basis != nil && ($0.basis == basis || $0.basis == unit.basis)) })
    }
}

/// What a day aims for. Any of them can be nil: no goal is set, or there is
/// nothing to work it out from.
public struct DailyFoodGoals: Decodable, Equatable, Sendable {
    public let kcal: Int?
    public let proteinG: Int?
    public let carbsG: Int?
    public let fatG: Int?

    public init(kcal: Int? = nil, proteinG: Int? = nil, carbsG: Int? = nil, fatG: Int? = nil) {
        self.kcal = kcal
        self.proteinG = proteinG
        self.carbsG = carbsG
        self.fatG = fatG
    }
}

/// Mirrors the backend `DiaryDayResponse` record.
public struct DiaryDay: Decodable, Equatable, Sendable {
    public struct MealOfDay: Decodable, Equatable, Identifiable, Sendable {
        public let meal: Meal
        public let entries: [DiaryEntry]
        public let totals: NutrientTotals

        public var id: Meal { meal }
    }

    public let date: CalendarDate
    public let goal: DailyFoodGoals
    public let totals: NutrientTotals
    /// Goal minus total, below zero when over. Nil where either is not known.
    public let remaining: Nutrients
    /// Always all four, empty or not.
    public let meals: [MealOfDay]
}

/// One thing to log: a food with an amount, or a quick add with the numbers
/// themselves. The server works out the numbers of a food.
///
/// The client id is made once, when the user taps. Every retry sends this same
/// value, so a lost answer never adds the food twice.
public struct NewDiaryEntry: Codable, Equatable, Sendable {
    public let clientId: String
    public let date: CalendarDate
    public let meal: Meal
    public let foodRef: String?
    public let quantity: Decimal?
    public let unit: FoodUnit?
    public let unitLabel: String?
    public let name: String?
    public let nutrients: Nutrients?
    public let estimated: Bool

    public init(
        foodRef: String, amount: FoodQuantity, date: CalendarDate, meal: Meal, estimated: Bool = false, clientId: UUID = UUID()
    ) {
        self.clientId = ClientId.text(clientId)
        self.date = date
        self.meal = meal
        self.foodRef = foodRef
        self.quantity = amount.quantity
        self.unit = amount.unit
        self.unitLabel = amount.unitLabel
        self.name = nil
        self.nutrients = nil
        self.estimated = estimated
    }

    /// A quick add. With no name the server calls it "Quick add".
    public init(
        name: String?, nutrients: Nutrients, date: CalendarDate, meal: Meal, estimated: Bool = false, clientId: UUID = UUID()
    ) {
        self.clientId = ClientId.text(clientId)
        self.date = date
        self.meal = meal
        self.foodRef = nil
        self.quantity = nil
        self.unit = nil
        self.unitLabel = nil
        self.name = name
        self.nutrients = nutrients
        self.estimated = estimated
    }
}

/// The body of `PUT /diary/entries/{id}`: the whole entry as it should be. Which
/// food it is never changes.
public struct DiaryEntryChange: Encodable, Equatable, Sendable {
    public let date: CalendarDate
    public let meal: Meal
    public let quantity: Decimal?
    public let unit: FoodUnit?
    public let unitLabel: String?
    public let name: String?
    public let nutrients: Nutrients?

    public init(amount: FoodQuantity, date: CalendarDate, meal: Meal) {
        self.date = date
        self.meal = meal
        self.quantity = amount.quantity
        self.unit = amount.unit
        self.unitLabel = amount.unitLabel
        self.name = nil
        self.nutrients = nil
    }

    /// For a quick add, which has numbers and no amount.
    public init(name: String?, nutrients: Nutrients, date: CalendarDate, meal: Meal) {
        self.date = date
        self.meal = meal
        self.quantity = nil
        self.unit = nil
        self.unitLabel = nil
        self.name = name
        self.nutrients = nutrients
    }
}

/// The body of `POST /diary/copy`. One client id stands for the whole copy.
public struct DiaryCopy: Codable, Equatable, Sendable {
    public let clientId: String
    public let fromDate: CalendarDate
    public let fromMeal: Meal?
    public let toDate: CalendarDate
    public let toMeal: Meal?

    /// A whole day, each food into the meal it was in.
    public init(day fromDate: CalendarDate, to toDate: CalendarDate, clientId: UUID = UUID()) {
        self.clientId = ClientId.text(clientId)
        self.fromDate = fromDate
        self.fromMeal = nil
        self.toDate = toDate
        self.toMeal = nil
    }

    /// One meal, into the same or another one.
    public init(
        _ fromMeal: Meal, on fromDate: CalendarDate, to toMeal: Meal, on toDate: CalendarDate, clientId: UUID = UUID()
    ) {
        self.clientId = ClientId.text(clientId)
        self.fromDate = fromDate
        self.fromMeal = fromMeal
        self.toDate = toDate
        self.toMeal = toMeal
    }
}

/// A food to offer before anything is typed, with the amount it was last logged in.
public struct FoodSuggestion: Decodable, Equatable, Identifiable, Sendable {
    public let ref: String
    public let name: String
    public let brand: String?
    /// These four are nil when the food was never logged, or its measure is gone.
    public let quantity: Decimal?
    public let unit: FoodUnit?
    public let unitLabel: String?
    public let kcal: Decimal?

    public var id: String { ref }

    /// The licence of Open Food Facts asks for its name beside the food.
    public var needsOpenFoodFactsCredit: Bool { ref.hasPrefix("off:") }

    /// What one tap on the plus adds. Nil means the user picks an amount first.
    public var amount: FoodQuantity? {
        guard let quantity, let unit else { return nil }
        return FoodQuantity(quantity: quantity, unit: unit, unitLabel: unitLabel)
    }
}

/// Mirrors the answer of `GET /diary/suggestions`, up to 20 of each.
public struct FoodSuggestions: Decodable, Equatable, Sendable {
    public let usual: [FoodSuggestion]
    public let recent: [FoodSuggestion]
    public let favorites: [FoodSuggestion]
}

/// Mirrors the answer of `GET /diary/summary`: one row per day of the range, and
/// the average over the days that have something logged.
public struct FoodSummaryOfDays: Decodable, Equatable, Sendable {
    public struct Day: Decodable, Equatable, Identifiable, Sendable {
        public let date: CalendarDate
        /// Nil on a day with nothing logged, which is not a day with zero.
        public let kcal: Decimal?
        public let proteinG: Decimal?
        public let carbsG: Decimal?
        public let fatG: Decimal?
        public let goalKcal: Int?

        public var id: CalendarDate { date }
    }

    public let days: [Day]
    public let averages: Nutrients
    public let daysLogged: Int
}

/// Mirrors the answer of `/targets`: what the days aim for now, and what the
/// server suggests. The three are nil together when there is no body weight or
/// calorie goal to work them out from.
public struct FoodTargets: Decodable, Equatable, Sendable {
    /// Daily grams.
    public struct Macros: Decodable, Equatable, Sendable {
        public let proteinG: Int?
        public let carbsG: Int?
        public let fatG: Int?
    }

    public let proteinG: Int?
    public let carbsG: Int?
    public let fatG: Int?
    public let suggested: Macros
    /// True when the user typed them.
    public let custom: Bool
}

/// The body of `PUT /targets`. All three are needed.
public struct NewFoodTargets: Codable, Equatable, Sendable {
    public static let grams = 0...2000

    public let proteinG: Int
    public let carbsG: Int
    public let fatG: Int

    public init(proteinG: Int, carbsG: Int, fatG: Int) {
        self.proteinG = proteinG
        self.carbsG = carbsG
        self.fatG = fatG
    }
}
