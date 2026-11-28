import Foundation

public enum GoalDirection: String, Codable, CaseIterable, Sendable {
    case bulk = "BULK"
    case cut = "CUT"
    case maintain = "MAINTAIN"
}

public enum CalorieGoalMode: String, Codable, CaseIterable, Sendable {
    /// The server derives the goal from maintenance calories and the direction.
    case auto = "AUTO"
    /// The user supplies the number.
    case manual = "MANUAL"
}

/// The calorie plan runs faster than the research advises (Q5). Information
/// only: the goal is saved either way.
public enum RateWarning: String, Sendable {
    case gainTooFast = "GAIN_TOO_FAST"
    case lossTooFast = "LOSS_TOO_FAST"

    public var message: String {
        switch self {
        case .gainTooFast: "Faster than advised. Research suggests gaining at most about 0.5% of body weight a week."
        case .lossTooFast: "Faster than advised. Research suggests losing at most about 1% of body weight a week."
        }
    }
}

/// The shape of both the backend `SaveGoalsRequest` and `GoalsResponse` records.
/// On a save in auto mode `calorieGoal` is left out and the server fills it in.
/// A save sends only the request fields; the rest arrive with a read.
public struct Goals: Codable, Equatable, Sendable {
    public let goalDirection: GoalDirection
    public let targetWeightKg: Decimal?
    public let timelineWeeks: Int?
    public let calorieGoalMode: CalorieGoalMode
    public let calorieGoal: Int?
    /// Sent on a save: the user's own maintenance. Leaving it out clears it.
    public let maintenanceOverrideKcal: Int?
    /// Signed daily surplus or deficit. Nil is not set; 0 means eat at maintenance.
    public let adjustmentKcal: Int?
    /// Read back: the user's own maintenance when `maintenanceIsUserSet`, else the estimate.
    public let maintenanceKcal: Int?
    public let maintenanceIsUserSet: Bool?
    /// Kilograms a week the goal implies, above zero for a gain.
    public let weeklyRateKg: Decimal?
    public let weeklyRatePercent: Decimal?
    /// Kept as text, so a warning a newer server adds does not break the read.
    public let rateWarning: String?

    public init(
        goalDirection: GoalDirection,
        targetWeightKg: Decimal? = nil,
        timelineWeeks: Int? = nil,
        calorieGoalMode: CalorieGoalMode,
        calorieGoal: Int? = nil,
        maintenanceOverrideKcal: Int? = nil,
        adjustmentKcal: Int? = nil,
        maintenanceKcal: Int? = nil,
        maintenanceIsUserSet: Bool? = nil,
        weeklyRateKg: Decimal? = nil,
        weeklyRatePercent: Decimal? = nil,
        rateWarning: String? = nil
    ) {
        self.goalDirection = goalDirection
        self.targetWeightKg = targetWeightKg
        self.timelineWeeks = timelineWeeks
        self.calorieGoalMode = calorieGoalMode
        self.calorieGoal = calorieGoal
        self.maintenanceOverrideKcal = maintenanceOverrideKcal
        self.adjustmentKcal = adjustmentKcal
        self.maintenanceKcal = maintenanceKcal
        self.maintenanceIsUserSet = maintenanceIsUserSet
        self.weeklyRateKg = weeklyRateKg
        self.weeklyRatePercent = weeklyRatePercent
        self.rateWarning = rateWarning
    }

    /// The maintenance the user typed, from a read or a draft. Nil means the estimate.
    public var userMaintenanceKcal: Int? {
        maintenanceIsUserSet == true ? maintenanceKcal : maintenanceOverrideKcal
    }

    public var warning: RateWarning? { rateWarning.flatMap(RateWarning.init(rawValue:)) }

    private enum CodingKeys: String, CodingKey {
        case goalDirection, targetWeightKg, timelineWeeks, calorieGoalMode, calorieGoal
        case maintenanceOverrideKcal, adjustmentKcal, maintenanceKcal, maintenanceIsUserSet
        case weeklyRateKg, weeklyRatePercent, rateWarning
    }

    /// The request fields only. The read-back numbers are the server's to work out.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(goalDirection, forKey: .goalDirection)
        try container.encodeIfPresent(targetWeightKg, forKey: .targetWeightKg)
        try container.encodeIfPresent(timelineWeeks, forKey: .timelineWeeks)
        try container.encode(calorieGoalMode, forKey: .calorieGoalMode)
        try container.encodeIfPresent(calorieGoal, forKey: .calorieGoal)
        try container.encodeIfPresent(maintenanceOverrideKcal, forKey: .maintenanceOverrideKcal)
        try container.encodeIfPresent(adjustmentKcal, forKey: .adjustmentKcal)
    }
}

/// The weekly change the calorie goal implies, in the user's unit.
public enum WeeklyRate {
    public static func text(kilograms: Decimal, percent: Decimal?, units: UnitsPreference) -> String {
        let amount = units == .metric ? kilograms : UnitConversion.pounds(kilograms: kilograms, scale: 2)
        let unit = units == .metric ? "kg" : "lb"
        let size = (amount < 0 ? -amount : amount).rounded(scale: 2)
        guard size != 0 else { return "Holds your weight" }
        var text = "\(amount > 0 ? "Gain" : "Lose") about \(size.formatted()) \(unit) a week"
        if let percent {
            let share = (percent < 0 ? -percent : percent).rounded(scale: 2)
            text += " (\(share.formatted())% of body weight)"
        }
        return text
    }
}

