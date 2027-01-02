import Foundation

extension RulerScale {
    /// The marks for an amount of food. A number stands at every 50 g, and at every
    /// whole cup or serving. An amount past the last mark can still be typed.
    public static func food(_ unit: FoodUnit) -> RulerScale {
        let (step, last, named): (Decimal, Decimal, Int) = switch unit {
        case .g, .ml: (5, 5000, 10)
        case .oz, .flOz, .tbsp, .tsp: (Decimal(5) / 10, 200, 2)
        default: (Decimal(25) / 100, 100, 4)
        }
        return RulerScale(range: step...last, step: step, named: named)
    }

    /// The next mark above or below an amount of food as form text: 137 g goes to
    /// 140 or 135. Never below the first mark, and above the last one it goes on.
    public func foodStepped(_ text: String, up goingUp: Bool) -> String {
        let value = DecimalInput.parse(text) ?? 0
        let nearest = (value / step).rounded(scale: 0)
        let next = if goingUp {
            nearest * step > value ? nearest : nearest + 1
        } else {
            nearest * step < value ? nearest : nearest - 1
        }
        return "\(min(max(next, 1) * step, Food.maxQuantity))"
    }
}

extension Food {
    /// What the Amount screen opens with: the amount it was asked for when the food
    /// still has that unit, and else its first measure, or the amount on its label.
    public func start(from asked: FoodQuantity?) -> FoodQuantity {
        if let asked, (try? basisAmount(of: asked)) != nil { return plain(asked) }
        if let measure = measures.first {
            return plain(FoodQuantity(quantity: 1, unit: .measure, unitLabel: measure.label))
        }
        return switch basis {
        case .grams: FoodQuantity(quantity: 100, unit: .g)
        case .milliliters: FoodQuantity(quantity: 100, unit: .ml)
        case .serving: FoodQuantity(quantity: 1, unit: .serving)
        }
    }
}

extension FoodQuantity {
    /// The unit by itself, for a button: "cup", "g", or a measure by its label.
    public var unitName: String { unit == .measure ? unitLabel ?? "" : unit.name() }
}

extension MealDraft.Amount {
    /// The unit as it stands after the number: "cups", or "× 1 slice".
    public var unitText: String {
        unit.unit == .measure ? "× \(unit.unitName)" : unit.unit.name(for: typed?.quantity ?? 1)
    }

    /// "1.5 cups is 237 g". Nil where the unit says it itself, and while the amount
    /// is not one the server takes.
    public var sizeText: String? {
        guard let typed, let text = typed.text, let size = try? food.basisAmount(of: typed) else { return nil }
        let basis: FoodUnit
        switch food.basis {
        case .grams: basis = .g
        case .milliliters: basis = .ml
        case .serving: return nil
        }
        guard typed.unit != basis else { return nil }
        return "\(text) is \(size.rounded(scale: 1).formatted()) \(basis.name())"
    }
}

extension MealDraft {
    /// An entry that is on the day already, for the edit form. `food` is the food as
    /// it is now. Without one the entry stands in for it, and also when the food has lost
    /// the measure the entry is in. Nil when it has no amount and no numbers of its
    /// own either.
    public init?(changing entry: DiaryEntry, food: Food?) {
        let content: Content
        if entry.isQuickAdd {
            content = .quickAdd(QuickAdd(name: entry.name, nutrients: entry.nutrients))
        } else {
            let same = food.flatMap { (try? $0.basisAmount(of: entry.amount)) == nil ? nil : $0 }
            guard let food = same ?? entry.storedFood ?? food else { return nil }
            content = .food(Amount(food: food, amount: entry.amount))
        }
        self.init(content, meal: entry.meal, date: entry.date, clientId: UUID(uuidString: entry.clientId) ?? UUID())
    }
}

extension DiaryDay {
    /// "Leaves 776 calories", or "86 calories over", with `kcal` added to this day.
    /// Nil without a calorie goal.
    public func leavesText(adding kcal: Decimal) -> String? {
        guard let left = remaining.kcal else { return nil }
        let rest = (left - kcal).rounded(scale: 0)
        let number = "\(Nutrient.kcal.text(abs(rest))) \(abs(rest) == 1 ? "calorie" : "calories")"
        return rest < 0 ? "\(number) over" : "Leaves \(number)"
    }
}
