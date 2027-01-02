import FittCore
import Foundation
import Testing
@testable import FittAPI
@testable import FittUI

@Suite("Meal form", .timeLimit(.minutes(1)))
@MainActor
struct MealFormTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "meal-form-\(UUID().uuidString)")
    private let bench: FoodBench

    init() { bench = FoodBench(drafts: DraftStore(directory: folder)) }

    private func makeForm(kcal: String = "") -> MealForm {
        var typed = MealDraft.QuickAdd()
        typed.kcal = kcal
        return MealForm(
            food: bench.model, draft: MealDraft(.quickAdd(typed), meal: .lunch, date: bench.today), meal: .lunch, date: bench.today)
    }

    private func type(_ kcal: String, in form: MealForm) {
        var typed = MealDraft.QuickAdd()
        typed.kcal = kcal
        form.draft.content = .quickAdd(typed)
    }

    private var kept: MealDraft? { bench.model.savedDraft(for: .lunch, on: bench.today) }

    @Test("nothing is kept before something is typed, every change after that is")
    func keeps() {
        let form = makeForm()
        #expect(kept == nil)

        type("350", in: form)
        #expect(kept == form.draft)
        // Found again where it was opened, also when its meal was changed.
        form.draft.meal = .dinner
        #expect(kept?.meal == .dinner)

        form.discard()
        #expect(kept == nil)
        type("360", in: form)
        #expect(kept == nil)
    }

    @Test("a stored form is taken away, and says so once")
    func submits() async {
        bench.server.respond { _ in FoodBench.stored(FoodBench.entry(5)) }
        let form = makeForm()
        type("350", in: form)

        #expect(await form.submit())
        #expect(kept == nil)
        #expect(bench.felt == [.done])
        #expect(await form.submit() == false)
        #expect(bench.sent.count == 1)
    }

    @Test("a form with something wrong in it is not sent, and typing takes the message away")
    func refused() async {
        let form = makeForm()

        #expect(await form.submit() == false)
        #expect(form.problem?.fields == ["nutrients.kcal": "Calories are required"])
        #expect(bench.sent.isEmpty)
        #expect(bench.felt == [.failed])

        type("3", in: form)
        #expect(form.problem == nil)
    }

    @Test("everything that is wrong is said, in the order of the form")
    func lines() {
        let fields = ["nutrients.kcal": "No calories", "other": "Other", "name": "No name", "nutrients.fatG": "No fat"]
        #expect(FoodProblem(message: "No calories", fields: fields).lines == ["No name", "No calories", "No fat", "Other"])
        #expect(FoodProblem(message: "No signal").lines == ["No signal"])
    }

    @Test("after a lost answer the form stays, and a new one opened from what was kept logs it once")
    func lostAnswer() async throws {
        bench.server.respond { _ in .failing(.networkConnectionLost) }
        let form = makeForm()
        type("350", in: form)

        #expect(await form.submit() == false)
        #expect(form.problem?.isOffline == true)
        #expect(!form.isSending)
        let left = try #require(kept)
        #expect(left.unanswered != nil)

        bench.server.respond { _ in FoodBench.stored(FoodBench.entry(5)) }
        let again = MealForm(food: bench.model, draft: left, meal: .lunch, date: bench.today)
        #expect(await again.submit())
        let posted = try bench.posted()
        #expect(posted.count == 2)
        #expect(posted.first == posted.last)
    }

    @Test("what is out is kept with the form before the answer, and taken off it after a clear no")
    func keepsWhileOut() async {
        let form = makeForm()
        type("350", in: form)
        let model = bench.model, today = bench.today
        let out = Locked<MealDraft?>(nil)
        bench.server.respond { _ in
            var answer = StubResponse(status: 400)
            answer.before = { out.withLock { $0 = model.savedDraft(for: .lunch, on: today) } }
            return answer
        }

        #expect(await form.submit() == false)

        #expect(out.withLock { $0?.unanswered } != nil)
        #expect(kept != nil)
        #expect(kept?.unanswered == nil)
    }

    @Test("a second tap while it is out sends nothing")
    func doubleTap() async {
        let form = makeForm(kcal: "350")
        let second = Locked<[Bool]>([])
        bench.server.respond { _ in
            var answer = FoodBench.stored(FoodBench.entry(5))
            answer.before = {
                let sent = await form.submit()
                second.withLock { $0.append(sent) }
            }
            return answer
        }

        #expect(await form.submit())
        #expect(second.withLock { $0 } == [false])
        #expect(bench.sent.count == 1)
    }

    @Test("what is typed while it is out is not lost: the form stays, and the next try changes the entry")
    func typedWhileOut() async throws {
        let form = makeForm()
        type("350", in: form)
        bench.server.respond { _ in
            var answer = FoodBench.stored(FoodBench.entry(5))
            answer.before = { type("400", in: form) }
            return answer
        }

        #expect(await form.submit() == false)
        #expect(kept == form.draft)

        bench.server.respond { $0.method == "PUT" ? .json(200, FoodBench.entry(5)) : FoodBench.stored(FoodBench.entry(5)) }
        #expect(await form.submit())
        #expect(Set(try bench.posted().map(\.clientId)).count == 1)
        #expect(try bench.change().nutrients?.kcal == 400)
        #expect(kept == nil)
    }

    @Test("the day does not move on under an open form, and does when it closes")
    func midnight() {
        let clock = Locked(FoodBench.noon)
        let model = FoodModel(
            backend: bench.server.backend(), haptics: bench.haptics, now: { clock.withLock { $0 } }, pause: { _ in })
        model.isAdding = true
        clock.withLock { $0 = FoodBench.noon.addingTimeInterval(86_400) }

        model.refreshToday()
        #expect(model.date == bench.today)

        model.isAdding = false
        #expect(model.date == bench.today.adding(days: 1))
    }
}
