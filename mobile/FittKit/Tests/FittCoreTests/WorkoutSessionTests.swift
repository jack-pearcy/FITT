import Foundation
import Testing
@testable import FittCore

@Suite("Workout session")
struct WorkoutSessionTests {
    @Test("parses the server's instants with and without fractional seconds", arguments: [
        ("2026-11-16T05:20:32Z", 1_794_806_432.0),
        ("2026-11-16T05:20:32.5Z", 1_794_806_432.5),
        ("2026-11-16T05:20:32.742695Z", 1_794_806_432.742695),
        ("2026-11-16T05:20:32.742695123Z", 1_794_806_432.742695123),
    ])
    func parsesInstants(text: String, seconds: Double) throws {
        let date = try #require(ServerInstant.parse(text))

        #expect(abs(date.timeIntervalSince1970 - seconds) < 0.000_01)
    }

    @Test("rejects text that is not an instant", arguments: ["", "2026-11-16", "yesterday", "2026-11-16T05:20:32.Z"])
    func rejectsBadInstants(text: String) {
        #expect(ServerInstant.parse(text) == nil)
    }

    @Test("formats a date as whole seconds in UTC")
    func formatsInstant() {
        #expect(ServerInstant.format(Date(timeIntervalSince1970: 1_794_806_432.9)) == "2026-11-16T05:20:32Z")
    }

