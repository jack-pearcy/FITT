import Foundation
import Testing
@testable import FittCore

@Suite("Adjustable Automatic")
struct CalorieAdjustTests {
    private func draft(maintenance: String = "", adjustment: String = "", mode: CalorieGoalMode = .auto) -> GoalsDraft {
        var draft = GoalsDraft()
        draft.direction = .bulk
        draft.mode = mode
        draft.maintenance = maintenance
        draft.adjustment = adjustment
        if mode == .manual { draft.calories = "2800" }
        return draft
    }

    @Test("empty rows send neither number, so the server keeps today's math")
    func emptyRows() throws {
        let goals = try draft().goals(units: .metric)
        #expect(goals.maintenanceOverrideKcal == nil)
        #expect(goals.adjustmentKcal == nil)
    }

    @Test("typed rows are sent, with a plus, a minus or the typographic minus", arguments: [
        ("+300", 300), ("300", 300), ("-500", -500), ("\u{2212}500", -500), ("0", 0),
    ])
    func typedRows(text: String, expected: Int) throws {
        let goals = try draft(maintenance: "2900", adjustment: text).goals(units: .metric)
        #expect(goals.maintenanceOverrideKcal == 2900)
        #expect(goals.adjustmentKcal == expected)
    }

    @Test("maintenance must be 1000 to 8000", arguments: [("999", false), ("1000", true), ("8000", true), ("8001", false), ("abc", false)])
    func maintenanceBounds(text: String, accepted: Bool) {
        let result = Result { try draft(maintenance: text).goals(units: .metric) }
        if accepted {
            #expect((try? result.get()) != nil)
        } else {
            #expect(throws: ValidationFailure(fields: ["maintenanceOverrideKcal": "Enter between 1000 and 8000 calories"])) { try result.get() }
        }
    }

    @Test("the adjustment must be -1500 to 1500", arguments: [("-1501", false), ("-1500", true), ("1500", true), ("1501", false), ("2.5", false)])
    func adjustmentBounds(text: String, accepted: Bool) {
        let result = Result { try draft(adjustment: text).goals(units: .metric) }
        if accepted {
            #expect((try? result.get()) != nil)
        } else {
            #expect(throws: ValidationFailure(fields: ["adjustmentKcal": "Enter between -1500 and 1500 calories"])) { try result.get() }
        }
    }

    @Test("manual mode keeps the user's maintenance and drops the adjustment")
    func manualMode() throws {
        let goals = try draft(maintenance: "2900", adjustment: "+9999", mode: .manual).goals(units: .metric)
        #expect(goals.maintenanceOverrideKcal == 2900)
        #expect(goals.adjustmentKcal == nil)
        #expect(goals.calorieGoal == 2800)
    }

    @Test("editing fills the rows only with what the user set")
    func draftFromRead() {
        let own = Goals(goalDirection: .cut, calorieGoalMode: .auto, calorieGoal: 2400,
                        adjustmentKcal: 250, maintenanceKcal: 2650, maintenanceIsUserSet: true)
        #expect(GoalsDraft(goals: own, units: .metric).maintenance == "2650")
        #expect(GoalsDraft(goals: own, units: .metric).adjustment == "+250")

        let estimate = Goals(goalDirection: .cut, calorieGoalMode: .auto, calorieGoal: 2200,
                             adjustmentKcal: 0, maintenanceKcal: 2751, maintenanceIsUserSet: false)
        #expect(GoalsDraft(goals: estimate, units: .metric).maintenance == "")
        #expect(GoalsDraft(goals: estimate, units: .metric).adjustment == "0")
    }

    @Test("a save sends only the request fields")
    func encodesRequestOnly() throws {
        let goals = Goals(goalDirection: .bulk, calorieGoalMode: .auto, maintenanceOverrideKcal: 2900, adjustmentKcal: -200,
                          maintenanceKcal: 2900, maintenanceIsUserSet: true, weeklyRateKg: 0.2, weeklyRatePercent: 0.25,
                          rateWarning: "GAIN_TOO_FAST")
        let object = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(goals)) as? [String: Any])
        #expect(object.keys.sorted() == ["adjustmentKcal", "calorieGoalMode", "goalDirection", "maintenanceOverrideKcal"])
    }

    @Test("a read from an older server, without the new fields, still decodes")
    func decodesOlderRead() throws {
        let json = #"{"goalDirection":"CUT","targetWeightKg":null,"timelineWeeks":null,"calorieGoalMode":"AUTO","calorieGoal":2235}"#
        let goals = try JSONDecoder().decode(Goals.self, from: Data(json.utf8))
        #expect(goals == Goals(goalDirection: .cut, calorieGoalMode: .auto, calorieGoal: 2235))
        #expect(goals.warning == nil)
    }

    @Test("a read with the new fields decodes them, and an unknown warning is ignored")
    func decodesNewRead() throws {
        let json = #"{"goalDirection":"BULK","calorieGoalMode":"AUTO","calorieGoal":3164,"maintenanceKcal":2751,"maintenanceIsUserSet":false,"adjustmentKcal":null,"weeklyRateKg":0.38,"weeklyRatePercent":0.47,"rateWarning":"GAIN_TOO_FAST"}"#
        let goals = try JSONDecoder().decode(Goals.self, from: Data(json.utf8))
        #expect(goals.maintenanceKcal == 2751)
        #expect(goals.userMaintenanceKcal == nil)
        #expect(goals.weeklyRateKg == Decimal(string: "0.38"))
        #expect(goals.warning == .gainTooFast)

        let newer = json.replacingOccurrences(of: "GAIN_TOO_FAST", with: "SOMETHING_NEW")
        #expect(try JSONDecoder().decode(Goals.self, from: Data(newer.utf8)).warning == nil)
    }

    @Test("the weekly rate reads in the user's unit", arguments: [
        ("0.38", "0.47", UnitsPreference.metric, "Gain about 0.38 kg a week (0.47% of body weight)"),
        ("-0.8", "1", UnitsPreference.metric, "Lose about 0.8 kg a week (1% of body weight)"),
        ("0.38", "0.47", UnitsPreference.imperial, "Gain about 0.84 lb a week (0.47% of body weight)"),
        ("0", "0", UnitsPreference.metric, "Holds your weight"),
    ])
    func rateText(kilograms: String, percent: String, units: UnitsPreference, expected: String) {
        let text = WeeklyRate.text(kilograms: Decimal(string: kilograms)!, percent: Decimal(string: percent), units: units)
        #expect(text == expected)
    }

    @Test("each warning says which way and how fast is advised")
    func warningText() {
        #expect(RateWarning.gainTooFast.message.contains("0.5%"))
        #expect(RateWarning.lossTooFast.message.contains("1%"))
        #expect(RateWarning.lossTooFast.message.contains("losing"))
    }
}
