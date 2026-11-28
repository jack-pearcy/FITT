import Foundation

/// Reads a number typed into a form. Unlike `Decimal(string:)`, which accepts
/// "12abc" as 12, this rejects anything that is not a plain non-negative number.
public enum DecimalInput {
    public static func parse(_ text: String) -> Decimal? {
        // A comma is the decimal separator on many keyboards.
        let trimmed = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        let parts = trimmed.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...2).contains(parts.count),
              parts.allSatisfy({ $0.allSatisfy(\.isASCII) && $0.allSatisfy(\.isNumber) }),
              parts.contains(where: { !$0.isEmpty })
        else { return nil }
        return Decimal(string: trimmed, locale: Locale(identifier: "en_US_POSIX"))
    }
}

/// Imperial input to the metric values the API stores. Results are rounded to two
/// decimal places, the scale of the server's decimal(5,2) columns.
public enum UnitConversion {
    private static let centimetersPerInch = Decimal(string: "2.54")!
    private static let kilogramsPerPound = Decimal(string: "0.45359237")!

    public static func centimeters(feet: Int, inches: Decimal) -> Decimal {
        ((Decimal(feet) * 12 + inches) * centimetersPerInch).rounded(scale: 2)
    }

    public static func kilograms(pounds: Decimal) -> Decimal {
        (pounds * kilogramsPerPound).rounded(scale: 2)
    }

    /// For showing a stored height to an imperial user. The inches are rounded
    /// to one decimal place before the feet are taken out, so they stay below twelve.
    public static func feetAndInches(centimeters: Decimal) -> (feet: Int, inches: Decimal) {
        let total = (centimeters / centimetersPerInch).rounded(scale: 1)
        var dozens = total / 12
        var whole = Decimal()
        NSDecimalRound(&whole, &dozens, 0, .down)
        return (NSDecimalNumber(decimal: whole).intValue, total - whole * 12)
    }

    /// For showing a stored weight to an imperial user. One decimal place is enough
    /// that a whole number of pounds typed earlier comes back as the same number.
    public static func pounds(kilograms: Decimal, scale: Int = 1) -> Decimal {
        (kilograms / kilogramsPerPound).rounded(scale: scale)
    }
}

/// Weights cross the API in kilograms. These turn a stored weight into what the
/// user sees, and a typed weight into what is stored.
extension UnitsPreference {
    /// "kg" or "lb".
    public var weightLabel: String {
        switch self {
        case .metric: "kg"
        case .imperial: "lb"
        }
    }

    /// A stored weight in the unit the user works in. Pounds are shown to one
    /// decimal place.
    public func shown(kilograms: Decimal) -> Decimal {
        switch self {
        case .metric: kilograms
        case .imperial: UnitConversion.pounds(kilograms: kilograms)
        }
    }

    /// Any stored weight for display, a lift or a body weight, to one decimal
    /// place with its unit: "180.4 lb".
    public func weightText(kilograms: Decimal) -> String {
        "\(shown(kilograms: kilograms).rounded(scale: 1).formatted()) \(weightLabel)"
    }

    /// A body weight for display, to one decimal place with its unit: "180.4 lb".
    public func bodyWeightText(kilograms: Decimal) -> String {
        weightText(kilograms: kilograms)
    }

    /// A stored height for display: "180 cm" or "5 ft 11 in".
    public func heightText(centimeters: Decimal) -> String {
        switch self {
        case .metric:
            return "\(centimeters.formatted()) cm"
        case .imperial:
            let parts = UnitConversion.feetAndInches(centimeters: centimeters)
            return "\(parts.feet) ft \(parts.inches.formatted()) in"
        }
    }

    /// A typed weight in kilograms. Pounds become kilograms to two decimal
    /// places, which is fine enough that a weight typed to a tenth of a pound
    /// comes back as the same number.
    public func kilograms(typed: Decimal) -> Decimal {
        switch self {
        case .metric: typed
        case .imperial: UnitConversion.kilograms(pounds: typed)
        }
    }
}

extension Decimal {
    /// Rounds half away from zero to `scale` decimal places.
    func rounded(scale: Int) -> Decimal {
        var input = self
        var output = Decimal()
        NSDecimalRound(&output, &input, scale, .plain)
        return output
    }
}

/// A form that failed its checks on the device. The keys are the request field
/// names, the same keys the server uses in a 400 field map.
public struct ValidationFailure: Error, Equatable, Sendable {
    public let fields: [String: String]

    public init(fields: [String: String]) {
        self.fields = fields
    }
}
