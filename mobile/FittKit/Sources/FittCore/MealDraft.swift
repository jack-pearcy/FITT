import Foundation

/// The form for one thing to log: a food with an amount, or a quick add. It is
/// Codable so that an unsaved form can be kept on the device, with the client id
/// it will be sent with.
public struct MealDraft: Codable, Equatable, Sendable {
    public enum Content: Codable, Equatable, Sendable {
        case food(Amount)
        case quickAdd(QuickAdd)
    }

    /// An amount as typed. `unit` is the chosen unit, as an amount of one.
    public struct Amount: Codable, Equatable, Sendable {
        public let food: Food
        public var quantity: String
        public private(set) var unit: FoodQuantity
        /// The size behind a number that came from another unit, and the number it
        /// was rounded to. Without it, going through the units and back turns 100 g
        /// into 99.989 g.
        private var exact: Exact?

        private struct Exact: Codable, Equatable {
            let size: Decimal
            let quantity: String
        }

        public init(food: Food, amount: FoodQuantity) {
            self.food = food
            quantity = "\(amount.quantity)"
            unit = FoodQuantity(quantity: 1, unit: amount.unit, unitLabel: amount.unitLabel)
        }

        /// Nil while what is typed is not a number.
        public var typed: FoodQuantity? {
            DecimalInput.parse(quantity).map { FoodQuantity(quantity: $0, unit: unit.unit, unitLabel: unit.unitLabel) }
        }

        /// What the amount comes to, while it is one the server takes.
        public var nutrients: Nutrients? { typed.flatMap { try? food.nutrients(for: $0) } }

        /// Changes the unit and keeps the real amount: 237 g of rice become 1.5
        /// cups. Between two measures of the food the number stays. An amount that means nothing yet becomes one of the new unit, and
        /// one too small for it leaves the field empty.
        public mutating func choose(_ new: FoodQuantity) {
            guard new.unit != unit.unit || new.unitLabel != unit.unitLabel else { return }
            let one = FoodQuantity(quantity: 1, unit: new.unit, unitLabel: new.unitLabel)
            // From one medium to a large one: still one, and not as much as the medium one.
            if unit.unit == .measure, new.unit == .measure, typed != nil {
                exact = nil
                return unit = one
            }
            let size = exact?.quantity == quantity ? exact?.size : typed.flatMap(food.exactAmount)
            if let size, let step = food.exactAmount(of: one) {
                let converted = (size / step).rounded(scale: 3)
                quantity = converted > 0 ? "\(converted)" : ""
                exact = Exact(size: size, quantity: quantity)
            } else {
                quantity = "1"
                exact = nil
            }
            unit = one
        }
    }

    /// Calories without a food, and the macros if they are known. All as typed.
    public struct QuickAdd: Codable, Equatable, Sendable {
        public var name = ""
        public var kcal = ""
        public var proteinG = ""
        public var carbsG = ""
        public var fatG = ""
        /// What the form has no field for, such as the fiber of an entry that is
        /// being changed. It is sent back as it was.
        public var rest = Nutrients()

        public init() {}

        /// The numbers of an entry, as form text.
        init(name: String, nutrients: Nutrients) {
            self.name = name
            func text(_ value: Decimal?) -> String { value.map { "\($0)" } ?? "" }
            kcal = text(nutrients.kcal)
            proteinG = text(nutrients.proteinG)
            carbsG = text(nutrients.carbsG)
            fatG = text(nutrients.fatG)
            rest = nutrients
        }
    }

    public let clientId: UUID
    public var date: CalendarDate
    public var meal: Meal
    public var content: Content
    /// What was sent and got no answer. The server may have it, and then answers
    /// with that again whatever is sent under this client id.
    public var unanswered: NewDiaryEntry?

    public init(_ content: Content, meal: Meal, date: CalendarDate, clientId: UUID = UUID()) {
        self.content = content
        self.meal = meal
        self.date = date
        self.clientId = clientId
    }

