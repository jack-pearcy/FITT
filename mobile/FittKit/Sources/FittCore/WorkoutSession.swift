import Foundation

/// Reads and writes the server's `Instant` values: ISO 8601 in UTC, with up to
/// nine digits of fractional seconds or none, such as `2026-11-16T05:20:32.742695Z`.
public enum ServerInstant {
    public static func parse(_ text: String) -> Date? {
        // Foundation's parser is strict about the fraction, so it is split off
        // and added back as seconds.
        var whole = text
        var fraction: TimeInterval = 0
        if let dot = text.firstIndex(of: ".") {
            let afterDot = text[text.index(after: dot)...]
            let digits = afterDot.prefix { $0.isASCII && $0.isNumber }
            guard !digits.isEmpty, let value = TimeInterval("0." + digits) else { return nil }
            fraction = value
            whole = String(text[..<dot]) + afterDot.dropFirst(digits.count)
        }
        guard let date = try? Date(whole, strategy: .iso8601) else { return nil }
        return date.addingTimeInterval(fraction)
    }

    /// Whole seconds in UTC, which the server accepts.
    public static func format(_ date: Date) -> String {
        date.formatted(.iso8601)
    }
}

/// Mirrors the backend `ExerciseEntryResponse` record: one exercise inside a session.
public struct ExerciseEntry: Decodable, Equatable, Identifiable, Sendable {
    public let id: Int64
    public let orderIndex: Int
    public let exercise: Exercise
    public let sets: [SetEntry]

    public init(id: Int64, orderIndex: Int, exercise: Exercise, sets: [SetEntry]) {
        self.id = id
        self.orderIndex = orderIndex
        self.exercise = exercise
        self.sets = sets
    }

    public var orderedSets: [SetEntry] {
        sets.sorted { $0.setNumber < $1.setNumber }
    }
}

/// Mirrors the backend `WorkoutSessionResponse` record.
public struct WorkoutSession: Decodable, Equatable, Identifiable, Sendable {
    public let id: Int64
    public let planId: Int64?
    public let startedAt: Date
    /// Nil while the session is in progress.
    public let finishedAt: Date?
    /// Nil when nothing was written. The server never stores blank text.
    public let notes: String?
    public let exerciseEntries: [ExerciseEntry]

    public init(id: Int64, planId: Int64?, startedAt: Date, finishedAt: Date?, notes: String? = nil, exerciseEntries: [ExerciseEntry]) {
        self.id = id
        self.planId = planId
        self.startedAt = startedAt
        self.finishedAt = finishedAt
        self.notes = notes
        self.exerciseEntries = exerciseEntries
    }

    public var isFinished: Bool { finishedAt != nil }

    /// The server numbers a new entry by how many the session has, so after one
    /// is removed two can share an index. The id breaks the tie: the newer entry
    /// comes last.
    public var orderedEntries: [ExerciseEntry] {
        exerciseEntries.sorted { ($0.orderIndex, $0.id) < ($1.orderIndex, $1.id) }
    }

    /// The exercise being done: the one with the newest set, until it has exactly
    /// the sets its plan asks for. Then it is the next one in order that still
    /// needs sets. One set more than planned brings it back, as after warm-up sets.
    /// `plannedSets` is nil for an exercise that is in no plan. It stays the one
    /// being done until a set is logged somewhere else, and is next only while empty.
    public func currentEntryId(plannedSets: (ExerciseEntry) -> Int?) -> Int64? {
        let entries = orderedEntries
        // The server numbers sets as they are saved, so the newest has the highest id.
        let newest = entries.indices
            .filter { !entries[$0].sets.isEmpty }
            .max { (entries[$0].sets.map(\.id).max() ?? 0) < (entries[$1].sets.map(\.id).max() ?? 0) }
        guard let newest else { return entries.first?.id }
        if plannedSets(entries[newest]) != entries[newest].sets.count { return entries[newest].id }
        let ahead = entries[newest...].dropFirst() + entries[..<newest]
        let next = ahead.first { entry in plannedSets(entry).map { entry.sets.count < $0 } ?? entry.sets.isEmpty }
        return (next ?? entries[newest]).id
    }

