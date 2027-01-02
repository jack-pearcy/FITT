import FittCore
import Foundation
import Testing
@testable import FittAPI
@testable import FittUI

/// One call made by user 7 whose answer is held until that session is over.
struct LateCall: Sendable, CustomTestStringConvertible {
    let name: String
    /// The request whose answer is held, as "METHOD path".
    let held: String
    var status = 200
    var body = ""
    /// False when the call needs user 7 to have no workout open.
    var openWorkout = true
    let call: @MainActor @Sendable (AppModel) async -> Void

    var testDescription: String { name }
}

/// Holds an answer back until the test opens it.
@MainActor
final class Gate {
    private var isOpen = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { waiting.append($0) }
    }

    func open() {
        isOpen = true
        waiting.forEach { $0.resume() }
        waiting = []
    }
}

/// Everything a screen can read from the model, to compare before and after.
@MainActor
struct ModelState: Equatable {
    let phase: AppModel.Phase
    let onboarding: OnboardingStatus?
    let units: UnitsPreference
    let maintenanceCalories: Int?
    let exercises: [Exercise]?
    let activeSession: WorkoutSession?
    let pickedTrainingDay: WorkoutPlanDay?
    let history: [WorkoutSession]?
    let summary: WorkoutSummary?
    let progressionModel: ProgressionModel?
    let suggestions: [Int64: ProgressionSuggestion]
    let plans: [WorkoutPlan]?
    let nextLift: NextLift?
    let goals: Goals?
    let weightEntries: [BodyWeightEntry]?
    let weightAverage: Decimal?
    let coachStatus: CoachStatus?
    let coachRetryAt: Date?
    let coachReview: CoachReview?
    let isAskingCoach: Bool
    let coachReviewProblem: String?
    let coachProblem: CoachProblem?
    let errorMessage: String?
    let fieldErrors: [String: String]
    let isWorking: Bool
    let felt: HapticEvents.Event?

    init(_ model: AppModel) {
        phase = model.phase
        onboarding = model.onboarding
        units = model.units
        maintenanceCalories = model.maintenanceCalories
        exercises = model.exercises
        activeSession = model.activeSession
        pickedTrainingDay = model.pickedTrainingDay
        history = model.history
        summary = model.summary
        progressionModel = model.progressionModel
        suggestions = model.suggestions
        plans = model.plans
        nextLift = model.nextLift
        goals = model.goals
        weightEntries = model.weightEntries
        weightAverage = model.weightAverage
        coachStatus = model.coachStatus
        coachRetryAt = model.coachRetryAt
        coachReview = model.coachReview
        isAskingCoach = model.isAskingCoach
        coachReviewProblem = model.coachReviewProblem
        coachProblem = model.coachProblem
        errorMessage = model.errorMessage
        fieldErrors = model.fieldErrors
        isWorking = model.isWorking
        felt = model.haptics.latest
    }
}

/// What the test notes while the answer is held.
@MainActor
final class HeldNotes {
    var state: ModelState?
    var requests = 0
    var wasWorking: Bool?
    var next: Task<Void, Never>?
    var hasEnded = false
}

@Suite("Answers that land after the session ended")
@MainActor
struct LateAnswerTests {
    nonisolated private static let now = Date(timeIntervalSince1970: 1_800_000_000)

    // MARK: What the stub server holds for each user

    nonisolated private static let bench = #"{"id":1,"name":"Barbell Bench Press","muscleGroup":"CHEST","custom":false}"#
    nonisolated private static let squat = #"{"id":38,"name":"Back Squat","muscleGroup":"LEGS","custom":false}"#
    nonisolated private static let row = #"{"id":50,"name":"Barbell Row","muscleGroup":"BACK","custom":false}"#
    nonisolated private static let custom = #"{"id":71,"name":"Landmine Press","muscleGroup":"SHOULDERS","custom":true}"#
    nonisolated private static let loggedSet = #"{"id":101,"setNumber":1,"reps":8,"weight":100.00,"rpe":null,"completed":true}"#

