import Foundation

/// The form for the daily targets, in grams. `targets()` turns it into a request or
/// says which fields are wrong, under the server's names.
public struct FoodTargetsDraft: Equatable, Sendable {
    /// As typed.
    public var proteinG = ""
    public var carbsG = ""
    public var fatG = ""

    /// The targets that hold now, whoever set them. Empty when there are none.
    public init(_ targets: FoodTargets) {
        proteinG = targets.proteinG.map(String.init) ?? ""
        carbsG = targets.carbsG.map(String.init) ?? ""
        fatG = targets.fatG.map(String.init) ?? ""
    }

    public func targets() throws(ValidationFailure) -> NewFoodTargets {
        var problems: [String: String] = [:]
        func grams(_ text: String, _ nutrient: Nutrient) -> Int {
            if let grams = Self.grams(text) { return grams }
            let range = NewFoodTargets.grams
            problems[nutrient.rawValue] = "\(nutrient.name) must be a whole number from \(range.lowerBound) to \(range.upperBound)"
            return 0
        }
        let targets = NewFoodTargets(
            proteinG: grams(proteinG, .proteinG), carbsG: grams(carbsG, .carbsG), fatG: grams(fatG, .fatG))
        guard problems.isEmpty else { throw ValidationFailure(fields: problems) }
        return targets
    }

    /// "Together 2,536 calories. Your goal is 2,400." Food labels count calories the
    /// same way: 4 for a gram of protein or carbs and 9 for one of fat. Nil until
    /// all three are numbers.
    public func sumText(goal: Int?) -> String? {
        guard let targets = try? targets() else { return nil }
        let together = "Together \((targets.proteinG * 4 + targets.carbsG * 4 + targets.fatG * 9).formatted()) calories."
        return goal.map { "\(together) Your goal is \($0.formatted())." } ?? together
    }

    private static func grams(_ text: String) -> Int? {
        guard let value = DecimalInput.parse(text), value.rounded(scale: 0) == value else { return nil }
        let grams = NSDecimalNumber(decimal: value).intValue
        return NewFoodTargets.grams.contains(grams) && Decimal(grams) == value ? grams : nil
    }
}

extension FoodTargets {
    /// "Protein 136 g, carbs 284 g, fat 80 g". Nil without a calorie goal and a body
    /// weight, which the suggestion is worked out from.
    public var suggestionText: String? {
        guard let protein = suggested.proteinG, let carbs = suggested.carbsG, let fat = suggested.fatG else { return nil }
        return "Protein \(protein.formatted()) g, carbs \(carbs.formatted()) g, fat \(fat.formatted()) g"
    }
}
