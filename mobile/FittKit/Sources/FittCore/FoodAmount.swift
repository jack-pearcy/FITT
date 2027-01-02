import Foundation

/// The same math as the server's `AmountConverter`, so the Amount screen can show
/// the numbers while the user types. It is a preview only: what is stored, and
/// shown afterwards, is what the server worked out.
///
/// Weight and volume only meet through a measure of the food itself: when one cup
/// is 33 g, a tablespoon is a sixteenth of that. Nothing is treated as water.
extension Food {
    static let maxQuantity: Decimal = 99_999
    private static let maxBasisAmount: Decimal = 100_000
    private static let maxEntryKcal: Decimal = 20_000
    private static let maxStored = Decimal(string: "999999.999")!

    /// The amount in grams, milliliters or servings. A failure uses the server's
    /// keys, and its messages with the units written out.
    public func basisAmount(of amount: FoodQuantity) throws(ValidationFailure) -> Decimal {
        guard amount.quantity > 0, amount.quantity <= Self.maxQuantity else {
            throw ValidationFailure(fields: ["quantity": "Quantity must be above 0 and at most 99999"])
        }
        guard amount.quantity.rounded(scale: 3) == amount.quantity else {
            throw ValidationFailure(fields: ["quantity": "Quantity can have at most 3 decimal places"])
        }
        let exact = try one(amount.unit, label: amount.unitLabel, times: amount.quantity)
        let rounded = exact.rounded(scale: 3)
        let smallest = Decimal(string: basis == .serving ? "0.01" : "0.1")!
        guard rounded >= smallest else {
            throw ValidationFailure(fields: ["quantity": "That amount is too small"])
        }
        guard rounded <= Self.maxBasisAmount else {
            throw ValidationFailure(fields: ["quantity": "That amount is too large"])
        }
        return rounded
    }

    /// The eight numbers for an amount.
    public func nutrients(for amount: FoodQuantity) throws(ValidationFailure) -> Nutrients {
        let size = try basisAmount(of: amount)
        let factor = basis == .serving ? size : size / 100
        // Ten places first: a number that went through a division sits just below its half.
        let result = nutrients.map { ($0 * factor).rounded(scale: 10).rounded(scale: 3) }
        if let kcal = result.kcal, kcal > Self.maxEntryKcal {
            throw ValidationFailure(fields: ["quantity": "One entry can have at most 20000 kcal"])
        }
        if Nutrient.allCases.contains(where: { (result[$0] ?? 0) > Self.maxStored }) {
            throw ValidationFailure(fields: ["quantity": "That amount is too large for one entry"])
        }
        return result
    }

    /// The same amount before it is rounded, for going from one unit to another. Nil
    /// for one the server does not take.
    func exactAmount(of amount: FoodQuantity) -> Decimal? {
        guard (try? basisAmount(of: amount)) != nil else { return nil }
        return try? one(amount.unit, label: amount.unitLabel, times: amount.quantity)
    }

    private func one(_ unit: FoodUnit, label: String?, times quantity: Decimal) throws(ValidationFailure) -> Decimal {
        if unit == .measure {
            guard let measure = measures.first(where: { $0.label == label }) else {
                throw ValidationFailure(fields: ["unitLabel": "This food does not have that measure"])
            }
            return (quantity * measure.basisAmount).rounded(scale: 10)
        }
        if let size = unit.size, unit.basis == basis { return quantity * size }
        guard let size = unit.size, let bridge = bridge(to: unit),
              let bridgeSize = bridge.unit.size, let bridgeQuantity = bridge.unitQuantity, bridgeQuantity > 0
        else {
            throw ValidationFailure(fields: ["unit": "This food cannot be entered in \(unit.name())"])
        }
        // Divided last, so that a third of a cup does not lose anything on the way.
        return (quantity * size * bridge.basisAmount / (bridgeSize * bridgeQuantity)).rounded(scale: 10)
    }

    /// The measure that ties a unit to the basis of the food. One in the same unit
    /// comes first: a weighed cup is better than a cup worked out from a spoon.
    private func bridge(to unit: FoodUnit) -> FoodMeasure? {
        measures.first { $0.unit == unit } ?? measures.first { $0.unit.basis != nil && $0.unit.basis == unit.basis }
    }

    /// True for a measure that says no more than a unit does: "1 cup" of a solid,
    /// where the cup is worked out through this very measure. "1 oz" of a solid is
    /// not one, since a label can round it to 28 g.
    private func isPlainUnit(_ measure: FoodMeasure) -> Bool {
        measure.unitQuantity == 1 && measure.label == "1 \(measure.unit.name())" && measure.unit.basis != basis
            && units.contains(measure.unit) && measures.first { $0.unit == measure.unit } == measure
    }

    /// The same amount in the unit when its measure is a plain one: 1 × "1 cup"
    /// becomes 1 cup, which reads better once it is 1.5. For an amount to start
    /// from, such as the default of a search row.
    public func plain(_ amount: FoodQuantity) -> FoodQuantity {
        guard amount.unit == .measure, let measure = measures.first(where: { $0.label == amount.unitLabel }), isPlainUnit(measure)
        else { return amount }
        return FoodQuantity(quantity: amount.quantity, unit: measure.unit)
    }

    /// The units to offer, as amounts of one: the food's own measures first, then
    /// what the user is used to. A plain measure is left out, because its unit is
    /// there, unless the entry being changed (`current`) was logged in it.
    public func choices(for units: UnitsPreference, current: FoodQuantity? = nil) -> [FoodQuantity] {
        var seen = Set<String>()
        let own = measures.filter { measure in
            (!isPlainUnit(measure) || measure.label == current?.unitLabel) && seen.insert(measure.label).inserted
        }
        let order: [FoodUnit] = switch units {
        case .metric: [.serving, .g, .ml, .kg, .l, .tbsp, .tsp, .cup, .oz, .lb, .flOz]
        case .imperial: [.serving, .cup, .oz, .tbsp, .tsp, .flOz, .lb, .g, .ml, .kg, .l]
        }
        return own.map { FoodQuantity(quantity: 1, unit: .measure, unitLabel: $0.label) }
            + order.filter(self.units.contains).map { FoodQuantity(quantity: 1, unit: $0) }
    }
}

extension FoodUnit {
    /// What this unit counts. Nil for a measure of the food and for bare calories.
    var basis: FoodBasis? {
        switch self {
        case .g, .kg, .oz, .lb: .grams
        case .ml, .l, .tsp, .tbsp, .flOz, .cup: .milliliters
        case .serving: .serving
        case .measure, .kcal: nil
        }
    }

    /// How many grams, milliliters or servings one of this unit is.
    var size: Decimal? {
        switch self {
        case .g, .ml, .serving: 1
        case .kg, .l: 1000
        case .oz: Decimal(string: "28.349523125")!
        case .lb: Decimal(string: "453.59237")!
        case .tsp: 5
        case .tbsp: 15
        case .flOz: 30
        case .cup: 240
        case .measure, .kcal: nil
        }
    }
}