    public var loggedSetCount: Int {
        exerciseEntries.reduce(0) { $0 + $1.sets.count }
    }

    /// How long the workout took. Nil while it is in progress, and nil when the
    /// stored times are out of order, which would otherwise show a negative length.
    public var duration: TimeInterval? {
        guard let finishedAt, finishedAt >= startedAt else { return nil }
        return finishedAt.timeIntervalSince(startedAt)
    }

    private enum CodingKeys: String, CodingKey {
        case id, planId, startedAt, finishedAt, notes, exerciseEntries
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(Int64.self, forKey: .id)
        planId = try container.decodeIfPresent(Int64.self, forKey: .planId)
        notes = try container.decodeIfPresent(String.self, forKey: .notes)
        exerciseEntries = try container.decode([ExerciseEntry].self, forKey: .exerciseEntries)

        let started = try container.decode(String.self, forKey: .startedAt)
        guard let startedAt = ServerInstant.parse(started) else {
            throw DecodingError.dataCorruptedError(forKey: .startedAt, in: container, debugDescription: "Not an instant: \(started)")
        }
        self.startedAt = startedAt

        if let finished = try container.decodeIfPresent(String.self, forKey: .finishedAt) {
            guard let finishedAt = ServerInstant.parse(finished) else {
                throw DecodingError.dataCorruptedError(forKey: .finishedAt, in: container, debugDescription: "Not an instant: \(finished)")
            }
            self.finishedAt = finishedAt
        } else {
            finishedAt = nil
        }
    }
}

/// The session list arranged for the history screen.
public enum SessionHistory {
    /// The finished sessions, newest first. The one in progress is left out
    /// because it is shown as the current workout.
    public static func finished(_ sessions: [WorkoutSession]) -> [WorkoutSession] {
        sessions
            .filter(\.isFinished)
            .sorted { ($0.startedAt, $0.id) > ($1.startedAt, $1.id) }
    }

    /// "Last workout: Push Pull Legs, yesterday", for a list that is newest first.
    /// A workout with no plan, or one whose plan is gone, says only when. Nil with
    /// no workout.
    public static func lastText(_ history: [WorkoutSession], plans: [WorkoutPlan]?, today: CalendarDate) -> String? {
        guard let last = history.first else { return nil }
        let day = CalendarDate(last.startedAt)
        let when = day.relativeText(to: today)
        let plan = plans?.first { $0.id == last.planId }?.name
        // "Yesterday" goes on in the middle of the sentence, a date keeps its capital.
        let isWord = day >= today.adding(days: -1) && day <= today.adding(days: 1)
        return "Last workout: " + [plan, isWord ? when.lowercased() : when].compactMap { $0 }.joined(separator: ", ")
    }
}

/// The body of `POST /api/users/{id}/workout-sessions`.
public struct NewWorkoutSession: Encodable, Equatable, Sendable {
    public let startedAt: String
    /// Nil starts an empty workout, with no plan behind it.
    public let planId: Int64?
    /// The plan day the user picked, from 0 in the plan's day order, in place
    /// of the day the rotation points at. Left out of the body when nil.
    public let planDayIndex: Int?
    /// Made on the device, so a start sent twice makes one workout.
    public let clientId: String

    public init(startedAt: Date, planId: Int64?, planDayIndex: Int? = nil, clientId: UUID = UUID()) {
        self.startedAt = ServerInstant.format(startedAt)
        self.planId = planId
        self.planDayIndex = planDayIndex
        self.clientId = ClientId.text(clientId)
    }
}

/// The ids the device makes for what the user does. The server compares them
/// lower-case, so they are sent that way.
public enum ClientId {
    public static func text(_ id: UUID) -> String { id.uuidString.lowercased() }
}

