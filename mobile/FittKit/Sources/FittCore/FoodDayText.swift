import Foundation

extension DiaryDay {
    /// The day without these entries, for the time a delete can still be undone.
    /// The numbers are worked out again from the entries that stay.
    public func without(_ ids: Set<Int64>) -> DiaryDay {
        guard meals.contains(where: { $0.entries.contains { ids.contains($0.id) } }) else { return self }
        return rebuilt { meal in meal.entries.filter { !ids.contains($0.id) } }
    }

    /// The day with other entries in its meals, and every number worked out again.
    func rebuilt(_ entries: (MealOfDay) -> [DiaryEntry]) -> DiaryDay {
        let changed = meals.map { meal in
            let entries = entries(meal)
            return MealOfDay(meal: meal.meal, entries: entries, totals: NutrientTotals(of: entries.map(\.nutrients)))
        }
        let totals = NutrientTotals(of: changed.flatMap(\.entries).map(\.nutrients))
        func rest(_ goal: Int?, _ eaten: Decimal?) -> Decimal? {
            guard let goal, let eaten else { return nil }
            return Decimal(goal) - eaten
        }
        return DiaryDay(
            date: date, goal: goal, totals: totals,
            remaining: Nutrients(
                kcal: rest(goal.kcal, totals.nutrients.kcal), proteinG: rest(goal.proteinG, totals.nutrients.proteinG),
                carbsG: rest(goal.carbsG, totals.nutrients.carbsG), fatG: rest(goal.fatG, totals.nutrients.fatG)),
            meals: changed)
    }

    /// The licence of Open Food Facts asks for its name beside its foods.
    public var needsOpenFoodFactsCredit: Bool {
        meals.contains { $0.entries.contains { $0.foodRef?.hasPrefix("off:") == true } }
    }

    /// What the calories card says. Over the goal is said in words, never judged.
    public var calories: DayCalories {
        let eaten = Nutrient.kcal.text(totals.nutrients.kcal)
        guard let goal = goal.kcal, let left = remaining.kcal else {
            return DayCalories(title: "Calories eaten", number: eaten, fraction: nil, eaten: nil, goal: nil)
        }
        let whole = left.rounded(scale: 0)
        return DayCalories(
            title: whole < 0 ? "Calories over" : "Calories left",
            number: Nutrient.kcal.text(abs(whole)),
            fraction: Self.fraction(of: totals.nutrients.kcal, goal: goal),
            eaten: "\(eaten) eaten",
            goal: "\(goal.formatted()) goal")
    }

    /// Protein, carbs and fat, in that order.
    public var macros: [DayMacro] {
        [(.proteinG, goal.proteinG), (.carbsG, goal.carbsG), (.fatG, goal.fatG)].map { nutrient, goal in
            let eaten = totals.nutrients[nutrient]
            // Whole grams: three of these share one line on the phone.
            let number = eaten.map { $0.rounded(scale: 0).formatted() } ?? "–"
            return DayMacro(
                nutrient: nutrient,
                text: goal.map { "\(number) / \($0.formatted()) g" } ?? (eaten == nil ? number : "\(number) g"),
                spoken: "\(nutrient.name), \(eaten == nil ? "not known" : number)"
                    + (goal.map { " of \($0.formatted()) grams" } ?? (eaten == nil ? "" : " grams")),
                fraction: goal.flatMap { Self.fraction(of: eaten, goal: $0) },
                missing: totals.missingText(nutrient))
        }
    }

    /// "75 g protein left", for the card on Today. Nil with no protein goal, and
    /// once the goal is reached.
    public var proteinLeftText: String? {
        guard let left = remaining.proteinG?.rounded(scale: 0), left > 0 else { return nil }
        return "\(left.formatted()) g protein left"
    }

    private static func fraction(of eaten: Decimal?, goal: Int) -> Double? {
        guard let eaten, goal > 0 else { return nil }
        return NSDecimalNumber(decimal: eaten).doubleValue / Double(goal)
    }
}

/// The calories of a day in words. `fraction`, `eaten` and `goal` are nil without a goal.
public struct DayCalories: Equatable, Sendable {
    public let title: String
    public let number: String
    /// Above 1 when over the goal.
    public let fraction: Double?
    public let eaten: String?
    public let goal: String?

    /// "Calories left: 1,084. 1,316 eaten, 2,400 goal"
    public var spoken: String {
        let detail = [eaten, goal].compactMap { $0 }.joined(separator: ", ")
        return "\(title): \(number)" + (detail.isEmpty ? "" : ". \(detail)")
    }
}

/// One of protein, carbs and fat on a day.
public struct DayMacro: Equatable, Identifiable, Sendable {
    public let nutrient: Nutrient
    /// "95 / 170 g", or "95 g" with no goal.
    public let text: String
    public let spoken: String
    public let fraction: Double?
    /// "2 of 5 foods do not say", or nil when all of them do.
    public let missing: String?

    public var id: Nutrient { nutrient }
}

extension DiaryEntry {
    /// The name cut to fit a message, since a name can be 200 characters long.
    public var shortName: String {
        name.count > 40 ? name.prefix(39).trimmingCharacters(in: .whitespaces) + "…" : name
    }

    /// The line under the name: "200 g, my recipe, estimate". Nil when there is nothing to say.
    public var detailText: String? {
        let parts = [amount.text, brand, foodRef?.hasPrefix("recipe:") == true ? "my recipe" : nil, estimated ? "estimate" : nil]
        let text = parts.compactMap { $0 }.joined(separator: ", ")
        return text.isEmpty ? nil : text
    }

    /// The whole row as one sentence for VoiceOver.
    public var spoken: String {
        [name, detailText, "\(Nutrient.kcal.text(nutrients.kcal)) calories"].compactMap { $0 }.joined(separator: ", ")
    }
}
