import FittCore
import Foundation
import Testing
@testable import FittAPI
@testable import FittUI

@Suite("Food amount", .timeLimit(.minutes(1)))
@MainActor
struct FoodAmountModelTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "food-amount-\(UUID().uuidString)")
    private let bench: FoodBench
    private let lunch: AddFoodTarget

    init() {
        bench = FoodBench(drafts: DraftStore(directory: folder))
        lunch = AddFoodTarget(meal: .lunch, date: bench.today)
    }

    /// 130 kcal per 100 g, while its entries say 100: the food has changed since.
    nonisolated private static let rice = StubResponse.json(200, #"{"ref":"usda:s1","name":"Rice","brand":null,"source":"USDA","basis":"G","nutrients":{"kcal":130},"measures":[{"label":"1 cup","unit":"CUP","unitQuantity":1,"basisAmount":158}],"units":["G","CUP"]}"#)
    private var entry: DiaryEntry {
        DiaryEntry(
            id: 5, clientId: "c5", date: bench.today, meal: .lunch, foodRef: "usda:s1", name: "Rice", quantity: 100, unit: .g,
            basis: .grams, basisAmount: 100, nutrients: Nutrients(kcal: 100))
    }
    private func adding(_ amount: FoodQuantity? = FoodQuantity(quantity: 150, unit: .g)) -> FoodAmountModel {
        FoodAmountModel(food: bench.model, subject: .adding(ref: "usda:s1", amount: amount, to: lunch))
    }
    private func type(_ quantity: String, in form: MealForm) {
        guard case .food(var typed) = form.draft.content else { return }
        typed.quantity = quantity
        form.draft.content = .food(typed)
    }
    private func typed(_ form: MealForm?) -> String? {
        if case .food(let typed) = form?.draft.content { typed.quantity } else { nil }
    }

    @Test("a food opens in the amount of its row, and is logged in the one typed")
    func adds() async throws {
        bench.server.respond { $0.method == "GET" ? Self.rice : FoodBench.stored(FoodBench.entry(5)) }
        let model = adding()
        await model.load()
        let form = try #require(model.form)
        #expect(typed(form) == "150")
        #expect(form.nutrients?.kcal == 195)

        type("200", in: form)
        #expect(await form.submit())
        #expect(bench.sent == ["GET foods/usda:s1", "POST diary/entries"])
        #expect(try bench.posted().map(\.quantity) == [200])
        #expect(bench.model.savedDraft(of: "usda:s1", for: .lunch, on: bench.today) == nil)
    }

    @Test("a food that was left half done opens as it was, and another one does not")
    func kept() async throws {
        bench.server.respond { _ in Self.rice }
        let first = adding()
        await first.load()
        type("90", in: try #require(first.form))

        #expect(typed(adding().form) == "90")
        #expect(FoodAmountModel(food: bench.model, subject: .adding(ref: "usda:s2", amount: nil, to: lunch)).form == nil)
    }

    @Test("another food at the same meal leaves the forms that were left there alone")
    func keptApart() async throws {
        bench.server.respond { $0.method == "GET" ? Self.rice : FoodBench.stored(FoodBench.entry(5)) }
        var typed = MealDraft.QuickAdd()
        typed.kcal = "350"
        let soup = MealDraft(.quickAdd(typed), meal: .lunch, date: bench.today)
        bench.model.keepDraft(soup, for: .lunch, on: bench.today)

        let model = adding()
        await model.load()
        let form = try #require(model.form)
        type("90", in: form)
        #expect(bench.model.savedDrafts(for: .lunch, on: bench.today) == [soup, form.draft])
        #expect(await form.submit())
        #expect(bench.model.savedDrafts(for: .lunch, on: bench.today) == [soup])
    }

    @Test("a form that was left goes on with a tap on the plus that got no answer")
    func lostTapAfterForm() async throws {
        bench.server.respond { _ in Self.rice }
        let first = adding()
        await first.load()
        type("90", in: try #require(first.form))
        bench.server.respond { _ in .failing(.networkConnectionLost) }
        let tap = FoodTap(ref: "usda:s1", meal: .lunch, date: bench.today)
        await bench.model.tap(tap, name: "Rice", amount: FoodQuantity(quantity: 100, unit: .g))

        bench.server.respond { $0.method == "PUT" ? .json(200, FoodBench.entry(5, quantity: 90)) : FoodBench.stored(FoodBench.entry(5)) }
        let form = try #require(adding().form)
        #expect(typed(form) == "90")
        #expect(await form.submit())
        #expect(Set(try bench.posted().map(\.clientId)).count == 1)
        #expect(try bench.change().quantity == 90)
    }

    @Test("a tap on the plus goes on with a form that got no answer")
    func tapAfterLostForm() async throws {
        bench.server.respond { $0.method == "GET" ? Self.rice : .failing(.networkConnectionLost) }
        let model = adding()
        await model.load()
        let form = try #require(model.form)
        type("90", in: form)
        #expect(await form.submit() == false)

        bench.server.respond { $0.method == "PUT" ? .json(200, FoodBench.entry(5)) : FoodBench.stored(FoodBench.entry(5, quantity: 90)) }
        let tap = FoodTap(ref: "usda:s1", meal: .lunch, date: bench.today)
        await bench.model.tap(tap, name: "Rice", amount: FoodQuantity(quantity: 100, unit: .g))
        #expect(Set(try bench.posted().map(\.clientId)).count == 1)
        #expect(try bench.change().quantity == 100)
        #expect(bench.model.savedDrafts(for: .lunch, on: bench.today).isEmpty)
    }

    @Test("a day is read again after a lost answer, since the entry can be there")
    func lostAnswerReadsDay() async throws {
        bench.server.respond { $0.path.contains("/days/") ? FoodBench.day() : Self.rice }
        await bench.model.load()
        let model = adding()
        await model.load()
        bench.server.respond { $0.method == "GET" ? FoodBench.day(FoodBench.entry(5)) : .failing(.networkConnectionLost) }
        #expect(await model.form?.submit() == false)
        #expect(bench.ids() == [5])
        #expect(model.form?.problem?.message == "No answer came. Add it again: it is not logged twice.")
    }

    /// An entry of the day under the client id that was sent.
    private func stored(as id: String) -> StubResponse {
        FoodBench.day(FoodBench.entry(5).replacing("\"clientId\":\"c5\"", with: "\"clientId\":\"\(id)\""))
    }

    @Test("an entry that got there without an answer is done, and its form is gone")
    func arrived() async throws {
        bench.server.respond { _ in Self.rice }
        let model = adding()
        await model.load()
        let form = try #require(model.form)
        type("90", in: form)
        let day = stored(as: try form.draft.entry().clientId)
        bench.server.respond { $0.method == "GET" ? day : .failing(.networkConnectionLost) }
        #expect(await form.submit())
        #expect(form.problem == nil)
        #expect(bench.model.savedDrafts(for: .lunch, on: bench.today).isEmpty)
    }

    @Test("a form that was left is done once the day shows its entry, unless it was changed")
    func arrivedLater() async throws {
        bench.server.respond { $0.method == "GET" ? Self.rice : .failing(.networkConnectionLost) }
        let model = adding()
        await model.load()
        let form = try #require(model.form)
        type("90", in: form)
        #expect(await form.submit() == false)
        let day = stored(as: try form.draft.entry().clientId)
        bench.server.respond { _ in day }
        type("95", in: form)
        await bench.model.load()
        #expect(bench.model.savedDrafts(for: .lunch, on: bench.today).count == 1)
        type("90", in: form)
        await bench.model.load()
        #expect(bench.model.savedDrafts(for: .lunch, on: bench.today).isEmpty)
    }

    @Test("a tap on the plus that got no answer goes on in the form, and is logged once")
    func afterLostTap() async throws {
        bench.server.respond { $0.method == "GET" ? Self.rice : .failing(.networkConnectionLost) }
        let tap = FoodTap(ref: "usda:s1", meal: .lunch, date: bench.today)
        await bench.model.tap(tap, name: "Rice", amount: FoodQuantity(quantity: 100, unit: .g))
        #expect(bench.model.taps.problem != nil)

        bench.server.respond { request in
            switch request.method {
            case "GET": Self.rice
            case "PUT": .json(200, FoodBench.entry(5, quantity: 200))
            default: FoodBench.stored(FoodBench.entry(5))
            }
        }
        let model = adding()
        await model.load()
        let form = try #require(model.form)
        type("200", in: form)
        #expect(await form.submit())
        #expect(Set(try bench.posted().map(\.clientId)).count == 1)
        #expect(try bench.change().quantity == 200)

        await bench.model.confirm(tap, name: "Rice", meal: .dinner)
        #expect(bench.model.taps.problem == nil)
        #expect(bench.model.taps.unanswered.isEmpty)
        #expect(bench.model.taps.lastAdded?.meal == .dinner)
        // The check was there for a moment.
        #expect(bench.model.taps.rows.isEmpty)
    }

    @Test("a food that is gone is said, and one that cannot be read can be tried again")
    func failures() async {
        bench.server.respond { _ in .json(404, #"{"status":404,"detail":"Food not found"}"#) }
        let gone = adding()
        await gone.load()
        #expect(gone.isGone)
        #expect(gone.form == nil)

        bench.server.respond { _ in .failing(.notConnectedToInternet) }
        let model = adding()
        await model.load()
        #expect(model.problem?.isOffline == true)
        bench.server.respond { _ in Self.rice }
        await model.load()
        #expect(model.problem == nil)
        #expect(model.form != nil)
    }

    @Test("an entry shows its own numbers until the amount is another one")
    func entryNumbers() async throws {
        bench.server.respond { _ in Self.rice }
        let model = FoodAmountModel(food: bench.model, subject: .changing(entry))
        await model.load()
        let form = try #require(model.form)
        #expect(form.nutrients?.kcal == 100)
        type("200", in: form)
        #expect(form.nutrients?.kcal == 260)
        type("100", in: form)
        #expect(form.nutrients?.kcal == 100)
        // A change is not something new to go on with.
        #expect(bench.model.savedDrafts(for: .lunch, on: bench.today).isEmpty)
    }

    @Test("an entry keeps its unit when its food has lost that measure")
    func lostMeasure() async throws {
        let sliced = DiaryEntry(
            id: 5, clientId: "c5", date: bench.today, meal: .lunch, foodRef: "usda:s1", name: "Rice", quantity: 2, unit: .measure,
            unitLabel: "2 slices", basis: .grams, basisAmount: 100, nutrients: Nutrients(kcal: 100))
        bench.server.respond { $0.method == "GET" ? Self.rice : .json(200, FoodBench.entry(5, meal: "DINNER")) }
        let model = FoodAmountModel(food: bench.model, subject: .changing(sliced))
        await model.load()
        let form = try #require(model.form)
        form.draft.meal = .dinner
        #expect(await form.submit())
        #expect(form.problem == nil)
        #expect(try bench.change().quantity == 2)
    }

    @Test("an entry whose food is gone can still be changed")
    func entryWithoutFood() async throws {
        bench.server.respond { _ in StubResponse(status: 404) }
        let model = FoodAmountModel(food: bench.model, subject: .changing(entry))
        await model.load()
        #expect(typed(model.form) == "100")
        #expect(!model.isGone)
    }

    @Test("a quick add opens at once")
    func quickAdd() {
        let quick = DiaryEntry(
            id: 6, clientId: "c6", date: bench.today, meal: .lunch, foodRef: nil, name: "Quick add", quantity: 1, unit: .kcal,
            basis: .serving, basisAmount: 1, nutrients: Nutrients(kcal: 350))
        #expect(FoodAmountModel(food: bench.model, subject: .changing(quick)).form != nil)
        #expect(bench.sent.isEmpty)
    }

    private func changing() async throws -> MealForm {
        bench.server.respond { _ in Self.rice }
        let model = FoodAmountModel(food: bench.model, subject: .changing(entry))
        await model.load()
        return try #require(model.form)
    }

    @Test("a change is sent once, and nothing is sent when nothing changed")
    func changes() async throws {
        let untouched = try await changing()
        #expect(await untouched.submit())
        #expect(bench.sent == ["GET foods/usda:s1"])

        let form = try await changing()
        bench.server.respond { _ in .json(200, FoodBench.entry(5, quantity: 200)) }
        type("200", in: form)
        #expect(await form.submit())
        #expect(bench.sent.last == "PUT diary/entries/5")
        #expect(try bench.change().quantity == 200)
        #expect(bench.felt == [.done])
    }

    @Test("back to the old amount after a lost answer is a change too")
    func changedBack() async throws {
        let form = try await changing()
        bench.server.respond { _ in .failing(.networkConnectionLost) }
        type("200", in: form)
        #expect(await form.submit() == false)
        #expect(form.problem != nil)

        bench.server.respond { _ in .json(200, FoodBench.entry(5)) }
        type("100", in: form)
        #expect(await form.submit())
        #expect(try bench.change().quantity == 100)
    }

    @Test("what an entry leaves counts it once")
    func leaves() async throws {
        bench.server.respond { _ in FoodBench.day(FoodBench.entry(5), FoodBench.entry(6)) }
        await bench.model.load()
        let form = try await changing()
        #expect(form.leavesText == "Leaves 1,800 calories today")
        type("200", in: form)
        #expect(form.leavesText == "Leaves 1,640 calories today")
        type("", in: form)
        #expect(form.leavesText == nil)
        type("200", in: form)
        form.draft.date = bench.today.adding(days: 1)
        #expect(form.leavesText == nil)
    }
}
