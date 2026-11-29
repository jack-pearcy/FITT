import FittCore
import Foundation
import Testing
@testable import FittAPI
@testable import FittUI

@Suite("Editing a logged workout")
@MainActor
struct HistoryEditTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private let bench = #"{"id":1,"name":"Barbell Bench Press","muscleGroup":"CHEST","custom":false}"#

    private func setJSON(reps: Int = 8, weight: String = "100.00", rpe: String = "null") -> String {
        #"{"id":101,"setNumber":1,"reps":\#(reps),"weight":\#(weight),"rpe":\#(rpe),"completed":true}"#
    }

    private func session(id: Int = 12, started: String = "2026-11-16T05:20:32Z", finished: String? = "2026-11-16T06:00:00Z",
                         notes: String = "null", set: String? = nil) -> String {
        let finishedAt = finished.map { #""\#($0)""# } ?? "null"
        let entry = #"{"id":30,"orderIndex":0,"exercise":\#(bench),"sets":[\#(set ?? setJSON())]}"#
        return #"{"id":\#(id),"ownerUserId":7,"planId":5,"startedAt":"\#(started)","finishedAt":\#(finishedAt),"notes":\#(notes),"exerciseEntries":[\#(entry)]}"#
    }

    /// A signed-in user 7 with finished workout 12 in the history, and optionally
    /// workout 13 still open.
    private func historyModel(_ server: StubServer, imperial: Bool = false, openWorkout: Bool = false) async -> AppModel {
        let units = imperial ? #","unitsPreference":"IMPERIAL""# : ""
        server.respond { _ in
            .json(200, #"{"biometricsComplete":true,"goalsComplete":true,"onboardingComplete":true\#(units)}"#)
        }
        let store = InMemoryTokenStore(token: makeToken(userId: 7, expiresAt: start.addingTimeInterval(3600)))
        let model = AppModel(backend: server.backend(tokenStore: store), tokenStore: store, now: { [start] in start })
        await model.start()
        var list = [session()]
        if openWorkout { list.append(session(id: 13, started: "2026-11-17T05:00:00Z", finished: nil)) }
        let sessions = "[" + list.joined(separator: ",") + "]"
        server.respond { _ in .json(200, sessions) }
        await model.loadSessions()
        return model
    }

    private func lastBody(_ server: StubServer, method: String) throws -> String {
        let request = try #require(server.requests.last { $0.method == method })
        return try #require(String(data: request.body, encoding: .utf8))
    }

    // MARK: Sets

    @Test("an edited set is sent to the set's route and History shows the answer")
    func editSetSaves() async throws {
        let server = StubServer()
        let model = await historyModel(server)
        let updated = session(set: setJSON(reps: 10, weight: "102.50"))
        server.respond { _ in .json(200, updated) }

        let saved = await model.editSet(SetDraft(weight: "102.5", reps: "10"), setId: 101, entryId: 30, sessionId: 12)

        #expect(saved)
        let request = try #require(server.requests.last)
        #expect(request.method == "PUT")
        #expect(request.path == "/api/users/7/workout-sessions/12/entries/30/sets/101")
        #expect(model.history?.first?.orderedEntries.first?.orderedSets.first?.reps == 10)
        #expect(model.history?.first?.orderedEntries.first?.orderedSets.first?.weight == Decimal(string: "102.50"))
    }

    @Test("a weight typed in pounds is sent in kilograms")
    func editSetInPounds() async throws {
        let server = StubServer()
        let model = await historyModel(server, imperial: true)
        let updated = session()
        server.respond { _ in .json(200, updated) }

        #expect(await model.editSet(SetDraft(weight: "225", reps: "8"), setId: 101, entryId: 30, sessionId: 12))

        #expect(try lastBody(server, method: "PUT").contains(#""weight":102.06"#))
    }

    @Test("a weight left as shown in pounds keeps the stored kilograms")
    func untouchedWeightKeepsKilograms() async throws {
        let server = StubServer()
        let model = await historyModel(server, imperial: true)
        let stored = SetEntry(id: 101, setNumber: 1, reps: 8, weight: Decimal(string: "100.00"), rpe: nil, completed: true)
        var draft = SetDraft(editing: stored, units: .imperial)
        #expect(draft.weight == "220.5")
        draft.reps = "9"
        let updated = session()
        server.respond { _ in .json(200, updated) }

        #expect(await model.editSet(draft, setId: 101, entryId: 30, sessionId: 12))

        #expect(try lastBody(server, method: "PUT").contains(#""weight":100"#))
    }

    @Test("an empty weight and RPE are sent as null, which clears them")
    func clearsWeightAndRpe() async throws {
        let server = StubServer()
        let model = await historyModel(server)
        let updated = session(set: setJSON(weight: "null"))
        server.respond { _ in .json(200, updated) }

        #expect(await model.editSet(SetDraft(weight: "", reps: "12", rpe: ""), setId: 101, entryId: 30, sessionId: 12))

        let body = try lastBody(server, method: "PUT")
        #expect(body.contains(#""weight":null"#))
        #expect(body.contains(#""rpe":null"#))
    }

    @Test("numbers the form refuses are shown under their field and nothing is sent")
    func refusedLocally() async {
        let server = StubServer()
        let model = await historyModel(server)
        let before = server.requests.count

        #expect(await model.editSet(SetDraft(weight: "80", reps: "", rpe: "11"), setId: 101, entryId: 30, sessionId: 12) == false)

        #expect(model.fieldErrors["reps"] != nil)
        #expect(model.fieldErrors["rpe"] != nil)
        #expect(server.requests.count == before)
    }

    @Test("a field the server refuses is shown under that field and History stays as it was")
    func serverRefusesSet() async {
        let server = StubServer()
        let model = await historyModel(server)
        server.respond { _ in
            .json(400, #"{"status":400,"detail":"Validation failed","properties":{"errors":{"reps":"Reps must be 1000 or fewer"}}}"#)
        }

        #expect(await model.editSet(SetDraft(weight: "100", reps: "999"), setId: 101, entryId: 30, sessionId: 12) == false)

        #expect(model.fieldErrors["reps"] == "Reps must be 1000 or fewer")
        #expect(model.history?.first?.orderedEntries.first?.orderedSets.first?.reps == 8)
    }

    @Test("with no connection the edit is not saved and the screen says so")
    func editSetOffline() async {
        let server = StubServer()
        let model = await historyModel(server)
        server.respond(nil)

        #expect(await model.editSet(SetDraft(weight: "100", reps: "9"), setId: 101, entryId: 30, sessionId: 12) == false)

        #expect(model.isOffline)
        #expect(model.errorMessage == "Cannot reach the server. Check the connection.")
        #expect(model.history?.first?.orderedEntries.first?.orderedSets.first?.reps == 8)
    }

    // MARK: Times and notes

    @Test("new times and notes are sent, History shows them, and Next up is read again")
    func editSessionSaves() async throws {
        let server = StubServer()
        let model = await historyModel(server)
        let updated = session(started: "2026-11-16T05:00:00Z", finished: "2026-11-16T06:30:00Z", notes: #""Felt strong""#)
        server.respond { request in
            request.path.hasSuffix("/next-lift")
                ? .json(200, #"{"hasActivePlan":false,"planId":null,"planName":null,"daysInRotation":0,"dayNumber":0,"weekInCycle":0,"deload":false,"alreadyTrainedToday":false,"day":null}"#)
                : .json(200, updated)
        }
        let started = try #require(ServerInstant.parse("2026-11-16T05:00:00Z"))
        let finished = try #require(ServerInstant.parse("2026-11-16T06:30:00Z"))

        #expect(await model.editSession(12, startedAt: started, finishedAt: finished, notes: "  Felt strong  "))

        let patch = try #require(server.requests.last { $0.method == "PATCH" })
        #expect(patch.path == "/api/users/7/workout-sessions/12")
        let body = try #require(try JSONSerialization.jsonObject(with: patch.body) as? [String: Any])
        #expect(body["startedAt"] as? String == "2026-11-16T05:00:00Z")
        #expect(body["finishedAt"] as? String == "2026-11-16T06:30:00Z")
        #expect(body["notes"] as? String == "Felt strong")
        #expect(model.history?.first?.notes == "Felt strong")
        #expect(model.history?.first?.duration == 5400)
        #expect(server.requests.contains { $0.path.hasSuffix("/next-lift") })
    }

    @Test("blank notes are sent as empty text, which clears them")
    func blankNotesClear() async throws {
        let edit = try SessionEdit(startedAt: start, finishedAt: start.addingTimeInterval(60), notes: "   ")
        #expect(edit.notes == "")
    }

    @Test("a finish at or before the start is shown under the finish and nothing is sent")
    func finishBeforeStart() async {
        let server = StubServer()
        let model = await historyModel(server)
        let before = server.requests.count

        #expect(await model.editSession(12, startedAt: start, finishedAt: start, notes: "") == false)

        #expect(model.fieldErrors["finishedAt"] == "The finish must be after the start")
        #expect(server.requests.count == before)
    }

    @Test("a time the server refuses is shown under its field")
    func serverRefusesTime() async {
        let server = StubServer()
        let model = await historyModel(server)
        server.respond { _ in
            .json(400, #"{"status":400,"detail":"Validation failed","properties":{"errors":{"finishedAt":"The time cannot be in the future"}}}"#)
        }

        #expect(await model.editSession(12, startedAt: start, finishedAt: start.addingTimeInterval(600), notes: "") == false)

        #expect(model.fieldErrors["finishedAt"] == "The time cannot be in the future")
    }

    @Test("the workout in progress is not edited from History")
    func openWorkoutNotEdited() async {
        let server = StubServer()
        let model = await historyModel(server, openWorkout: true)
        await model.loadActiveSession()
        #expect(model.activeSession?.id == 13)
        let before = server.requests.count

        #expect(await model.editSession(13, startedAt: start, finishedAt: start.addingTimeInterval(600), notes: "") == false)

        #expect(server.requests.count == before)
    }
}