    /// Both users have workouts 12 and 13, so an answer for one fits the other's lists.
    nonisolated private static func session(id: Int, owner: Int, finished: Bool, notes: String = "null", sets: String = loggedSet) -> String {
        let finishedAt = finished ? #""2026-11-16T06:00:00Z""# : "null"
        let startedAt = finished ? "2026-11-16T05:20:32Z" : "2026-11-17T05:00:00Z"
        let entry = #"{"id":30,"orderIndex":0,"exercise":\#(bench),"sets":[\#(sets)]}"#
        return #"{"id":\#(id),"ownerUserId":\#(owner),"planId":5,"startedAt":"\#(startedAt)","finishedAt":\#(finishedAt),"notes":\#(notes),"exerciseEntries":[\#(entry)]}"#
    }

    nonisolated static let twoDayPlan = #"{"id":5,"ownerUserId":7,"name":"Full Body","daysPerWeek":2,"splitType":"FULL_BODY","active":true,"days":[{"id":21,"orderIndex":1,"dayLabel":"Day B","exercises":[{"id":211,"orderIndex":0,"sets":3,"reps":5,"exercise":\#(squat)}]},{"id":20,"orderIndex":0,"dayLabel":"Day A","exercises":[{"id":201,"orderIndex":0,"sets":3,"reps":5,"exercise":\#(bench)}]}]}"#
    nonisolated static let nextLiftWithDay = #"{"hasActivePlan":true,"planId":5,"planName":"Full Body","daysInRotation":2,"dayNumber":1,"weekInCycle":1,"deload":false,"alreadyTrainedToday":false,"day":{"id":20,"orderIndex":0,"dayLabel":"Day A","exercises":[{"id":201,"orderIndex":0,"sets":3,"reps":5,"exercise":\#(bench)}]}}"#
    nonisolated private static let otherPlan = #"{"id":9,"ownerUserId":8,"name":"Theirs","daysPerWeek":3,"splitType":"FULL_BODY","active":true,"days":[]}"#
    nonisolated private static let otherNextLift = #"{"hasActivePlan":true,"planId":9,"planName":"Theirs","daysInRotation":0,"dayNumber":0,"weekInCycle":1,"deload":false,"alreadyTrainedToday":false,"day":null}"#

    nonisolated private static func goals(direction: String, calories: Int) -> String {
        #"{"goalDirection":"\#(direction)","targetWeightKg":null,"timelineWeeks":null,"calorieGoalMode":"AUTO","calorieGoal":\#(calories)}"#
    }

    nonisolated private static func weight(id: Int, weight: String) -> String {
        #"{"id":\#(id),"loggedAt":"2027-01-14","weight":\#(weight),"createdAt":"2026-11-16T05:20:32Z"}"#
    }

    /// User 7 has two reviews left. User 8 has none, and a time when one comes back.
    nonisolated private static func coach(first: Bool) -> String {
        #"{"available":true,"consentGranted":true,"consentVersion":1,"reviewsLeft":\#(first ? 2 : 0),"dailyLimit":5,"retryAfterSeconds":\#(first ? 0 : 600)}"#
    }

    nonisolated private static let lastReview = #"{"review":"Mine","sessionsReviewed":3,"reviewsLeft":0}"#