    private let sessionJSON = #"""
    {"id":12,"ownerUserId":7,"planId":5,"startedAt":"2026-11-16T05:20:32.742695Z","finishedAt":null,"notes":null,"exerciseEntries":[
      {"id":31,"orderIndex":1,"exercise":{"id":14,"name":"Bent Over Barbell Row","muscleGroup":"BACK","custom":false},"sets":[]},
      {"id":30,"orderIndex":0,"exercise":{"id":1,"name":"Barbell Bench Press","muscleGroup":"CHEST","custom":false},"sets":[
        {"id":102,"setNumber":2,"reps":8,"weight":102.50,"rpe":8.5,"completed":true},
        {"id":101,"setNumber":1,"reps":8,"weight":100.00,"rpe":null,"completed":true}
      ]}
    ]}
    """#

    private func session() throws -> WorkoutSession {
        try JSONDecoder().decode(WorkoutSession.self, from: Data(sessionJSON.utf8))
    }

    @Test("decodes a session in progress")
    func decodesSession() throws {
        let session = try session()

        #expect(session.id == 12)
        #expect(session.planId == 5)
        #expect(!session.isFinished)
        #expect(session.loggedSetCount == 2)
        #expect(session.exerciseEntries[1].sets[0] == SetEntry(
            id: 102, setNumber: 2, reps: 8, weight: Decimal(string: "102.5"), rpe: Decimal(string: "8.5"), completed: true
        ))
    }

    @Test("entries that share an index, as happens after one is removed and another added, keep the newer one last")
    func ordersTiedEntries() throws {
        let json = #"""
        {"id":12,"ownerUserId":7,"planId":5,"startedAt":"2026-11-16T05:20:32Z","finishedAt":null,"notes":null,"exerciseEntries":[
          {"id":40,"orderIndex":2,"exercise":{"id":38,"name":"Back Squat","muscleGroup":"LEGS","custom":false},"sets":[]},
          {"id":32,"orderIndex":2,"exercise":{"id":14,"name":"Bent Over Barbell Row","muscleGroup":"BACK","custom":false},"sets":[]},
          {"id":31,"orderIndex":1,"exercise":{"id":1,"name":"Barbell Bench Press","muscleGroup":"CHEST","custom":false},"sets":[]}
        ]}
        """#
        let session = try JSONDecoder().decode(WorkoutSession.self, from: Data(json.utf8))

        #expect(session.orderedEntries.map(\.id) == [31, 32, 40])
    }

    @Test("notes are read when the server sends them and nil when it sends null")
    func decodesNotes() throws {
        let withNotes = sessionJSON.replacingOccurrences(of: #""notes":null"#, with: #""notes":"Left shoulder felt tight""#)

        #expect(try JSONDecoder().decode(WorkoutSession.self, from: Data(withNotes.utf8)).notes == "Left shoulder felt tight")
        #expect(try session().notes == nil)
    }

    @Test("typed notes are trimmed, and blank text becomes nil")
    func buildsNotes() throws {
        #expect(try SessionNotes(text: "  Felt strong\n").notes == "Felt strong")
        #expect(try SessionNotes(text: " \n ").notes == nil)
        #expect(try SessionNotes(text: String(repeating: "a", count: 5000)).notes?.count == 5000)
    }

    @Test("notes longer than the server allows are reported under the notes field")
    func rejectsLongNotes() {
        #expect(throws: ValidationFailure(fields: ["notes": "Notes must be 5000 characters or fewer"])) {
            try SessionNotes(text: String(repeating: "a", count: 5001))
        }
    }

    @Test("cleared notes are sent as an explicit null")
    func encodesNotes() throws {
        let encoder = JSONEncoder()

        #expect(String(decoding: try encoder.encode(SessionNotes(text: "Felt strong")), as: UTF8.self) == #"{"notes":"Felt strong"}"#)
        #expect(String(decoding: try encoder.encode(SessionNotes(text: "")), as: UTF8.self) == #"{"notes":null}"#)
    }

    @Test("entries and sets are ordered by their index and set number")
    func orders() throws {
        let session = try session()

        #expect(session.orderedEntries.map(\.exercise.name) == ["Barbell Bench Press", "Bent Over Barbell Row"])
        #expect(session.orderedEntries[0].orderedSets.map(\.setNumber) == [1, 2])
    }

    @Test("a finish time marks the session finished")
    func decodesFinishedSession() throws {
        let json = #"{"id":12,"planId":null,"startedAt":"2026-11-16T05:20:32Z","finishedAt":"2026-11-16T06:10:00.1Z","exerciseEntries":[]}"#

        let session = try JSONDecoder().decode(WorkoutSession.self, from: Data(json.utf8))

        #expect(session.isFinished)
        #expect(session.planId == nil)
    }

    @Test("a start time that is not an instant fails to decode")
    func rejectsBadStartTime() {
        let json = #"{"id":12,"planId":null,"startedAt":"soon","finishedAt":null,"exerciseEntries":[]}"#

        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(WorkoutSession.self, from: Data(json.utf8))
        }
    }

    @Test("a stamped set encodes its id lower-case and the tap time; an unstamped one leaves both out")
    func encodesStampedSet() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let id = try #require(UUID(uuidString: "6F9619FF-8B86-D011-B42D-00C04FC964FF"))
        let set = LoggedSet(reps: 8, weight: 100)

        #expect(String(decoding: try encoder.encode(set), as: UTF8.self) == #"{"reps":8,"weight":100}"#)
        let stamped = set.stamped(clientId: id, performedAt: Date(timeIntervalSince1970: 1_794_806_432))
        #expect(String(decoding: try encoder.encode(stamped), as: UTF8.self)
                == #"{"clientId":"6f9619ff-8b86-d011-b42d-00c04fc964ff","performedAt":"2026-11-16T05:20:32Z","reps":8,"weight":100}"#)
    }

    @Test("an exercise added to a workout carries its id")
    func encodesEntryId() throws {
        let id = try #require(UUID(uuidString: "6F9619FF-8B86-D011-B42D-00C04FC964FF"))
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        #expect(String(decoding: try encoder.encode(NewExerciseEntry(exerciseId: 4, clientId: id)), as: UTF8.self)
                == #"{"clientId":"6f9619ff-8b86-d011-b42d-00c04fc964ff","exerciseId":4}"#)
    }

    @Test("a set from an older server, with no id or time, still reads; a newer one reads both")
    func decodesSetIdAndTime() throws {
        let older = try JSONDecoder().decode(SetEntry.self, from: Data(#"{"id":1,"setNumber":1,"reps":8,"weight":100,"rpe":null,"completed":true}"#.utf8))
        #expect(older.clientId == nil)
        #expect(older.performedDate == nil)
        let newer = try JSONDecoder().decode(SetEntry.self, from: Data(#"{"id":1,"setNumber":1,"reps":8,"weight":100,"rpe":null,"completed":true,"clientId":"6f9619ff-8b86-d011-b42d-00c04fc964ff","performedAt":"2026-11-16T05:20:32.742695Z"}"#.utf8))
        #expect(newer.clientId == "6f9619ff-8b86-d011-b42d-00c04fc964ff")
        let performed = try #require(newer.performedDate)
        #expect(abs(performed.timeIntervalSince1970 - 1_794_806_432.742695) < 0.001)
    }

    @Test("a new session encodes its start time and plan")
    func encodesNewSession() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let id = try #require(UUID(uuidString: "6F9619FF-8B86-D011-B42D-00C04FC964FF"))
        let body = NewWorkoutSession(startedAt: Date(timeIntervalSince1970: 1_794_806_432), planId: 5, clientId: id)

        // The id goes lower-case, as the server compares it.
        #expect(String(decoding: try encoder.encode(body), as: UTF8.self) == #"{"clientId":"6f9619ff-8b86-d011-b42d-00c04fc964ff","planId":5,"startedAt":"2026-11-16T05:20:32Z"}"#)
    }

    // MARK: Set draft

    private func session(id: Int64, started: TimeInterval, finished: TimeInterval?) -> WorkoutSession {
        WorkoutSession(
            id: id, planId: nil,
            startedAt: Date(timeIntervalSince1970: started),
            finishedAt: finished.map(Date.init(timeIntervalSince1970:)),
            exerciseEntries: [])
    }

    @Test("a finished session's length is the time from start to finish")
    func duration() {
        #expect(session(id: 1, started: 1_000, finished: 3_700).duration == 2_700)
    }

    @Test("a session in progress, or one whose times are out of order, has no length")
    func noDuration() {
        #expect(session(id: 1, started: 1_000, finished: nil).duration == nil)
        #expect(session(id: 1, started: 1_000, finished: 900).duration == nil)
    }

    @Test("history is the finished sessions, newest first, whatever order they arrive in")
    func historyOrder() {
        let sessions = [
            session(id: 1, started: 1_000, finished: 2_000),
            session(id: 4, started: 9_000, finished: nil),
            session(id: 3, started: 5_000, finished: 6_000),
            session(id: 2, started: 3_000, finished: 4_000),
        ]

        #expect(SessionHistory.finished(sessions).map(\.id) == [3, 2, 1])
    }

    @Test("sessions that started at the same moment keep a fixed order, newest id first")
    func historyTieBreak() {
        let sessions = [session(id: 1, started: 1_000, finished: 2_000), session(id: 2, started: 1_000, finished: 2_000)]

        #expect(SessionHistory.finished(sessions).map(\.id) == [2, 1])
        #expect(SessionHistory.finished(sessions.reversed()).map(\.id) == [2, 1])
    }

    @Test("the last workout is named by its plan and its day")
    func lastWorkout() throws {
        let today = CalendarDate(year: 2027, month: 1, day: 2)
        func workout(_ day: CalendarDate, planId: Int64?) throws -> WorkoutSession {
            let start = try #require(day.date())
            return WorkoutSession(id: 1, planId: planId, startedAt: start, finishedAt: start, exerciseEntries: [])
        }
        let plans = [WorkoutPlan(id: 5, name: "Push Pull Legs", daysPerWeek: 3, splitType: .fullBody, active: true, days: [])]
        let yesterday = today.adding(days: -1), lastYear = today.adding(days: -40)

        #expect(SessionHistory.lastText(
            [try workout(yesterday, planId: 5), try workout(lastYear, planId: 5)], plans: plans, today: today)
            == "Last workout: Push Pull Legs, yesterday")
        // No plan, a plan that was deleted, and plans not loaded yet.
        #expect(SessionHistory.lastText([try workout(today, planId: nil)], plans: plans, today: today) == "Last workout: today")
        #expect(SessionHistory.lastText([try workout(today, planId: 9)], plans: plans, today: today) == "Last workout: today")
        #expect(SessionHistory.lastText([try workout(today, planId: 5)], plans: nil, today: today) == "Last workout: today")
        // A date keeps its capitals.
        #expect(SessionHistory.lastText([try workout(lastYear, planId: nil)], plans: plans, today: today)
            == "Last workout: \(lastYear.relativeText(to: today))")
        #expect(SessionHistory.lastText([], plans: plans, today: today) == nil)
    }

    @Test("a full draft becomes the set to log")
    func fullDraft() throws {
        #expect(try SetDraft(weight: "102.5", reps: "8", rpe: "8.5").loggedSet()
            == LoggedSet(reps: 8, weight: Decimal(string: "102.5"), rpe: Decimal(string: "8.5")))
    }

    @Test("weight and RPE may be left empty")
    func bodyweightSet() throws {
        #expect(try SetDraft(reps: "12").loggedSet() == LoggedSet(reps: 12))
    }

    @Test("values are rounded to the scale the server stores")
    func rounds() throws {
        let set = try SetDraft(weight: "62.555", reps: "5", rpe: "7.25").loggedSet()

        #expect(set.weight == Decimal(string: "62.56"))
        #expect(set.rpe == Decimal(string: "7.3"))
    }

    @Test("reps are required and must be 1 to 1000", arguments: [("", false), ("0", false), ("1", true), ("1000", true), ("1001", false), ("8.5", false), ("abc", false)])
    func repsRule(text: String, accepted: Bool) {
        #expect(((try? SetDraft(reps: text).loggedSet()) != nil) == accepted)
    }

    @Test("every wrong field is reported")
    func reportsProblems() {
        #expect(throws: ValidationFailure(fields: [
            "reps": "Enter reps from 1 to 1000",
            "weight": "Enter a weight up to 9999.99",
            "rpe": "Enter an RPE from 1 to 10",
        ])) {
            try SetDraft(weight: "10000", reps: "", rpe: "11").loggedSet()
        }
    }

    @Test("a set with no weight or RPE leaves them out of the body")
    func encodesWithoutNulls() throws {
        let json = String(decoding: try JSONEncoder().encode(LoggedSet(reps: 12)), as: UTF8.self)

        #expect(json == #"{"reps":12}"#)
    }

    @Test("a set typed in pounds is sent in kilograms")
    func imperialSet() throws {
        let set = try SetDraft(weight: "225", reps: "5").loggedSet(units: .imperial)

        #expect(set == LoggedSet(reps: 5, weight: Decimal(string: "102.06")!))
    }

    @Test("a bodyweight set stays without a weight in either unit", arguments: [UnitsPreference.metric, .imperial])
    func bodyweightSet(units: UnitsPreference) throws {
        #expect(try SetDraft(reps: "12").loggedSet(units: units) == LoggedSet(reps: 12))
    }

    // MARK: The exercise being done

    /// A workout whose exercises 1, 2, 3 hold sets with these ids.
    private func workout(_ sets: [[Int64]]) -> WorkoutSession {
        let entries = sets.enumerated().map { index, ids in
            ExerciseEntry(
                id: Int64(index + 1), orderIndex: index,
                exercise: Exercise(id: Int64(index + 1), name: "Exercise", muscleGroup: .legs, custom: false),
                sets: ids.enumerated().map { SetEntry(id: $1, setNumber: $0 + 1, reps: 5, weight: 60, rpe: nil, completed: true) })
        }
        // The server does not promise an order.
        return WorkoutSession(id: 1, planId: 5, startedAt: Date(timeIntervalSince1970: 0), finishedAt: nil, exerciseEntries: entries.reversed())
    }

    @Test("the exercise being done moves on once it has its planned sets", arguments: [
        ([[], [], []], 1),
        ([[10], [], []], 1),
        ([[10, 11], [], []], 2),
        // Done out of order: the newest set wins, then the one that was skipped.
        ([[], [], [10]], 3),
        ([[], [11, 12], [10]], 3),
        ([[], [], [10, 11]], 1),
        // One more than planned, as after warm-up sets, brings it back.
        ([[10, 11, 12], [], []], 1),
        // All done: the last one stays.
        ([[10, 11], [12, 13], [14, 15]], 3),
    ] as [([[Int64]], Int64)])
    func currentEntry(sets: [[Int64]], expected: Int64) {
        #expect(workout(sets).currentEntryId { _ in 2 } == expected)
    }

    @Test("without a plan the exercise with the newest set stays the one being done")
    func currentEntryWithoutPlan() {
        #expect(workout([[10, 11, 12, 13], []]).currentEntryId { _ in nil } == 1)
        #expect(workout([]).currentEntryId { _ in nil } == nil)
    }

    @Test("an added exercise that has sets does not come before a planned one that was skipped")
    func currentEntryWithAnAddedOne() {
        // 1 was skipped, 2 is done to plan, 3 was added and done first.
        let workout = workout([[], [13, 14], [10, 11, 12]])
        #expect(workout.currentEntryId { $0.id == 3 ? nil : 2 } == 1)
    }
}
