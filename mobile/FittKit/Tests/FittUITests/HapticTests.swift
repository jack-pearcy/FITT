import FittCore
import Foundation
import SwiftUI
import Testing
@testable import FittAPI
@testable import FittUI

@Suite("Haptics")
@MainActor
struct HapticTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func settings() -> DeviceSettings {
        let name = "haptic-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return DeviceSettings(defaults: defaults)
    }

    // MARK: What each call is felt as

    /// Calls the late answer tests have no row for.
    nonisolated private static let more: [LateCall] = [
        LateCall(name: "setUnits", held: "PUT /api/users/7/identity/biometrics/units", status: 204) { await $0.setUnits(.imperial) },
        LateCall(name: "updateBiometrics", held: "POST /api/users/7/identity/onboarding/biometrics", status: 204) { model in
            var draft = BiometricsDraft()
            draft.units = .imperial
            draft.feet = "5"
            draft.inches = "10"
            draft.weight = "180"
            draft.sex = .male
            draft.activity = .active
            _ = await model.updateBiometrics(draft)
        },
        LateCall(name: "setCoachConsent, given", held: "POST /api/users/7/coach/consent", status: 204) { await $0.setCoachConsent(true) },
        LateCall(name: "deleteAccount", held: "POST /api/users/7/identity/account/delete", status: 204) {
            _ = await $0.deleteAccount(password: "correct horse battery")
        },
        LateCall(
            name: "changePassword", held: "POST /api/users/7/identity/account/password",
            body: #"{"token":"\#(makeToken(userId: 7, expiresAt: Date(timeIntervalSince1970: 1_800_007_200)))","refreshToken":"refresh-9"}"#
        ) { _ = await $0.changePassword(current: "the-old-test-password", new: "the-new-test-password") },
    ]

    /// Every call, less the two that start a workout: those need more than one
    /// answer and are tested below.
    nonisolated private static let calls: [LateCall] = {
        var seen = Set<String>()
        return (LateAnswerTests.unguarded + LateAnswerTests.guarded + LateAnswerTests.working + more)
            .filter { !$0.name.hasPrefix("start") && seen.insert($0.name).inserted }
    }()

    /// A call that is not here is silent when it works.
    nonisolated private static let felt: [String: Haptic] = [
        "logSet": .done, "editSet": .done, "editSession": .done, "addExercise": .done,
        "createExercise": .done, "createPlan": .done, "updatePlan": .done, "activatePlan": .done,
        "updateGoals": .done, "saveGoals": .done, "saveBiometrics": .done, "logWeight": .done,
        "askCoach": .done, "askCoach, failed": .failed, "setCoachConsent, given": .done,
        "setUnits": .done, "setProgressionModel": .done, "updateBiometrics": .done, "changePassword": .done,
        "deleteSet": .removed, "removeExercise": .removed, "deleteExercise": .removed,
        "deletePlan": .removed, "deleteWeight": .removed, "deleteFromHistory": .removed,
        "discardWorkout": .removed, "deleteAccount": .removed, "finishWorkout": .milestone,
    ]

    /// Reads, and the save of the notes on leaving the field. Their failure is shown and not felt.
    nonisolated private static let unasked: Set<String> = [
        "refreshOnboarding", "saveNotes", "loadMaintenanceCalories", "loadCoach", "loadNextLift",
        "loadPlans", "loadGoals", "loadWeightLog", "loadProgressionModel",
    ]

    @Test("a call that worked is felt once, as what it did", arguments: calls)
    func success(_ call: LateCall) async {
        let (model, _) = await LateAnswerTests().run(call)

        #expect(model.haptics.latest?.haptic == Self.felt[call.name])
        #expect((model.haptics.latest?.number ?? 0) == (Self.felt[call.name] == nil ? 0 : 1))
    }

    @Test("a call that failed is felt once, and only when the user asked for it", arguments: calls)
    func failure(_ call: LateCall) async {
        var refused = call
        refused.status = 500
        refused.body = ""

        let (model, _) = await LateAnswerTests().run(refused)

        let expected: Haptic? = Self.unasked.contains(call.name) ? nil : .failed
        #expect(model.haptics.latest?.haptic == expected)
        #expect((model.haptics.latest?.number ?? 0) == (expected == nil ? 0 : 1))
    }

    @Test("a set is not felt as done before the server has answered")
    func nothingBeforeTheAnswer() async {
        let call = LateAnswerTests.working.first { $0.name == "logSet" }!
        let notes = HeldNotes()

        let (model, _) = await LateAnswerTests().run(call) { model, _ in notes.state = ModelState(model) }

        #expect(notes.state != nil)
        #expect(notes.state?.felt == nil)
        #expect(model.haptics.latest?.haptic == .done)
    }

    @Test("a form that is turned down is felt, with nothing sent")
    func refusedForm() async {
        let notes = HeldNotes()
        let call = LateCall(name: "logSet", held: "POST /api/users/7/workout-sessions/13/entries/30/sets") {
            _ = await $0.logSet(SetDraft(weight: "100", reps: ""), entryId: 30)
        }

        let (model, _) = await LateAnswerTests().run(call) { _, _ in notes.hasEnded = true }

        #expect(!notes.hasEnded)
        #expect(model.haptics.latest == HapticEvents.Event(haptic: .failed, number: 1))
    }

    @Test("a session that ends because of a tap is felt as failed", arguments: calls.filter { !unasked.contains($0.name) })
    func refusedSession(_ call: LateCall) async {
        var refused = call
        refused.status = 401
        refused.body = ""

        let (model, _) = await LateAnswerTests().run(refused)

        #expect(model.phase == .signedOut)
        #expect(model.haptics.latest == HapticEvents.Event(haptic: .failed, number: 1))
    }

    @Test("an exercise made for the workout is felt once it is in the workout")
    func quietExercise() async {
        let row = LateAnswerTests.unguarded.first { $0.name == "createExercise" }!
        let call = LateCall(name: row.name, held: row.held, status: row.status, body: row.body) {
            #expect(await $0.createExercise(ExerciseDraft(name: "Landmine Press", muscleGroup: .shoulders), quiet: true) != nil)
        }

        let (model, _) = await LateAnswerTests().run(call)

        #expect(model.haptics.latest == nil)
    }

    @Test("notes that a tap is waiting for are felt when they cannot be saved")
    func notesBeforeFinish() async {
        let call = LateCall(name: "saveNotes", held: "PUT /api/users/7/workout-sessions/13/notes", status: 500) {
            _ = await $0.saveNotes("Mine", asked: true)
        }

        let (model, _) = await LateAnswerTests().run(call)

        #expect(model.haptics.latest == HapticEvents.Event(haptic: .failed, number: 1))
    }

    @Test("a wrong password is felt as failed")
    func wrongPassword() async {
        let server = StubServer()
        server.respond { _ in StubResponse(status: 401) }
        let store = InMemoryTokenStore()
        let model = AppModel(backend: server.backend(tokenStore: store), tokenStore: store)
        await model.start()

        await model.signIn(email: "a@example.com", password: "not the password")

        #expect(model.haptics.latest == HapticEvents.Event(haptic: .failed, number: 1))
    }

    // MARK: Starting a workout

    private let workout = #"{"id":13,"ownerUserId":7,"planId":null,"startedAt":"2026-11-17T05:00:00Z","finishedAt":null,"notes":null,"exerciseEntries":[]}"#

    /// A signed-in user 7. `answer` is asked first, and nil means a workout came back.
    private func signedIn(_ answer: @escaping @Sendable (RecordedRequest) -> StubResponse?) async -> AppModel {
        let server = StubServer()
        let start = start
        let workout = workout
        let store = InMemoryTokenStore(token: makeToken(userId: 7, expiresAt: start.addingTimeInterval(3600)))
        let model = AppModel(backend: server.backend(tokenStore: store), tokenStore: store, now: { start }, pause: { _ in })
        server.respond { request in
            if let answer = answer(request) { return answer }
            if request.path.hasSuffix("/onboarding/status") {
                return .json(200, #"{"biometricsComplete":true,"goalsComplete":true,"onboardingComplete":true}"#)
            }
            return .json(201, workout)
        }
        await model.start()
        return model
    }

    private func startEmptyWorkout(open: StubResponse) async -> AppModel {
        let model = await signedIn { $0.path.hasSuffix("/workout-sessions/open") ? open : nil }
        await model.startEmptyWorkout()
        return model
    }

    @Test("a start that failed is felt as failed")
    func startFailed() async {
        let model = await signedIn { $0.path.contains("/workout-sessions") ? .failing(.notConnectedToInternet) : nil }

        await model.startEmptyWorkout()

        #expect(model.activeSession == nil)
        #expect(model.haptics.latest == HapticEvents.Event(haptic: .failed, number: 1))
    }

    @Test("a workout that began without its exercises is felt as started, then as failed")
    func startedThenFailed() async {
        let model = await signedIn { request in
            if request.path.hasSuffix("/next-lift") { return .json(200, LateAnswerTests.nextLiftWithDay) }
            if request.path.hasSuffix("/workout-sessions/open") { return StubResponse(status: 204) }
            return request.path.hasSuffix("/entries") ? .failing(.notConnectedToInternet) : nil
        }
        await model.loadNextLift()

        await model.startWorkout()

        #expect(model.activeSession?.id == 13)
        #expect(model.haptics.latest == HapticEvents.Event(haptic: .failed, number: 2))
    }

    @Test("a plan that was saved and could not be made active is felt once, as failed")
    func planNotActivated() async {
        let model = await signedIn { request in
            guard request.path.hasSuffix("/workout-plans") else { return nil }
            return request.method == "POST" ? .json(201, LateAnswerTests.twoDayPlan) : StubResponse(status: 500)
        }
        var draft = PlanDraft(splitType: .fullBody)
        draft.name = "Second"

        #expect(await model.createPlan(draft))

        #expect(model.haptics.latest == HapticEvents.Event(haptic: .failed, number: 1))
    }

    @Test("a workout that began is felt as started")
    func started() async {
        let model = await startEmptyWorkout(open: StubResponse(status: 204))

        #expect(model.activeSession?.id == 13)
        #expect(model.haptics.latest == HapticEvents.Event(haptic: .started, number: 1))
    }

    @Test("a workout picked up where it was left is felt the same")
    func resumed() async {
        let model = await startEmptyWorkout(open: .json(200, workout))

        #expect(model.resumedLastStart)
        #expect(model.haptics.latest == HapticEvents.Event(haptic: .started, number: 1))
    }

    // MARK: Rest

    /// A model whose waits last until the gate opens, and a clock the test moves.
    private func restModel(_ gate: Gate, _ clock: Locked<Date>) -> AppModel {
        let store = InMemoryTokenStore()
        return AppModel(
            backend: StubServer().backend(tokenStore: store), tokenStore: store, deviceSettings: settings(),
            now: { clock.withLock { $0 } }, pause: { _ in await gate.wait() })
    }

    @Test("the end of rest is felt", arguments: [0, 1] as [TimeInterval])
    func restOver(late: TimeInterval) async {
        let gate = Gate()
        let clock = Locked(start)
        let model = restModel(gate, clock)

        model.startRest()
        #expect(model.haptics.latest == nil)
        clock.withLock { $0 = start.addingTimeInterval(120 + late) }
        gate.open()
        await model.restEndTask?.value

        #expect(model.haptics.latest == HapticEvents.Event(haptic: .timeUp, number: 1))
    }

    @Test("rest that ended while the app was away is not felt on the way back")
    func restOverInBackground() async {
        let gate = Gate()
        let clock = Locked(start)
        let model = restModel(gate, clock)

        model.startRest()
        clock.withLock { $0 = start.addingTimeInterval(300) }
        gate.open()
        await model.restEndTask?.value

        #expect(model.haptics.latest == nil)
    }

    @Test("rest that was skipped is not felt")
    func restSkipped() async {
        let gate = Gate()
        let clock = Locked(start)
        let model = restModel(gate, clock)

        model.startRest()
        let wait = model.restEndTask
        model.skipRest()
        clock.withLock { $0 = start.addingTimeInterval(120) }
        gate.open()
        await wait?.value

        #expect(wait != nil)
        #expect(model.haptics.latest == nil)
    }

    @Test("with 30 seconds more, only the new end is felt")
    func restExtended() async {
        let gate = Gate()
        let clock = Locked(start)
        let model = restModel(gate, clock)

        model.startRest()
        let first = model.restEndTask
        model.addRestTime()
        clock.withLock { $0 = start.addingTimeInterval(150) }
        gate.open()
        await first?.value
        await model.restEndTask?.value

        #expect(model.haptics.latest == HapticEvents.Event(haptic: .timeUp, number: 1))
    }

    @Test("each notch of the rest length is felt, and the end of the range is not")
    func restLength() {
        let model = restModel(Gate(), Locked(start))

        model.setRestLength(600)
        #expect(model.haptics.latest == HapticEvents.Event(haptic: .step, number: 1))

        model.setRestLength(615)
        #expect(model.restLength == 600)
        #expect(model.haptics.latest?.number == 1)
    }

    // MARK: The switch

    @Test("haptics are on until the user turns them off, and the choice is kept")
    func theSwitch() {
        let settings = settings()
        let events = HapticEvents(deviceSettings: settings)
        #expect(events.isOn)
        events.play(.done)
        #expect(events.latest?.number == 1)

        events.setOn(false)
        events.play(.failed)

        #expect(events.latest?.haptic == .done)
        #expect(events.latest?.number == 1)
        #expect(!HapticEvents(deviceSettings: settings).isOn)

        events.setOn(true)
        events.play(.step)
        #expect(events.latest == HapticEvents.Event(haptic: .step, number: 2))
        #expect(HapticEvents(deviceSettings: settings).isOn)
    }

    @Test("what happens while the app is not on screen is not kept for later")
    func inBackground() {
        let events = HapticEvents(deviceSettings: settings())
        events.isInBackground = true
        events.play(.done)
        #expect(events.latest == nil)

        events.isInBackground = false
        #expect(events.latest == nil)
        events.play(.done)
        #expect(events.latest?.number == 1)
    }

    @Test("a stepper is felt when its value moves, and not when it stays")
    func stepper() {
        let events = HapticEvents(deviceSettings: settings())
        let value = Locked(3)
        let binding = Binding(get: { value.withLock { $0 } }, set: { new in value.withLock { $0 = new } }).stepped(events)

        binding.wrappedValue = 4
        binding.wrappedValue = 4

        #expect(value.withLock { $0 } == 4)
        #expect(events.latest == HapticEvents.Event(haptic: .step, number: 1))
    }

    // MARK: The patterns

    @Test("the same haptic twice is two events")
    func twice() {
        let events = HapticEvents(deviceSettings: settings())
        events.play(.step)
        let first = events.latest
        events.play(.step)
        #expect(events.latest != first)
    }

    @Test("no two haptics share a system pattern, except that milestone falls back to done")
    func patterns() {
        let plain = Haptic.allCases.filter { $0 != .milestone }
        for (index, haptic) in plain.enumerated() {
            for other in plain.dropFirst(index + 1) {
                #expect(haptic.feedback != other.feedback, "\(haptic) and \(other)")
            }
        }
        #expect(Haptic.milestone.feedback == Haptic.done.feedback)
    }

    @Test("the milestone is three taps, each stronger than the one before")
    func milestone() throws {
        let strengths = MilestonePattern.taps.map(\.intensity)
        #expect(strengths.count == 3)
        #expect(strengths == strengths.sorted())
        #expect(Set(strengths).count == 3)
        #expect(throws: Never.self) { _ = try MilestonePattern.pattern() }
    }
}
