import Foundation

/// The marks of a ruler that is scrolled to set a number. A mark is a whole
/// number of steps, so its value is worked out fresh each time and never drifts.
public struct RulerScale: Equatable, Sendable {
    /// What one mark is worth.
    public let step: Decimal
    /// Every how many marks one is long and carries its number.
    public let named: Int
    /// The marks inside the range, from the first to the last.
    public let marks: ClosedRange<Int>

    /// The marks are the whole steps inside `range`.
    public init(range: ClosedRange<Decimal>, step: Decimal, named: Int) {
        precondition(step > 0 && named > 0)
        self.step = step
        self.named = named
        let first = Self.whole(range.lowerBound / step, rounding: .up)
        marks = first...max(first, Self.whole(range.upperBound / step, rounding: .down))
    }

    /// The weight on the bar, in the steps of real plates. A number stands at
    /// every 10 kg or 25 lb.
    public static func lifting(units: UnitsPreference) -> RulerScale {
        RulerScale(range: SetDraft.weight, step: PlateStep(units: units).size, named: units == .metric ? 4 : 5)
    }

    /// Body weight in tenths, as a scale shows it, with a number at every one.
    public static func bodyWeight(units: UnitsPreference) -> RulerScale {
        let limits = BodyWeightDraft.weight
        let range = switch units {
        case .metric: limits
        // The server's limits in pounds, rounded inward to tenths: 0.3 to 1543.
        case .imperial: Decimal(3) / 10...Decimal(1543)
        }
        return RulerScale(range: range, step: Decimal(1) / 10, named: 10)
    }

    public func value(at mark: Int) -> Decimal { Decimal(mark) * step }

    /// The value as form text: "82.5", "80", never "1,000".
    public func text(at mark: Int) -> String { PlateStep.plain(value(at: mark)) }

    /// The mark closest to a value, which can lie between two or off the ruler.
    public func mark(nearest value: Decimal) -> Int {
        // Held inside the range first: a typed number can be too big for an Int.
        let held = min(max(value, self.value(at: marks.lowerBound)), self.value(at: marks.upperBound))
        return Self.whole(held / step, rounding: .plain)
    }

    /// The mark a ruler stands at for a form text. `resting` counts while the
    /// text holds no number.
    public func mark(for text: String, resting: Decimal) -> Int {
        mark(nearest: DecimalInput.parse(text) ?? resting)
    }

    /// The text to write when a finger brings a mark to the needle. Nil when the
    /// text already stands there, so a typed 137 is not rounded to 137.5.
    public func text(arriving mark: Int, over text: String, resting: Decimal) -> String? {
        mark == self.mark(for: text, resting: resting) ? nil : self.text(at: mark)
    }

    public func isNamed(_ mark: Int) -> Bool { mark.isMultiple(of: named) }

    private static func whole(_ value: Decimal, rounding mode: NSDecimalNumber.RoundingMode) -> Int {
        var value = value
        var whole = Decimal()
        NSDecimalRound(&whole, &value, 0, mode)
        return NSDecimalNumber(decimal: whole).intValue
    }
}
