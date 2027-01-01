import Foundation

/// The form for a food as it stands on the label. `food()` turns it into a request
/// or says which fields are wrong, under the server's names. It is Codable so that
/// an unsaved form can be kept on the device, with the client id it will be sent with.
public struct OwnFoodDraft: Codable, Equatable, Sendable {
    public static let maxNameLength = 200
    public static let maxBrandLength = 120
    public static let maxLabelLength = 100
    public static let servingAmount: ClosedRange<Decimal> = Decimal(string: "0.1")!...100_000

    public let clientId: UUID
    public var name = ""
    public var brand = ""
    /// From a scanned barcode, never typed in this form.
    public let gtin: String?
    public var servingLabel = ""
    /// What one serving weighs, as typed. Empty when the label does not say.
    public var servingAmount = ""
    /// `g` or `ml`.
    public var servingUnit = FoodUnit.g
    /// As typed, by API name.
    private var numbers: [String: String] = [:]

    public init(gtin: String? = nil, clientId: UUID = UUID()) {
        self.gtin = gtin
        self.clientId = clientId
    }

    /// A saved food, for the edit form.
    public init(food: OwnFood) {
        self.init(gtin: food.gtin)
        name = food.name
        brand = food.brand ?? ""
        servingLabel = food.servingLabel ?? ""
        servingAmount = food.servingAmount.map { "\($0)" } ?? ""
        servingUnit = food.servingUnit ?? .g
        for nutrient in Nutrient.allCases {
            self[nutrient] = food.nutrients[nutrient].map { "\($0)" } ?? ""
        }
    }

    /// What is typed for one of the eight numbers.
    public subscript(_ nutrient: Nutrient) -> String {
        get { numbers[nutrient.rawValue] ?? "" }
        set { numbers[nutrient.rawValue] = newValue }
    }

    public func food() throws(ValidationFailure) -> NewOwnFood {
        var problems: [String: String] = [:]

        func text(_ value: String, _ field: String, _ title: String, max: Int) -> String? {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            // The server counts as Java does, in UTF-16.
            if trimmed.utf16.count > max {
                problems[field] = "\(title) must be \(max) characters or fewer"
            }
            return trimmed.isEmpty ? nil : trimmed
        }
        func number(_ value: String, _ field: String, _ title: String, in range: ClosedRange<Decimal>) -> Decimal? {
            guard !value.allSatisfy(\.isWhitespace) else { return nil }
            guard let parsed = DecimalInput.parse(value), range.contains(parsed), parsed.rounded(scale: 3) == parsed else {
                problems[field] = "\(title) must be a number from \(range.lowerBound) to \(range.upperBound), with at most 3 decimal places"
                return nil
            }
            return parsed
        }
        func nutrient(_ nutrient: Nutrient) -> Decimal? {
            number(self[nutrient], "nutrients.\(nutrient.rawValue)", nutrient.name,
                   in: 0...(nutrient == .kcal ? 20_000 : Decimal(string: "999999.999")!))
        }

        let name = text(name, "name", "Name", max: Self.maxNameLength)
        if name == nil {
            problems["name"] = "Name is required"
        }
        let brand = text(brand, "brand", "Brand", max: Self.maxBrandLength)
        let label = text(servingLabel, "servingLabel", "Serving", max: Self.maxLabelLength)
        let amount = number(servingAmount, "servingAmount", "Weight of a serving", in: Self.servingAmount)
        let nutrients = Nutrients(
            kcal: nutrient(.kcal), proteinG: nutrient(.proteinG), carbsG: nutrient(.carbsG), fatG: nutrient(.fatG),
            fiberG: nutrient(.fiberG), sugarG: nutrient(.sugarG), saturatedFatG: nutrient(.saturatedFatG),
            sodiumMg: nutrient(.sodiumMg))
        if nutrients.kcal == nil, problems["nutrients.kcal"] == nil {
            problems["nutrients.kcal"] = "Calories are required"
        }

        guard problems.isEmpty, let name else { throw ValidationFailure(fields: problems) }
        return NewOwnFood(
            name: name, brand: brand, gtin: gtin, servingLabel: label, servingAmount: amount,
            servingUnit: amount == nil ? nil : servingUnit, nutrients: nutrients, clientId: clientId)
    }
}
