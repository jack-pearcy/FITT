import FittCore
import Foundation
import Testing

@Suite("Workout summary")
struct WorkoutSummaryTests {
    private let bench = Exercise(id: 1, name: "Barbell Bench Press", muscleGroup: .chest, custom: false)
    private let squat = Exercise(id: 2, name: "Back Squat", muscleGroup: .legs, custom: false)
    private let pullUp = Exercise(id: 3, name: "Pull Up", muscleGroup: .back, custom: false)

    /// A workout of 50 minutes. Each set is (weight, reps), nil weight for bodyweight.
    private func workout(_ id: Int64, _ entries: [(Exercise, [(Decimal?, Int)])], finished: Bool = true) -> WorkoutSession {
        let start = Date(timeIntervalSince1970: 1_790_000_000 + Double(id) * 86_400)
        return WorkoutSession(
            id: id, planId: nil, startedAt: start, finishedAt: finished ? start.addingTimeInterval(3000) : nil,
            exerciseEntries: entries.enumerated().map { index, entry in
                ExerciseEntry(id: id * 100 + Int64(index), orderIndex: index, exercise: entry.0, sets: entry.1.enumerated().map { number, set in
                    SetEntry(id: id * 1000 + Int64(index * 10 + number), setNumber: number + 1, reps: set.1, weight: set.0, rpe: nil, completed: true)
                })
            })
    }

    @Test("counts sets, time and weight times reps, and bodyweight sets add no weight")
    func totals() throws {
        let summary = try #require(WorkoutSummary(workout(1, [(bench, [(80, 8), (80, 7)]), (pullUp, [(nil, 10)])]), history: []))
        #expect(summary.sets == 3)
        #expect(summary.duration == 3000)
        #expect(summary.totalWeight == 1200)
    }

    @Test("a record is an estimate above every earlier workout, the biggest gain first")
    func records() throws {
        let history = [
            workout(1, [(bench, [(100, 1)]), (squat, [(120, 1)])]),
            workout(2, [(bench, [(90, 1)])]),
        ]
        let now = workout(3, [(bench, [(102, 1), (95, 1)]), (squat, [(130, 1)])])
        let records = try #require(WorkoutSummary(now, history: history + [now])).records
        #expect(records.map(\.exercise) == [squat, bench])
        #expect(records.map(\.gain) == [10, 2])
        #expect(records.map(\.before) == [120, 100])
    }

    @Test("the same weight again, a lower one and a first time are not records")
    func noRecords() throws {
        let history = [workout(1, [(bench, [(100, 1)])])]
        for now in [workout(2, [(bench, [(100, 1)])]), workout(2, [(bench, [(90, 1)])]), workout(2, [(squat, [(130, 1)])])] {
            #expect(try #require(WorkoutSummary(now, history: history)).records.isEmpty)
        }
    }

    @Test("without a history there are no records, and the totals still stand")
    func noHistory() throws {
        let summary = try #require(WorkoutSummary(workout(2, [(bench, [(100, 5)])]), history: nil))
        #expect(summary.records.isEmpty)
        #expect(summary.totalWeight == 500)
    }

    @Test("an exercise that is in the workout twice is one record")
    func twice() throws {
        let now = workout(2, [(bench, [(101, 1)]), (bench, [(105, 1)])])
        let records = try #require(WorkoutSummary(now, history: [workout(1, [(bench, [(100, 1)])])])).records
        #expect(records.map(\.estimate) == [105])
    }

    @Test("a workout with no sets, or one still running, has no summary")
    func nothingToSumUp() {
        #expect(WorkoutSummary(workout(1, [(bench, [])]), history: []) == nil)
        #expect(WorkoutSummary(workout(1, [(bench, [(100, 5)])], finished: false), history: []) == nil)
    }
}