    /// The answer to any request that is not held. User 7 and user 8 get
    /// different data on every route, so one landing in the other's state shows.
    nonisolated private static func canned(_ request: RecordedRequest, openWorkout: Bool) -> StubResponse {
        let path = request.path
        let first = path.hasPrefix("/api/users/7/")
        guard request.method == "GET" else { return StubResponse(status: 204) }
        if path.hasSuffix("/onboarding/status") {
            return .json(200, first
                ? #"{"biometricsComplete":false,"goalsComplete":false,"onboardingComplete":false}"#
                : #"{"biometricsComplete":true,"goalsComplete":true,"onboardingComplete":true}"#)
        }
        if path.hasSuffix("/onboarding/tdee") { return .json(200, #"{"tdee":2630}"#) }
        if path.hasSuffix("/exercises") { return .json(200, first ? "[\(bench),\(squat)]" : "[\(bench),\(row)]") }
        if path.hasSuffix("/workout-sessions/open") { return StubResponse(status: 204) }
        if path.hasSuffix("/workout-sessions") {
            let owner = first ? 7 : 8
            let notes = first ? "null" : #""Theirs""#
            var list = [session(id: 12, owner: owner, finished: true, notes: notes)]
            if openWorkout || !first { list.append(session(id: 13, owner: owner, finished: false, notes: notes, sets: "")) }
            return .json(200, "[" + list.joined(separator: ",") + "]")
        }
        if path.hasSuffix("/progression/preference") {
            return .json(200, first ? #""DOUBLE_PROGRESSION""# : #""RPE_AUTOREGULATION""#)
        }
        if path.hasSuffix("/workout-plans") { return .json(200, first ? "[\(twoDayPlan)]" : "[\(otherPlan)]") }
        if path.hasSuffix("/next-lift") { return .json(200, first ? nextLiftWithDay : otherNextLift) }
        if path.hasSuffix("/identity/goals") {
            return .json(200, first ? goals(direction: "CUT", calories: 2000) : goals(direction: "BULK", calories: 3000))
        }
        if path.hasSuffix("/weight/average") { return .json(200, first ? #"{"average":80.0}"# : #"{"average":90.0}"#) }
        if path.hasSuffix("/measurements/weight") {
            return .json(200, first ? "[\(weight(id: 3, weight: "80.0"))]" : "[\(weight(id: 3, weight: "90.0"))]")
        }
        if path.hasSuffix("/coach") { return .json(200, coach(first: first)) }
        return StubResponse(status: 404)
    }

    /// The route user 8's own held write uses in the `isWorking` tests.
    nonisolated private static let nextUserWrite = "DELETE /api/users/8/workout-plans/9"
    /// User 8's own review, held by the same gate.
    nonisolated private static let nextUserReview = "POST /api/users/8/coach/review"

    private static func loadEverything(_ model: AppModel) async {
        await model.loadExercises()
        await model.loadSessions()
        await model.loadProgressionModel()
        await model.loadPlans()
        await model.loadNextLift()
        await model.loadGoals()
        await model.loadWeightLog()
        await model.loadCoach()
    }

    /// The user signs out and another one signs in on the same phone.
    private static func switchUser(_ model: AppModel) async {
        await model.signOut()
        await model.signIn(email: "other@example.com", password: "correct horse battery")
    }

    /// Signs user 7 in with every list loaded, then makes `late`'s call. Its
    /// answer is held until `whileHeld` has run, which is where the session ends.
    func run(
        _ late: LateCall,
        gate: Gate = Gate(),
        whileHeld: @escaping @MainActor @Sendable (AppModel, StubServer) async -> Void = { _, _ in }
    ) async -> (model: AppModel, server: StubServer) {
        let server = StubServer()
        let now = Self.now
        let store = InMemoryTokenStore(token: makeToken(userId: 7, expiresAt: now.addingTimeInterval(3600)), refreshToken: "refresh-7")
        let model = AppModel(backend: server.backend(tokenStore: store), tokenStore: store, now: { now })
        let other = makeToken(userId: 8, expiresAt: now.addingTimeInterval(3600))
        // Only the call under test is held, not the same route during the setup.
        let armed = Locked(false)
        server.respond { request in
            let call = "\(request.method) \(request.path)"
            if request.path.hasSuffix("/auth/logout") { return StubResponse(status: 204) }
            if request.path.hasSuffix("/auth/refresh") { return StubResponse(status: 401) }
            if request.path.hasSuffix("/auth/login") { return .json(200, #"{"token":"\#(other)","refreshToken":"refresh-8"}"#) }
            if call == Self.nextUserWrite {
                var answer = StubResponse(status: 204)
                answer.before = { await gate.wait() }
                return answer
            }
            if call == Self.nextUserReview {
                var answer = StubResponse.json(200, #"{"review":"Theirs","sessionsReviewed":1,"reviewsLeft":0}"#)
                answer.before = { await gate.wait() }
                return answer
            }
            let hold = call == late.held && armed.withLock { isArmed in
                defer { isArmed = false }
                return isArmed
            }
            guard hold else { return Self.canned(request, openWorkout: late.openWorkout) }
            var answer = late.body.isEmpty ? StubResponse(status: late.status) : .json(late.status, late.body)
            answer.before = { await whileHeld(model, server) }
            return answer
        }
        await model.start()
        await Self.loadEverything(model)
        armed.withLock { $0 = true }

        await late.call(model)

        return (model, server)
    }

    // MARK: The calls

    nonisolated private static let addExercise = LateCall(
        name: "addExercise", held: "POST /api/users/7/workout-sessions/13/entries",
        body: session(id: 13, owner: 7, finished: false, sets: "")
    ) { model in
        guard let squat = model.exercises?.first(where: { $0.id == 38 }) else { return }
        await model.addExercise(squat)
    }

    nonisolated private static let removeExercise = LateCall(
        name: "removeExercise", held: "DELETE /api/users/7/workout-sessions/13/entries/30",
        body: session(id: 13, owner: 7, finished: false, sets: "")
    ) { await $0.removeExercise(entryId: 30) }

    nonisolated private static let finishWorkout = LateCall(
        name: "finishWorkout", held: "POST /api/users/7/workout-sessions/13/finish",
        body: session(id: 13, owner: 7, finished: true)
    ) { await $0.finishWorkout() }

    nonisolated private static let createExercise = LateCall(
        name: "createExercise", held: "POST /api/users/7/exercises", status: 201, body: custom
    ) { _ = await $0.createExercise(ExerciseDraft(name: "Landmine Press", muscleGroup: .shoulders)) }

    /// Calls that had no check of their own before this suite was written.
    nonisolated static let unguarded: [LateCall] = [
        LateCall(
            name: "editSet", held: "PUT /api/users/7/workout-sessions/12/entries/30/sets/101",
            body: session(id: 12, owner: 7, finished: true)
        ) { _ = await $0.editSet(SetDraft(weight: "102.5", reps: "10"), setId: 101, entryId: 30, sessionId: 12) },
        LateCall(
            name: "editSession", held: "PATCH /api/users/7/workout-sessions/12",
            body: session(id: 12, owner: 7, finished: true)
        ) { model in
            let started = now.addingTimeInterval(-7200)
            _ = await model.editSession(12, startedAt: started, finishedAt: started.addingTimeInterval(3600), notes: "Mine")
        },
        createExercise,
        LateCall(name: "deleteExercise", held: "DELETE /api/users/7/exercises/1", status: 204) {
            await $0.deleteExercise(1)
        },
        LateCall(name: "setProgressionModel", held: "PUT /api/users/7/progression/preference", status: 204) {
            await $0.setProgressionModel(.linearPeriodization)
        },
        finishWorkout,
        LateCall(name: "discardWorkout", held: "DELETE /api/users/7/workout-sessions/13", status: 204) {
            await $0.discardWorkout()
        },
        LateCall(name: "deleteFromHistory", held: "DELETE /api/users/7/workout-sessions/12", status: 204) {
            _ = await $0.deleteFromHistory(12)
        },
        LateCall(
            name: "startWorkout with a picked day", held: "GET /api/users/7/workout-sessions/open", status: 204,
            openWorkout: false
        ) { await $0.startWorkout(dayIndex: 1) },
        LateCall(name: "activatePlan", held: "POST /api/users/7/workout-plans/5/activate", body: twoDayPlan) {
            await $0.activatePlan(5)
        },
        LateCall(name: "updatePlan", held: "PUT /api/users/7/workout-plans/5", status: 204) { model in
            var draft = PlanDraft(splitType: .fullBody)
            draft.name = "Renamed"
            _ = await model.updatePlan(5, with: draft)
        },
        LateCall(name: "deletePlan", held: "DELETE /api/users/7/workout-plans/5", status: 204) {
            _ = await $0.deletePlan(5)
        },
        LateCall(name: "createPlan", held: "POST /api/users/7/workout-plans", status: 201, body: twoDayPlan) { model in
            var draft = PlanDraft(splitType: .fullBody)
            draft.name = "Second"
            _ = await model.createPlan(draft)
        },
        LateCall(name: "updateGoals", held: "POST /api/users/7/identity/goals", status: 204) { model in
            var draft = GoalsDraft()
            draft.direction = .bulk
            _ = await model.updateGoals(draft)
        },
        LateCall(
            name: "logWeight", held: "POST /api/users/7/measurements/weight", status: 201, body: weight(id: 4, weight: "81.0")
        ) { _ = await $0.logWeight(BodyWeightDraft(date: CalendarDate(now), weight: "81")) },
        LateCall(name: "deleteWeight", held: "DELETE /api/users/7/measurements/weight/3", status: 204) {
            await $0.deleteWeight(3)
        },
        LateCall(name: "saveBiometrics", held: "POST /api/users/7/identity/onboarding/biometrics", status: 204) { model in
            var draft = BiometricsDraft()
            draft.units = .imperial
            draft.feet = "5"
            draft.inches = "10"
            draft.weight = "180"
            draft.sex = .male
            draft.activity = .active
            await model.saveBiometrics(draft)
        },
        LateCall(name: "saveGoals", held: "POST /api/users/7/identity/goals", status: 204) { model in
            var draft = GoalsDraft()
            draft.direction = .cut
            await model.saveGoals(draft)
        },
        LateCall(
            name: "loadMaintenanceCalories", held: "GET /api/users/7/identity/onboarding/tdee", body: #"{"tdee":2630}"#
        ) { await $0.loadMaintenanceCalories() },
        LateCall(
            name: "refreshOnboarding", held: "GET /api/users/7/identity/onboarding/status",
            body: #"{"biometricsComplete":true,"goalsComplete":false,"onboardingComplete":false,"unitsPreference":"IMPERIAL"}"#
        ) { await $0.refreshOnboarding() },
        LateCall(name: "loadCoach", held: "GET /api/users/7/coach", body: coach(first: true)) { await $0.loadCoach() },
        LateCall(name: "setCoachConsent", held: "DELETE /api/users/7/coach/consent", status: 204) {
            await $0.setCoachConsent(false)
        },
        // The last review of the day: the call goes on to read the status.
        LateCall(name: "askCoach", held: "POST /api/users/7/coach/review", body: lastReview) { await $0.askCoach() },
        LateCall(name: "askCoach, failed", held: "POST /api/users/7/coach/review", status: 500) { await $0.askCoach() },
    ]

    /// Calls that had a check of their own, with no test that failed without it.
    /// Each answer is user 7's data, which differs from what user 8 loaded.
    nonisolated static let guarded: [LateCall] = [
        LateCall(
            name: "deleteSet", held: "DELETE /api/users/7/workout-sessions/13/entries/30/sets/101",
            body: session(id: 13, owner: 7, finished: false, sets: "")
        ) { await $0.deleteSet(101, entryId: 30) },
        LateCall(
            name: "saveNotes", held: "PUT /api/users/7/workout-sessions/13/notes",
            body: session(id: 13, owner: 7, finished: false, notes: #""Mine""#, sets: "")
        ) { _ = await $0.saveNotes("Mine") },
        addExercise,
        removeExercise,
        LateCall(name: "loadNextLift", held: "GET /api/users/7/next-lift", body: nextLiftWithDay) {
            await $0.loadNextLift()
        },
        LateCall(name: "loadPlans", held: "GET /api/users/7/workout-plans", body: "[\(twoDayPlan)]") {
            await $0.loadPlans()
        },
        LateCall(
            name: "loadGoals", held: "GET /api/users/7/identity/goals", body: goals(direction: "CUT", calories: 2000)
        ) { await $0.loadGoals() },
        // The average is the second of the two requests, so nothing follows the held one.
        LateCall(
            name: "loadWeightLog", held: "GET /api/users/7/measurements/weight/average", body: #"{"average":80.0}"#
        ) { await $0.loadWeightLog() },
        LateCall(
            name: "loadProgressionModel", held: "GET /api/users/7/progression/preference", body: #""DOUBLE_PROGRESSION""#
        ) { await $0.loadProgressionModel() },
    ]

    /// Calls that set `isWorking` and reset it when they end.
    nonisolated static let working: [LateCall] = [
        LateCall(
            name: "startEmptyWorkout", held: "GET /api/users/7/workout-sessions/open", status: 204, openWorkout: false
        ) { await $0.startEmptyWorkout() },
        LateCall(
            name: "logSet", held: "POST /api/users/7/workout-sessions/13/entries/30/sets",
            body: session(id: 13, owner: 7, finished: false)
        ) { _ = await $0.logSet(SetDraft(weight: "100", reps: "8"), entryId: 30) },
        addExercise,
        removeExercise,
        finishWorkout,
        createExercise,
    ]

    // MARK: Tests

    @Test("an answer for the old account changes nothing for the user who signed in next", arguments: unguarded)
    func lateAnswerAfterNewSignIn(_ late: LateCall) async {
        let notes = HeldNotes()

        let (model, server) = await run(late) { model, server in
            // User 7's answer is held while user 8 signs in and loads every list.
            await Self.switchUser(model)
            await Self.loadEverything(model)
            notes.state = ModelState(model)
            notes.requests = server.requests.count
        }

        let before = notes.state
        #expect(before?.phase == .signedIn(userId: 8))
        #expect(before?.history?.map(\.id) == [12])
        #expect(before?.activeSession?.id == 13)
        // Nothing user 8 sees has changed.
        #expect(ModelState(model) == before)
        // The old call sends nothing more, for either user.
        #expect(server.requests.dropFirst(notes.requests).map { "\($0.method) \($0.path)" } == [])
    }

    @Test("a late failure, or a late save of the workout, is not felt by the next user", arguments: unguarded + guarded + working)
    func lateAnswerIsNotFelt(_ late: LateCall) async {
        var failing = late
        failing.status = 500
        failing.body = ""
        for call in [late, failing] {
            let (model, _) = await run(call) { model, _ in await Self.switchUser(model) }
            #expect(model.phase == .signedIn(userId: 8))
            #expect(model.haptics.latest == nil, "status \(call.status)")
        }
    }

    @Test("an answer for the old account does not replace what the next user loaded", arguments: guarded)
    func lateAnswerLeavesLoadedDataAlone(_ late: LateCall) async {
        let notes = HeldNotes()

        let (model, server) = await run(late) { model, server in
            // User 7's answer is held while user 8 signs in and loads every list.
            await Self.switchUser(model)
            await Self.loadEverything(model)
            notes.state = ModelState(model)
            notes.requests = server.requests.count
        }

        let before = notes.state
        #expect(before?.phase == .signedIn(userId: 8))
        // The held call was made, so its answer did arrive late.
        #expect(server.requests.contains { "\($0.method) \($0.path)" == late.held })
        // Each property a held call writes still holds user 8's data.
        #expect(model.activeSession?.id == 13)
        #expect(model.activeSession?.notes == "Theirs")
        #expect(model.nextLift?.planId == 9)
        #expect(model.plans?.map(\.id) == [9])
        #expect(model.goals?.goalDirection == .bulk)
        #expect(model.goals?.calorieGoal == 3000)
        #expect(model.weightEntries?.map(\.weight) == [90])
        #expect(model.weightAverage == 90)
        #expect(model.progressionModel == .rpeAutoregulation)
        // Nothing else user 8 sees has changed.
        #expect(ModelState(model) == before)
        // The old call sends nothing more, for either user.
        #expect(server.requests.dropFirst(notes.requests).map { "\($0.method) \($0.path)" } == [])
    }

    @Test("a call from the old session does not end the next session's work in progress", arguments: working)
    func staleCallLeavesIsWorkingAlone(_ late: LateCall) async {
        let notes = HeldNotes()
        let gate = Gate()

        let (model, _) = await run(late, gate: gate) { model, server in
            await Self.switchUser(model)
            // User 8 starts a write of their own, which stays out past the old answer.
            notes.next = Task { _ = await model.deletePlan(9) }
            while !server.requests.contains(where: { "\($0.method) \($0.path)" == Self.nextUserWrite }) {
                await Task.yield()
            }
        }

        #expect(model.phase == .signedIn(userId: 8))
        #expect(model.isWorking)

        gate.open()
        await notes.next?.value

        #expect(!model.isWorking)
    }

    @Test("a review from the old session does not end the wait of the next user's own review")
    func staleReviewLeavesTheNextOneAlone() async {
        let notes = HeldNotes()
        let gate = Gate()
        let late = LateCall(name: "askCoach", held: "POST /api/users/7/coach/review", body: Self.lastReview) { await $0.askCoach() }

        let (model, _) = await run(late, gate: gate) { model, server in
            await Self.switchUser(model)
            await model.loadCoach()
            notes.next = Task {
                await model.askCoach()
                notes.hasEnded = true
            }
            // Stops as well when the review ends without being sent, which the checks below then show.
            while !notes.hasEnded, !server.requests.contains(where: { "\($0.method) \($0.path)" == Self.nextUserReview }) {
                await Task.yield()
            }
        }

        #expect(model.phase == .signedIn(userId: 8))
        #expect(model.isAskingCoach)
        #expect(model.coachReview == nil)

        gate.open()
        await notes.next?.value

        #expect(!model.isAskingCoach)
        #expect(model.coachReview?.review == "Theirs")
    }

    @Test("sign-out ends the work in progress, so a call still out cannot block the sign-in screen", arguments: working)
    func signOutClearsIsWorking(_ late: LateCall) async {
        let notes = HeldNotes()

        let (model, _) = await run(late) { model, _ in
            await model.signOut()
            notes.wasWorking = model.isWorking
        }

        #expect(model.phase == .signedOut)
        #expect(notes.wasWorking == false)
        #expect(!model.isWorking)
    }

    @Test("a new token pair that lands after sign-out is logged out on the server")
    func latePasswordPairIsLoggedOut() async {
        let server = StubServer()
        let now = Self.now
        let newToken = makeToken(userId: 10, expiresAt: now.addingTimeInterval(7200))
        let store = InMemoryTokenStore(token: makeToken(userId: 10, expiresAt: now.addingTimeInterval(3600)), refreshToken: "refresh-1")
        let model = AppModel(backend: server.backend(tokenStore: store), tokenStore: store, now: { now })
        server.respond { request in
            if request.path.hasSuffix("/auth/logout") { return StubResponse(status: 204) }
            guard request.path.hasSuffix("/account/password") else {
                return .json(200, #"{"biometricsComplete":true,"goalsComplete":true,"onboardingComplete":true}"#)
            }
            var answer = StubResponse.json(200, #"{"token":"\#(newToken)","refreshToken":"refresh-2"}"#)
            // The new pair is held until the user has signed out.
            answer.before = { await model.signOut() }
            return answer
        }
        await model.start()

        let changed = await model.changePassword(current: "the-old-test-password", new: "the-new-test-password")

        #expect(!changed)
        #expect(model.phase == .signedOut)
        #expect(store.read() == nil)
        // Sign-out ended the old login. The pair that arrived too late is ended as well.
        let ended = server.requests.filter { $0.path.hasSuffix("/auth/logout") }
            .map { try? JSONSerialization.jsonObject(with: $0.body) as? [String: String] }
        #expect(ended == [["refreshToken": "refresh-1"], ["refreshToken": "refresh-2"]])
    }
}