/// The body of `POST .../workout-sessions/{id}/finish`.
public struct FinishSession: Encodable, Equatable, Sendable {
    /// The id the device made when it started the workout. Nil when this device did not start it.
    public let clientId: String?
    /// When the user tapped Finish.
    public let finishedAt: String

    public init(clientId: UUID?, finishedAt: Date) {
        self.clientId = clientId.map(ClientId.text)
        self.finishedAt = ServerInstant.format(finishedAt)
    }
}

/// The body of `PUT .../notes`. Built from what was typed: the text is trimmed,
/// and blank text becomes nil, which clears the notes on the server.
public struct SessionNotes: Encodable, Equatable, Sendable {
    public static let maxLength = 5000

    public let notes: String?

    public init(text: String) throws(ValidationFailure) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count > Self.maxLength {
            throw ValidationFailure(fields: ["notes": "Notes must be \(Self.maxLength) characters or fewer"])
        }
        notes = trimmed.isEmpty ? nil : trimmed
    }

    /// Nil is sent as an explicit null, so the body always names the field.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(notes, forKey: .notes)
    }

    private enum CodingKeys: String, CodingKey {
        case notes
    }
}

/// The body of `POST .../entries`.
public struct NewExerciseEntry: Encodable, Equatable, Sendable {
    public let exerciseId: Int64
    /// Made on the device, so an add sent twice adds the exercise once.
    public let clientId: String

    public init(exerciseId: Int64, clientId: UUID = UUID()) {
        self.exerciseId = exerciseId
        self.clientId = ClientId.text(clientId)
    }
}

/// The body of `POST .../entries/{entryId}/sets`. Mirrors the backend `LogSetRequest` record.
public struct LoggedSet: Encodable, Equatable, Sendable {
    public let reps: Int
    public let weight: Decimal?
    public let rpe: Decimal?
    /// Made on the device, so a set sent twice is logged once. Set by `stamped`.
    public let clientId: String?
    /// When the user tapped Log. Set by `stamped`.
    public let performedAt: String?

    public init(reps: Int, weight: Decimal? = nil, rpe: Decimal? = nil,
                clientId: UUID? = nil, performedAt: Date? = nil) {
        self.reps = reps
        self.weight = weight
        self.rpe = rpe
        self.clientId = clientId.map(ClientId.text)
        self.performedAt = performedAt.map(ServerInstant.format)
    }

    /// The same set with the id and the time of the tap that logs it.
    public func stamped(clientId: UUID, performedAt: Date) -> LoggedSet {
        LoggedSet(reps: reps, weight: weight, rpe: rpe, clientId: clientId, performedAt: performedAt)
    }
}

/// The body of `PUT .../sets/{setId}`: new numbers for a set already logged.
/// The server replaces all three, so a missing weight or RPE is sent as null,
/// which clears it.
public struct EditedSet: Encodable, Equatable, Sendable {
    public let reps: Int
    public let weight: Decimal?
    public let rpe: Decimal?

    public init(reps: Int, weight: Decimal?, rpe: Decimal?) {
        self.reps = reps
        self.weight = weight
        self.rpe = rpe
    }

    /// The numbers of a set checked the way a logged one is.
    public init(_ set: LoggedSet) {
        self.init(reps: set.reps, weight: set.weight, rpe: set.rpe)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(reps, forKey: .reps)
        try container.encode(weight, forKey: .weight)
        try container.encode(rpe, forKey: .rpe)
    }

    private enum CodingKeys: String, CodingKey {
        case reps, weight, rpe
    }
}

/// The body of `PATCH .../workout-sessions/{id}`: a finished workout's start,
/// finish and notes. Notes are trimmed, and blank notes are sent as empty
/// text, which clears them on the server.
public struct SessionEdit: Encodable, Equatable, Sendable {
    public let startedAt: String
    public let finishedAt: String
    public let notes: String

