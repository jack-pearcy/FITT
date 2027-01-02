import Foundation

/// What a finished workout adds up to, worked out on the device. Weights are in
/// kilograms.
public struct WorkoutSummary: Equatable, Sendable, Identifiable {
    /// An exercise whose estimated one-rep max went past every earlier workout.
    public struct Record: Equatable, Sendable, Identifiable {
        public let exercise: Exercise
        public let estimate: Decimal
        /// The best before this workout.
        public let before: Decimal
        public var gain: Decimal { estimate - before }
        public var id: Int64 { exercise.id }
    }

    /// The id of the workout.
    public let id: Int64
    public let startedAt: Date
    public let duration: TimeInterval?
    public let sets: Int
    /// Weight × reps over all sets. Bodyweight sets add nothing.
    public let totalWeight: Decimal
    /// The records beaten, the biggest gain first. The first time an exercise is
    /// done beats nothing, so it is not one.
    public let records: [Record]

    /// Nil for a workout that is not finished or has no sets: there is nothing to
    /// sum up. `history` can hold this workout too. Without it, as when it did not
    /// load, there are no records.
    public init?(_ workout: WorkoutSession, history: [WorkoutSession]?) {
        guard workout.isFinished, workout.loggedSetCount > 0 else { return nil }
        id = workout.id
        startedAt = workout.startedAt
        duration = workout.duration
        sets = workout.loggedSetCount
        totalWeight = workout.exerciseEntries.flatMap(\.sets).reduce(0) { $0 + ($1.weight ?? 0) * Decimal($1.reps ?? 0) }

        let earlier = (history ?? []).filter { $0.id != workout.id }
        // An exercise can be in a workout twice.
        let exercises = Dictionary(workout.exerciseEntries.map { ($0.exercise.id, $0.exercise) }) { first, _ in first }
        records = exercises.values
            .compactMap { exercise in
                guard let now = ExerciseStats(exercise: exercise, sessions: [workout]).bestEstimate?.value,
                      let before = ExerciseStats(exercise: exercise, sessions: earlier).bestEstimate?.value,
                      now > before
                else { return nil }
                return Record(exercise: exercise, estimate: now, before: before)
            }
            .sorted { ($1.gain, $0.exercise.name, $0.id) < ($0.gain, $1.exercise.name, $1.id) }
    }
}
