import FittCore
import Foundation
import Testing
@testable import FittAPI
@testable import FittUI

// The limit turns a wait for something that never comes into a failure.
@Suite("Food model", .timeLimit(.minutes(1)))
@MainActor
struct FoodModelTests {
    /// Noon, so the day is the same whatever the time zone of the test machine.
    nonisolated private static let noon = CalendarDate(year: 2027, month: 1, day: 1).date()!.addingTimeInterval(12 * 3600)
    private let newYear = CalendarDate(year: 2027, month: 1, day: 1)

    private let server = StubServer()
    private let haptics = HapticEvents()
    private let clock = Locked(noon)
    /// Holds every wait for Undo until the test opens it.
    private let undoTime = Opening()
    private let waits = Locked<[Duration]>([])

    @MainActor
    final class Opening { var isOpen = false }

    private func makeModel() -> FoodModel {
        let clock = clock, waits = waits
        let model = FoodModel(
            backend: server.backend(tokenStore: InMemoryTokenStore(token: "stored")), haptics: haptics,
            now: { clock.withLock { $0 } }, pause: { [weak undoTime] duration in
                waits.withLock { $0.append(duration) }
                // Ends with the test too, which lets go of `undoTime`.
                while await undoTime?.isOpen == false, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(1)) }
            })
        model.begin(userId: 7)
        return model
    }

    /// A day with one lunch per id. The name says which day and user it came from.
    nonisolated private static func day(_ iso: String, ids: [Int], user: Int = 7) -> StubResponse {
        let entries = ids.map {
            #"{"id":\#($0),"clientId":"c\#($0)","date":"\#(iso)","meal":"LUNCH","foodRef":"usda:s1","name":"Banana \#($0) of \#(user)","brand":null,"quantity":1,"unit":"MEASURE","unitLabel":"1 medium","basis":"G","basisAmount":118,"nutrients":{"kcal":100},"estimated":false}"#
        }.joined(separator: ",")
        let totals = #"{"count":\#(ids.count),"nutrients":{"kcal":\#(ids.count * 100)},"known":{"kcal":\#(ids.count)}}"#
        return .json(200, #"{"date":"\#(iso)","goal":{"kcal":2000},"totals":\#(totals),"remaining":{"kcal":\#(2000 - ids.count * 100)},"meals":[{"meal":"LUNCH","entries":[\#(entries)],"totals":\#(totals)}]}"#)
    }

    /// Reads answer with entries 1 and 2 on any day. A delete answers with `status`.
    private func serve(delete status: Int = 204) {
        server.respond { request in
            guard request.method == "GET" else { return StubResponse(status: status) }
            return Self.day(String(request.path.suffix(10)), ids: [1, 2])
        }
    }

    private var sent: [String] { server.requests.map { "\($0.method) \($0.path.replacing("/api/users/7/nutrition/diary/", with: ""))" } }
    private func ids(_ day: DiaryDay?) -> [Int64]? { day?.meals.flatMap(\.entries).map(\.id) }

    // MARK: Days

    @Test("it opens on today and reads that day")
    func opens() async {
        serve()
        let model = makeModel()

        #expect(model.date == newYear)
        #expect(model.day == nil)
        await model.load()

        #expect(model.day?.date == newYear)
        #expect(model.day == model.todaysDay)
        #expect(sent == ["GET days/2027-01-01"])
        #expect(haptics.latest == nil)
    }

    @Test("a step shows the next day, is felt as a notch, and remembers which way it went")
    func steps() async {
        serve()
        let model = makeModel()
        await model.load()

        model.step(forward: false)

        #expect(model.date.iso == "2026-12-31")
        #expect(!model.movedForward)
        #expect(model.day == nil)
        // The card on Today stays on today.
        #expect(model.todaysDay?.date == newYear)
        #expect(haptics.latest == HapticEvents.Event(haptic: .step, number: 1))

        model.showToday()
        #expect(model.date == newYear)
        #expect(model.movedForward)
        // Already there, so nothing moves and nothing is felt.
        model.showToday()
        #expect(haptics.latest?.number == 2)

        // Opened from the card on Today: the screen moves and nothing is felt.
        model.step(forward: true)
        model.showToday(felt: false)
        #expect(model.date == newYear)
        #expect(haptics.latest?.number == 3)
    }

    @Test("it stops where the server does, a year ahead")
    func stops() {
        let model = makeModel()
        for _ in 0..<400 { model.step(forward: true) }

        #expect(model.date == newYear.adding(days: 365))
        #expect(!model.canGoForward)
        #expect(model.canGoBack)
    }

    @Test("it stops at the first day the server takes")
    func stopsInThePast() {
        let model = makeModel()
        for _ in 0..<10_000 { model.step(forward: false) }

        #expect(model.date == CalendarDate(year: 2000, month: 1, day: 1))
        #expect(!model.canGoBack)
    }

    @Test("a read cancelled with its screen says nothing")
    func cancelledRead() async {
        server.respond(nil)
        let model = makeModel()

        let task = Task { await model.load() }
        task.cancel()
        await task.value

        #expect(model.problem == nil)
        #expect(model.day == nil)
    }

    @Test("a server without food says so in words, and a later try shows the day")
    func noFoodYet() async {
        server.respond { _ in .json(404, #"{"status":404,"detail":"No static resource api/users/7/nutrition/diary/days/2027-01-01."}"#) }
        let model = makeModel()
        await model.load()
        #expect(model.problem == FoodProblem(message: "Food is not ready yet. Try again later."))

        serve()
        await model.load()
        #expect(model.problem == nil)
        #expect(ids(model.day) == [1, 2])
    }

    @Test("the problem of one day is not shown on the next one, by a step or after midnight")
    func problemStaysBehind() async {
        let model = makeModel()
        server.respond(nil)
        await model.load()
        #expect(model.problem != nil)
        model.step(forward: false)
        #expect(model.problem == nil)

        model.showToday()
        await model.load()
        #expect(model.problem != nil)
        clock.withLock { $0 = Self.noon.addingTimeInterval(86_400) }
        model.refreshToday()
        #expect(model.problem == nil)
    }

    @Test("an answer for the day before does not show as the day on screen")
    func lateDay() async {
        let model = makeModel()
        server.respond { request in
            var answer = Self.day("2027-01-01", ids: [1])
            answer.before = { model.step(forward: true) }
            return answer
        }

        await model.load()

        #expect(model.date.iso == "2027-01-02")
        #expect(model.day == nil)
        #expect(model.todaysDay?.date == newYear)
    }

    @Test("a day that failed after the user moved on says nothing on the next one")
    func lateFailure() async {
        let model = makeModel()
        server.respond { _ in
            var answer = StubResponse(status: 500)
            answer.before = { model.step(forward: true) }
            return answer
        }

        await model.load()

        #expect(model.problem == nil)
    }

    @Test("a failed read is said and not felt, and a later one clears it")
    func failedRead() async {
        let model = makeModel()
        server.respond(nil)
        await model.load()
        #expect(model.problem?.isOffline == true)
        #expect(haptics.latest == nil)

        serve()
        await model.load()
        #expect(model.problem == nil)
        #expect(model.day != nil)
    }

    @Test("after midnight a screen on today moves to the new day")
    func midnight() async {
        serve()
        let model = makeModel()
        await model.load()
        model.refreshToday()
        #expect(model.date == newYear)

        clock.withLock { $0 = Self.noon.addingTimeInterval(86_400) }
        model.refreshToday()

        #expect(model.today.iso == "2027-01-02")
        #expect(model.date.iso == "2027-01-02")
        #expect(model.todaysDay == nil)
        // The user did not ask for it, so it is not felt.
        #expect(haptics.latest == nil)
    }

    @Test("after midnight a screen on another day stays there")
    func midnightElsewhere() {
        let model = makeModel()
        model.step(forward: false)
        clock.withLock { $0 = Self.noon.addingTimeInterval(86_400) }

        model.refreshToday()

        #expect(model.today.iso == "2027-01-02")
        #expect(model.date.iso == "2026-12-31")
    }

    // MARK: Delete and Undo

    /// A model with entries 1 and 2 loaded and entry 1 just deleted.
    private func deleting(status: Int = 204) async throws -> (model: FoodModel, entry: DiaryEntry) {
        serve(delete: status)
        let model = makeModel()
        await model.load()
        let entry = try #require(model.day?.meals.first?.entries.first)
        model.delete(entry)
        return (model, entry)
    }

    @Test("a deleted entry leaves the day at once, and nothing is sent while Undo is offered")
    func deletes() async throws {
        let (model, entry) = try await deleting()

        #expect(ids(model.day) == [2])
        #expect(model.day?.remaining.kcal == 1900)
        #expect(model.undoable == entry)
        #expect(sent == ["GET days/2027-01-01"])
        #expect(haptics.latest == nil)
    }

    @Test("Undo is offered for 5 seconds, and for longer with VoiceOver", arguments: [(false, 5), (true, 15)])
    func undoLasts(voiceOver: Bool, seconds: Int) async throws {
        serve()
        let model = makeModel()
        await model.load()

        model.delete(try #require(model.day?.meals.first?.entries.first), voiceOver: voiceOver)
        while waits.withLock({ $0.isEmpty }) { try await Task.sleep(for: .milliseconds(1)) }

        #expect(waits.withLock { $0 } == [.seconds(seconds)])
    }

    @Test("when the time is up the delete is sent, and felt once the server has answered")
    func sendsInTime() async throws {
        let (model, _) = try await deleting()
        let timer = try #require(model.undoTimer)

        undoTime.isOpen = true
        await timer.value

        #expect(model.undoable == nil)
        #expect(ids(model.day) == [2])
        #expect(sent == ["GET days/2027-01-01", "DELETE entries/1"])
        #expect(haptics.latest == HapticEvents.Event(haptic: .removed, number: 1))
    }

    @Test("Undo brings the entry back and sends nothing, then or later")
    func undoes() async throws {
        let (model, _) = try await deleting()
        let timer = try #require(model.undoTimer)

        model.undoDelete()
        undoTime.isOpen = true
        await timer.value

        #expect(ids(model.day) == [1, 2])
        #expect(model.undoable == nil)
        #expect(sent == ["GET days/2027-01-01"])
        #expect(haptics.latest == HapticEvents.Event(haptic: .done, number: 1))
    }

    @Test("leaving the screen sends it once, and the timer that was still running does not send it again")
    func sendsOnLeaving() async throws {
        let (model, _) = try await deleting()
        let timer = try #require(model.undoTimer)

        await model.sendDelete()?.value
        #expect(model.sendDelete() == nil)
        undoTime.isOpen = true
        await timer.value

        #expect(sent.filter { $0.hasPrefix("DELETE") } == ["DELETE entries/1"])
    }

    @Test("a second delete makes the first one final")
    func secondDelete() async throws {
        let (model, _) = try await deleting()
        let second = try #require(model.day?.meals.first?.entries.first)

        model.delete(second)
        await model.sending?.value

        #expect(model.undoable?.id == 2)
        #expect(ids(model.day) == [])
        #expect(sent == ["GET days/2027-01-01", "DELETE entries/1"])
    }

    @Test("going to another day makes a delete final")
    func stepSends() async throws {
        let (model, _) = try await deleting()

        model.step(forward: true)
        await model.sending?.value

        #expect(model.undoable == nil)
        #expect(sent == ["GET days/2027-01-01", "DELETE entries/1"])
    }

    @Test("a new day after midnight makes a delete final")
    func midnightSends() async throws {
        let (model, _) = try await deleting()

        clock.withLock { $0 = Self.noon.addingTimeInterval(86_400) }
        model.refreshToday()
        await model.sending?.value

        #expect(model.undoable == nil)
        #expect(sent == ["GET days/2027-01-01", "DELETE entries/1"])
    }

    @Test("a refused delete brings the entry back and says which one")
    func refusedDelete() async throws {
        let (model, _) = try await deleting(status: 500)

        await model.sendDelete()?.value

        #expect(ids(model.day) == [1, 2])
        #expect(model.deleteProblem == "Banana 1 of 7 was not deleted. The server gave an unexpected answer. Try again.")
        #expect(haptics.latest == HapticEvents.Event(haptic: .failed, number: 1))
        // Neither a reload nor another day wipes it before it was read.
        await model.load()
        model.step(forward: true)
        #expect(model.deleteProblem != nil)

        model.closeDeleteProblem()
        #expect(model.deleteProblem == nil)
    }

    @Test("the next delete takes the message of the last one away")
    func nextDeleteClears() async throws {
        let (model, entry) = try await deleting(status: 500)
        await model.sendDelete()?.value
        #expect(model.deleteProblem != nil)

        model.delete(entry)

        #expect(model.deleteProblem == nil)
    }

    @Test("an entry that is already gone counts as deleted")
    func alreadyGone() async throws {
        let (model, _) = try await deleting(status: 404)

        await model.sendDelete()?.value

        #expect(ids(model.day) == [2])
        #expect(model.deleteProblem == nil)
        #expect(haptics.latest?.haptic == .removed)
    }

    @Test("a 409 whose second try finds the entry gone counts as deleted")
    func conflictThenGone() async throws {
        let (model, _) = try await deleting()
        let tries = Locked(0)
        server.respond { _ in
            StubResponse(status: tries.withLock { $0 += 1; return $0 } == 1 ? 409 : 404)
        }

        await model.sendDelete()?.value

        #expect(tries.withLock { $0 } == 2)
        #expect(ids(model.day) == [2])
        #expect(model.deleteProblem == nil)
        #expect(haptics.latest?.haptic == .removed)
    }

    @Test("a 409 is sent once more, and no more than that")
    func conflict() async throws {
        let (model, _) = try await deleting(status: 409)

        await model.sendDelete()?.value

        #expect(sent.filter { $0.hasPrefix("DELETE") }.count == 2)
        #expect(ids(model.day) == [1, 2])
        #expect(haptics.latest?.haptic == .failed)
    }

    @Test("a read that still has the entry does not bring it back")
    func staleRead() async throws {
        let (model, _) = try await deleting()
        await model.sendDelete()?.value

        await model.load()

        #expect(ids(model.day) == [2])
    }

    // MARK: Session

    @Test("signing out empties it and drops a delete that was not sent")
    func ends() async throws {
        let (model, _) = try await deleting()
        let timer = try #require(model.undoTimer)

        model.end()
        undoTime.isOpen = true
        await timer.value

        #expect(model.day == nil)
        #expect(model.undoable == nil)
        #expect(model.sendDelete() == nil)
        await model.load()
        #expect(sent == ["GET days/2027-01-01"])
    }

    @Test("the next user starts on today, not on the day the last one looked at")
    func endsOnToday() {
        let model = makeModel()
        model.step(forward: false)

        model.begin(userId: 8)

        #expect(model.date == newYear)
    }

    @Test("a day read for the user before never shows for the next one", arguments: [200, 500, 401])
    func lateSession(status: Int) async {
        let model = makeModel()
        let refused = Locked(false)
        model.sessionRefused = { refused.withLock { $0 = true } }
        server.respond { _ in
            var answer = status == 200 ? Self.day("2027-01-01", ids: [1]) : StubResponse(status: status)
            answer.before = { model.begin(userId: 8) }
            return answer
        }

        await model.load()

        #expect(model.day == nil)
        #expect(model.problem == nil)
        #expect(refused.withLock { !$0 })
    }

    @Test("a delete that fails for the user before says nothing to the next one", arguments: [204, 500, 401])
    func lateDelete(status: Int) async throws {
        let (model, _) = try await deleting()
        let refused = Locked(false)
        model.sessionRefused = { refused.withLock { $0 = true } }
        server.respond { _ in
            var answer = StubResponse(status: status)
            answer.before = { model.begin(userId: 8) }
            return answer
        }

        await model.sendDelete()?.value

        #expect(model.deleteProblem == nil)
        #expect(haptics.latest == nil)
        #expect(refused.withLock { !$0 })
    }

    @Test("a refused session is passed on, and felt when the user had asked for something")
    func refusedSession() async throws {
        let (model, _) = try await deleting()
        let refused = Locked(0)
        model.sessionRefused = { refused.withLock { $0 += 1 } }
        server.respond { _ in StubResponse(status: 401) }

        await model.load()
        #expect(refused.withLock { $0 } == 1)
        #expect(model.problem == nil)
        #expect(haptics.latest == nil)

        await model.sendDelete()?.value
        #expect(refused.withLock { $0 } == 2)
        #expect(model.deleteProblem == nil)
        #expect(haptics.latest?.haptic == .failed)
    }
}