    public init(startedAt: Date, finishedAt: Date, notes text: String) throws(ValidationFailure) {
        var problems: [String: String] = [:]
        if finishedAt <= startedAt {
            problems["finishedAt"] = "The finish must be after the start"
        }
        var notes = ""
        do {
            notes = try SessionNotes(text: text).notes ?? ""
        } catch {
            problems.merge(error.fields) { first, _ in first }
        }
        guard problems.isEmpty else { throw ValidationFailure(fields: problems) }
        self.startedAt = ServerInstant.format(startedAt)
        self.finishedAt = ServerInstant.format(finishedAt)
        self.notes = notes
    }
}

/// One set as typed. Reps are required; weight is empty for a bodyweight set,
/// and RPE is optional. The weight is in the unit the user works in.
public struct SetDraft: Equatable, Sendable {
    public static let reps = 1...1000
    public static let weight: ClosedRange<Decimal> = 0...Decimal(string: "9999.99")!
    public static let rpe: ClosedRange<Decimal> = 1...10

    public var weight = ""
    public var reps = ""
    public var rpe = ""
    /// The stored kilograms a prefilled weight was shown from. Showing pounds
    /// rounds to a tenth, and turning that back into kilograms does not always
    /// land on the start, so an untouched prefill logs these kilograms instead.
    public var prefillKilograms: Decimal?

    public init(weight: String = "", reps: String = "", rpe: String = "", prefillKilograms: Decimal? = nil) {
        self.weight = weight
        self.reps = reps
        self.rpe = rpe
        self.prefillKilograms = prefillKilograms
    }

    /// A logged set to edit, shown in the user's unit. The stored kilograms are
    /// kept, so saving without touching the weight leaves it exactly as it was.
    public init(editing set: SetEntry, units: UnitsPreference) {
        self.init(
            weight: set.weight.map { units.shown(kilograms: $0).description } ?? "",
            reps: set.reps.map(String.init) ?? "",
            rpe: set.rpe.map(\.description) ?? "",
            prefillKilograms: set.weight)
    }

    /// The set to send. The weight is converted to kilograms, the unit the server stores.
    public func loggedSet(units: UnitsPreference = .metric) throws(ValidationFailure) -> LoggedSet {
        var problems: [String: String] = [:]

        let repsValue = Int(reps.trimmingCharacters(in: .whitespaces))
        if repsValue == nil || !Self.reps.contains(repsValue!) {
            problems["reps"] = "Enter reps from 1 to 1000"
        }

        // Rounded to the scale the server stores: two places for weight, one for RPE.
        var weightValue: Decimal?
        if !weight.trimmingCharacters(in: .whitespaces).isEmpty {
            // The limit is checked on the number as typed, so the message matches it.
            if let typed = DecimalInput.parse(weight)?.rounded(scale: 2), Self.weight.contains(typed) {
                weightValue = prefilled(typed: typed, units: units)
                    ?? units.kilograms(typed: typed).rounded(scale: 2)
            } else {
                problems["weight"] = "Enter a weight up to 9999.99"
            }
        }

        var rpeValue: Decimal?
        if !rpe.trimmingCharacters(in: .whitespaces).isEmpty {
            rpeValue = DecimalInput.parse(rpe)?.rounded(scale: 1)
            if rpeValue == nil || !Self.rpe.contains(rpeValue!) {
                problems["rpe"] = "Enter an RPE from 1 to 10"
            }
        }

        guard problems.isEmpty, let repsValue else { throw ValidationFailure(fields: problems) }
        return LoggedSet(reps: repsValue, weight: weightValue, rpe: rpeValue)
    }

    /// The prefilled kilograms, while the weight still reads as the prefill
    /// showed it. Once the user changes the number, the typed weight counts.
    private func prefilled(typed: Decimal, units: UnitsPreference) -> Decimal? {
        guard let prefillKilograms, units.shown(kilograms: prefillKilograms) == typed else { return nil }
        return prefillKilograms.rounded(scale: 2)
    }
}
