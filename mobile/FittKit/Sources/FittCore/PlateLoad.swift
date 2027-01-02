import Foundation

/// The plates for a weight: what to slide on each side of the bar. It works on
/// the number the user sees, so a pound user loads pound plates.
public struct PlateLoad: Equatable, Sendable {
    public let units: UnitsPreference
    /// What the empty bar weighs: 20 kg or 45 lb.
    public let bar: Decimal
    /// The plates of one side from the collar out, heaviest first.
    public let plates: [Decimal]
    /// What these plates leave of the weight, both sides together. Above zero
    /// for a weight no pair of plates makes, such as 81 kg.
    public let missing: Decimal
    /// True when the weight is less than the bar alone.
    public let isLighterThanBar: Bool

    public init(weight: Decimal, units: UnitsPreference) {
        self.units = units
        bar = units == .metric ? 20 : 45
        let sizes: [Decimal] = switch units {
        case .metric: [25, 20, 15, 10, 5, Decimal(25) / 10, Decimal(125) / 100]
        case .imperial: [45, 35, 25, 10, 5, Decimal(25) / 10]
        }
        isLighterThanBar = weight < bar
        // Held to what the form accepts, so a long typed number is not a long list.
        var left = max(0, min(weight, SetDraft.weight.upperBound) - bar) / 2
        var plates: [Decimal] = []
        for size in sizes {
            while left >= size {
                plates.append(size)
                left -= size
            }
        }
        self.plates = plates
        missing = left * 2
    }

    /// The weight of the plates on one side.
    public var perSide: Decimal { plates.reduce(0, +) }

    /// Equal plates counted together, heaviest first.
    public var groups: [(size: Decimal, count: Int)] {
        plates.reduce(into: []) { groups, size in
            if groups.last?.size == size {
                groups[groups.count - 1].count += 1
            } else {
                groups.append((size, 1))
            }
        }
    }
}

public extension Exercise {
    /// Whether the exercise is done with a straight bar that takes plates, as far
    /// as its name tells: the server keeps no equipment. Only sure ones count,
    /// because plates for the wrong bar are worse than none. A skull crusher is
    /// often done with a curl bar, so it is left out.
    var usesBarbell: Bool {
        let name = name.lowercased()
        if Self.barbellNames.contains(name) { return true }
        let words = Set(name.split { !$0.isLetter }.map(String.init))
        return words.contains("barbell") && words.isDisjoint(with: Self.otherBars)
    }

    /// Words of a name that say the bar is not a straight one of the usual weight,
    /// or is loaded on one end only.
    private static let otherBars: Set<String> = [
        "ez", "hex", "trap", "landmine", "smith", "safety", "cambered", "swiss", "football", "axle",
    ]

    private static let barbellNames: Set<String> = [
        "back squat", "front squat", "deadlift", "romanian deadlift", "close grip bench press",
    ]
}