    /// The food this is for. Nil for a quick add.
    public var foodRef: String? { if case .food(let amount) = content { amount.food.ref } else { nil } }

    /// This form as the next try of something that was sent without an answer.
    public func going(on sent: NewDiaryEntry) -> MealDraft {
        var draft = MealDraft(content, meal: meal, date: date, clientId: UUID(uuidString: sent.clientId) ?? clientId)
        draft.unanswered = sent
        return draft
    }

    /// The request, or which fields are wrong under the server's names.
    public func entry() throws(ValidationFailure) -> NewDiaryEntry {
        switch content {
        case .food(let amount):
            guard let typed = amount.typed else {
                throw ValidationFailure(fields: ["quantity": "Enter a number"])
            }
            _ = try amount.food.nutrients(for: typed)
            return NewDiaryEntry(foodRef: amount.food.ref, amount: typed, date: date, meal: meal, clientId: clientId)
        case .quickAdd(let typed):
            return try quickAdd(typed)
        }
    }

    private func quickAdd(_ typed: QuickAdd) throws(ValidationFailure) -> NewDiaryEntry {
        var problems: [String: String] = [:]
        func number(_ text: String, _ nutrient: Nutrient, max: Decimal) -> Decimal? {
            guard !text.allSatisfy(\.isWhitespace) else { return nil }
            guard let value = DecimalInput.parse(text), value <= max, value.rounded(scale: 3) == value else {
                problems["nutrients.\(nutrient.rawValue)"] =
                    "\(nutrient.name) must be a number from 0 to \(max), with at most 3 decimal places"
                return nil
            }
            return value
        }
        let name = typed.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.utf16.count > OwnFoodDraft.maxNameLength {
            problems["name"] = "Name must be \(OwnFoodDraft.maxNameLength) characters or fewer"
        }
        let largest = Decimal(string: "999999.999")!
        let nutrients = Nutrients(
            kcal: number(typed.kcal, .kcal, max: 20_000), proteinG: number(typed.proteinG, .proteinG, max: largest),
            carbsG: number(typed.carbsG, .carbsG, max: largest), fatG: number(typed.fatG, .fatG, max: largest),
            fiberG: typed.rest.fiberG, sugarG: typed.rest.sugarG, saturatedFatG: typed.rest.saturatedFatG,
            sodiumMg: typed.rest.sodiumMg)
        if nutrients.kcal == nil, problems["nutrients.kcal"] == nil {
            problems["nutrients.kcal"] = "Calories are required"
        }
        guard problems.isEmpty else { throw ValidationFailure(fields: problems) }
        return NewDiaryEntry(name: name.isEmpty ? nil : name, nutrients: nutrients, date: date, meal: meal, clientId: clientId)
    }
}

extension DiaryEntryChange {
    /// The same content as an entry that is stored already.
    public init(_ entry: NewDiaryEntry) {
        if let nutrients = entry.nutrients {
            self.init(name: entry.name, nutrients: nutrients, date: entry.date, meal: entry.meal)
        } else {
            self.init(
                amount: FoodQuantity(quantity: entry.quantity ?? 0, unit: entry.unit ?? .g, unitLabel: entry.unitLabel),
                date: entry.date, meal: entry.meal)
        }
    }
}

extension DiaryDay {
    /// The day with entries the server has just stored, each in its meal. One that
    /// is there already is replaced, and one that is now on another day is taken out.
    public func with(_ stored: [DiaryEntry]) -> DiaryDay {
        let ids = Set(stored.map(\.id))
        let own = stored.filter { $0.date == date }
        return rebuilt { meal in
            var entries = meal.entries
            for entry in own where entry.meal == meal.meal {
                if let index = entries.firstIndex(where: { $0.id == entry.id }) {
                    entries[index] = entry
                } else {
                    entries.append(entry)
                }
            }
            return entries.filter { entry in !ids.contains(entry.id) || own.contains { $0.id == entry.id && $0.meal == meal.meal } }
        }
    }
}
