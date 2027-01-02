import FittCore
import Foundation
import Testing
@testable import FittUI

@Suite("Summary")
struct SummaryTests {
    private func text(from before: Decimal, to now: Decimal, _ units: UnitsPreference = .metric) throws -> String {
        let bench = Exercise(id: 1, name: "Bench", muscleGroup: .chest, custom: false)
        let workout = { (id: Int64, weight: Decimal) in
            WorkoutSession(
                id: id, planId: nil, startedAt: Date(timeIntervalSince1970: 0), finishedAt: Date(timeIntervalSince1970: 60),
                exerciseEntries: [ExerciseEntry(id: id, orderIndex: 0, exercise: bench, sets: [
                    SetEntry(id: id, setNumber: 1, reps: 1, weight: weight, rpe: nil, completed: true),
                ])])
        }
        let summary = try #require(WorkoutSummary(workout(2, now), history: [workout(1, before)]))
        return SummaryView.recordText(try #require(summary.records.first), units: units)
    }

    @Test("a record says the new estimate and the gain, in the user's unit")
    func recordText() throws {
        #expect(try text(from: 102, to: 104) == "Estimated max 104 kg, up 2 kg")
        #expect(try text(from: 100, to: 110, .imperial) == "Estimated max 242.5 lb, up 22 lb")
    }

    @Test("a gain too small to show is left out")
    func tinyGain() throws {
        #expect(try text(from: 100, to: Decimal(string: "100.05")!) == "Estimated max 100.1 kg")
    }

    @Test("the plate comes to rest on the side that is nearer", arguments: [
        (-24.0, -24.0), (40, -24), (70, 156), (150, 156), (300, 336), (-130, -204),
    ])
    func rest(turn: Double, expected: Double) {
        #expect(RecordPlate.rest(nearest: turn) == expected)
    }

    @Test("the plate never turns exactly edge on, where it would vanish", arguments: [
        (90.0, 91.0), (89.5, 89), (90.5, 91), (-90, -89), (-270.2, -271), (88, 88), (-24, -24),
    ])
    func clearOfEdge(turn: Double, expected: Double) {
        #expect(RecordPlate.clearOfEdge(turn) == expected)
    }
}
