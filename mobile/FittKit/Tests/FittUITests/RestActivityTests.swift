import FittCore
import Foundation
import Testing
@testable import FittAPI
@testable import FittUI

/// Records what the model asks of the Lock Screen countdown.
@MainActor
final class FakeRestActivities: RestActivities {
    /// The countdown shown now, if any, and the exercise beside it.
    private(set) var shown: RestTimer?
    private(set) var exercise: String?
    private(set) var showCount = 0
    private(set) var endCount = 0

    func show(_ timer: RestTimer, exercise: String?) {
        shown = timer
        self.exercise = exercise
        showCount += 1
    }

    func end() {
        shown = nil
        exercise = nil
        endCount += 1
    }
}

@Suite("Rest countdown on the Lock Screen")
@MainActor
struct RestActivityTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private let bench = #"{"id":1,"name":"Barbell Bench Press","muscleGroup":"CHEST","custom":false}"#

    private func session(sets: String = "", finished: Bool = false) -> String {
        let finishedAt = finished ? #""2026-11-16T06:00:00Z""# : "null"
        let entry = #"{"id":30,"orderIndex":0,"exercise":\#(bench),"sets":[\#(sets)]}"#
        return #"{"id":12,"ownerUserId":7,"planId":5,"startedAt":"2026-11-16T05:20:32Z","finishedAt":\#(finishedAt),"notes":null,"exerciseEntries":[\#(entry)]}"#
    }

    private func setJSON(id: Int, number: Int) -> String {
        #"{"id":\#(id),"setNumber":\#(number),"reps":8,"weight":100.00,"rpe":null,"completed":true}"#
    }

    private func defaults() -> UserDefaults {
        let name = "rest-activity-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    /// A signed-in user 7 with workout 12 open, and a clock the test moves.
    private func workoutModel(
        _ server: StubServer,
        activities: FakeRestActivities,
        alerts: FakeRestAlerts = FakeRestAlerts(),
        clock: Locked<Date>
    ) async -> AppModel {
        server.respond { _ in
            .json(200, #"{"biometricsComplete":true,"goalsComplete":true,"onboardingComplete":true}"#)
        }
        let store = InMemoryTokenStore(token: makeToken(userId: 7, expiresAt: start.addingTimeInterval(3600)))
        let model = AppModel(
            backend: server.backend(tokenStore: store), tokenStore: store,
            restAlerts: alerts, restActivities: activities,
            deviceSettings: DeviceSettings(defaults: defaults()),
            now: { clock.withLock { $0 } })
        await model.start()
        let open = session()
        server.respond { _ in .json(200, "[\(open)]") }
        await model.loadActiveSession()
        return model
    }

    private func logSet(_ model: AppModel, _ server: StubServer, sets: String) async -> Bool {
        let updated = session(sets: sets)
        server.respond { _ in .json(200, updated) }
        let saved = await model.logSet(SetDraft(weight: "100", reps: "8"), entryId: 30)
        await model.restAlertTask?.value
        return saved
    }

    @Test("a logged set shows the countdown with the exercise beside it")
    func startsWithRest() async {
        let server = StubServer()
        let activities = FakeRestActivities()
        let model = await workoutModel(server, activities: activities, clock: Locked(start))

        #expect(await logSet(model, server, sets: setJSON(id: 101, number: 1)))

        #expect(activities.shown?.endsAt == start.addingTimeInterval(120))
        #expect(activities.exercise == "Barbell Bench Press")
    }

    @Test("+30 s moves the countdown, keeping the exercise")
    func addTimeUpdates() async {
        let server = StubServer()
        let activities = FakeRestActivities()
        let clock = Locked(start)
        let model = await workoutModel(server, activities: activities, clock: clock)
        _ = await logSet(model, server, sets: setJSON(id: 101, number: 1))
        clock.withLock { $0 = start.addingTimeInterval(10) }

        model.addRestTime()

        #expect(activities.shown?.endsAt == start.addingTimeInterval(150))
        #expect(activities.exercise == "Barbell Bench Press")
        #expect(activities.showCount == 2)
        #expect(activities.endCount == 0)
    }

    @Test("Skip takes the countdown away")
    func skipEnds() async {
        let server = StubServer()
        let activities = FakeRestActivities()
        let model = await workoutModel(server, activities: activities, clock: Locked(start))
        _ = await logSet(model, server, sets: setJSON(id: 101, number: 1))

        model.skipRest()

        #expect(activities.shown == nil)
        #expect(activities.endCount == 1)
    }

    @Test("the next set replaces the countdown with a fresh one")
    func nextSetReplaces() async {
        let server = StubServer()
        let activities = FakeRestActivities()
        let clock = Locked(start)
        let model = await workoutModel(server, activities: activities, clock: clock)
        _ = await logSet(model, server, sets: setJSON(id: 101, number: 1))
        clock.withLock { $0 = start.addingTimeInterval(200) }

        _ = await logSet(model, server, sets: setJSON(id: 101, number: 1) + "," + setJSON(id: 102, number: 2))

        #expect(activities.shown?.endsAt == start.addingTimeInterval(320))
        #expect(activities.showCount == 2)
    }

    @Test("finishing the workout takes the countdown away")
    func finishEnds() async {
        let server = StubServer()
        let activities = FakeRestActivities()
        let model = await workoutModel(server, activities: activities, clock: Locked(start))
        _ = await logSet(model, server, sets: setJSON(id: 101, number: 1))
        let finished = session(sets: setJSON(id: 101, number: 1), finished: true)
        server.respond { request in
            request.path.hasSuffix("/finish") ? .json(200, finished) : StubResponse(status: 500)
        }

        await model.finishWorkout()

        #expect(model.activeSession == nil)
        #expect(activities.shown == nil)
    }

    @Test("signing out takes the countdown away")
    func signOutEnds() async {
        let server = StubServer()
        let activities = FakeRestActivities()
        let model = await workoutModel(server, activities: activities, clock: Locked(start))
        _ = await logSet(model, server, sets: setJSON(id: 101, number: 1))
        server.respond { _ in StubResponse(status: 204) }

        await model.signOut()

        #expect(activities.shown == nil)
    }

    @Test("with notifications turned down, the countdown still shows beside the in-app timer")
    func alertsDeniedStillShows() async {
        let server = StubServer()
        let activities = FakeRestActivities()
        let alerts = FakeRestAlerts()
        alerts.allowed = false
        let model = await workoutModel(server, activities: activities, alerts: alerts, clock: Locked(start))

        _ = await logSet(model, server, sets: setJSON(id: 101, number: 1))

        #expect(model.restTimer != nil)
        #expect(alerts.pending == nil)
        #expect(activities.shown != nil)
    }
}