/// The goals form as typed. Target weight and timeline are optional: empty means not set.
public struct GoalsDraft: Equatable, Sendable {
    public static let timelineWeeks = 1...520
    public static let calorieGoal = 500...10_000
    public static let maintenance = 1_000...8_000
    public static let adjustment = -1_500...1_500

    public var direction: GoalDirection?
    /// Kilograms or pounds, following the units passed to `goals(units:)`.
    public var targetWeight = ""
    public var timelineWeeks = ""
    public var mode = CalorieGoalMode.auto
    public var calories = ""
    /// Empty means use the estimate.
    public var maintenance = ""
    /// Signed; empty means the built-in bulk or cut amount. Automatic mode only.
    public var adjustment = ""

    public init() {}

    /// A draft filled in from saved goals, for editing them. The target weight
    /// is shown in the units the user works in.
    public init(goals: Goals, units: UnitsPreference) {
        direction = goals.goalDirection
        if let kilograms = goals.targetWeightKg {
            let shown = units == .metric ? kilograms : UnitConversion.pounds(kilograms: kilograms)
            targetWeight = "\(shown)"
        }
        if let weeks = goals.timelineWeeks {
            timelineWeeks = String(weeks)
        }
        mode = goals.calorieGoalMode
        // In automatic mode the number is the server's, not something the user typed.
        if goals.calorieGoalMode == .manual, let calorieGoal = goals.calorieGoal {
            calories = String(calorieGoal)
        }
        if let own = goals.userMaintenanceKcal {
            maintenance = String(own)
        }
        if let adjustment = goals.adjustmentKcal {
            self.adjustment = adjustment > 0 ? "+\(adjustment)" : String(adjustment)
        }
    }

    public func goals(units: UnitsPreference) throws(ValidationFailure) -> Goals {
        var problems: [String: String] = [:]

        if direction == nil {
            problems["goalDirection"] = "Choose one"
        }

        var targetWeightKg: Decimal?
        if !targetWeight.trimmingCharacters(in: .whitespaces).isEmpty {
            let typed = DecimalInput.parse(targetWeight)
            // Two places either way, the scale the server stores and the most it accepts.
            targetWeightKg = units == .metric ? typed?.rounded(scale: 2) : typed.map(UnitConversion.kilograms(pounds:))
            if targetWeightKg == nil || !BodyLimits.weightKg.contains(targetWeightKg!) {
                problems["targetWeightKg"] = units == .metric
                    ? "Enter a weight between 20 and 700 kg"
                    : "Enter a weight between 45 and 1540 lb"
            }
        }

        var weeks: Int?
        let weeksText = timelineWeeks.trimmingCharacters(in: .whitespaces)
        if !weeksText.isEmpty {
            weeks = Int(weeksText)
            if weeks == nil || !Self.timelineWeeks.contains(weeks!) {
                problems["timelineWeeks"] = "Enter between 1 and 520 weeks"
            }
        }

        // The server rejects manual mode with no number, and ignores a number in auto mode.
        var calorieGoal: Int?
        if mode == .manual {
            calorieGoal = Int(calories.trimmingCharacters(in: .whitespaces))
            if calorieGoal == nil || !Self.calorieGoal.contains(calorieGoal!) {
                problems["calorieGoal"] = "Enter between 500 and 10000 calories"
            }
        }

        // Kept in manual mode too, where it still feeds the weekly rate: a full
        // replace would otherwise clear a number the user set.
        var maintenanceKcal: Int?
        let maintenanceText = maintenance.trimmingCharacters(in: .whitespaces)
        if !maintenanceText.isEmpty {
            if let typed = Int(maintenanceText), Self.maintenance.contains(typed) {
                maintenanceKcal = typed
            } else {
                problems["maintenanceOverrideKcal"] = "Enter between 1000 and 8000 calories"
            }
        }

        // The server drops an adjustment in manual mode, so it is not sent there.
        var adjustmentKcal: Int?
        let adjustmentText = adjustment.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: "\u{2212}", with: "-")
        if mode == .auto, !adjustmentText.isEmpty {
            if let typed = Int(adjustmentText), Self.adjustment.contains(typed) {
                adjustmentKcal = typed
            } else {
                problems["adjustmentKcal"] = "Enter between -1500 and 1500 calories"
            }
        }

        guard problems.isEmpty, let direction else {
            throw ValidationFailure(fields: problems)
        }
        return Goals(
            goalDirection: direction,
            targetWeightKg: targetWeightKg,
            timelineWeeks: weeks,
            calorieGoalMode: mode,
            calorieGoal: calorieGoal,
            maintenanceOverrideKcal: maintenanceKcal,
            adjustmentKcal: adjustmentKcal
        )
    }
}
