import FittCore
import Foundation
import Testing
@testable import FittAPI
@testable import FittUI

@Suite("Own food form", .timeLimit(.minutes(1)))
@MainActor
struct OwnFoodFormTests {
    private let bench = FoodBench(drafts: DraftStore(
        directory: FileManager.default.temporaryDirectory.appending(path: "own-food-\(UUID().uuidString)")))

    private func makeForm(_ own: OwnFood? = nil, named name: String = "") -> OwnFoodForm {
        OwnFoodForm(food: bench.model, changing: own, named: name)
    }

    private func filled(_ name: String = "Oat bar", kcal: String = "190") -> OwnFoodForm {
        let form = makeForm()
        form.draft.name = name
        form.draft[.kcal] = kcal
        return form
    }

    nonisolated private static func stored(_ name: String = "Oat bar") -> StubResponse {
        .json(201, #"{"id":31,"ref":"mine:31","clientId":"c","name":"\#(name)","brand":null,"gtin":null,"servingLabel":null,"servingAmount":null,"servingUnit":null,"nutrients":{"kcal":190}}"#)
    }

    private func bodies(_ method: String) throws -> [NewOwnFood] {
        try bench.server.requests.filter { $0.method == method }.map { try JSONDecoder().decode(NewOwnFood.self, from: $0.body) }
    }

    @Test("a new form takes the searched words as its name, and one that was left comes back instead")
    func keeps() {
        let form = makeForm(named: "oat bar")
        #expect(form.draft.name == "Oat bar")
        #expect(!form.wasKept)
        // Nothing was typed yet, so nothing is kept.
        #expect(!makeForm().wasKept)

        form.draft[.kcal] = "190"
        let again = makeForm(named: "something else")
        #expect(!again.mayBeStored)
        #expect(again.wasKept)
        #expect(again.draft == form.draft)

        again.discard()
        #expect(!makeForm().wasKept)
    }

    @Test("a stored food comes back and its form is taken away")
    func creates() async throws {
        bench.server.respond { _ in Self.stored() }
        let form = filled()

        #expect(await form.submit()?.ref == "mine:31")
        #expect(try bodies("POST").map(\.name) == ["Oat bar"])
        #expect(!makeForm().wasKept)
        #expect(bench.felt == [.done])
        // Over is over.
        #expect(await form.submit() == nil)
        #expect(bench.sent.count == 1)
    }

    @Test("a form with something wrong in it is not sent")
    func refused() async {
        let form = makeForm()
        #expect(await form.submit() == nil)
        #expect(form.problem?.fields["name"] == "Name is required")
        #expect(bench.sent.isEmpty)
        #expect(bench.felt == [.failed])

        form.draft.name = "Oat bar"
        #expect(form.problem == nil)
    }

    @Test("a food changed after a lost answer, also after a restart, is made once and then changed")
    func changedAfterLost() async throws {
        bench.server.respond { _ in .failing(.networkConnectionLost) }
        let form = filled()
        #expect(!form.mayBeStored)
        #expect(await form.submit() == nil)

        let again = makeForm()
        #expect(again.mayBeStored)
        again.draft.name = "Oat bar, large"
        bench.server.respond { Self.stored($0.method == "PUT" ? "Oat bar, large" : "Oat bar") }

        #expect(await again.submit()?.name == "Oat bar, large")
        let made = try bodies("POST")
        #expect(made.count == 2)
        #expect(made.first == made.last)
        #expect(try bodies("PUT").map(\.name) == ["Oat bar, large"])
        #expect(bench.sent.last == "PUT my-foods/31")
        // One for the lost answer, one for the yes.
        #expect(bench.felt.count == 2)
        #expect(!makeForm().wasKept)
    }

    @Test("when the change after it fails, the next try finds the same food again")
    func changeFails() async throws {
        bench.server.respond { _ in .failing(.networkConnectionLost) }
        let form = filled()
        _ = await form.submit()
        form.draft.name = "Oat bar, large"
        bench.server.respond { $0.method == "PUT" ? .failing(.networkConnectionLost) : Self.stored() }

        #expect(await form.submit() == nil)
        #expect(form.problem != nil)
        bench.server.respond { _ in Self.stored() }
        #expect(await form.submit() != nil)
        #expect(Set(try bodies("POST").map(\.clientId)).count == 1)
        #expect(try bodies("POST").allSatisfy { $0.name == "Oat bar" })
    }

    @Test("a clear no is not remembered as stored, one that is only for now is", arguments: [(400, 0), (429, 1)])
    func noAfterLost(status: Int, puts: Int) async throws {
        let form = filled()
        bench.server.respond { _ in .failing(.networkConnectionLost) }
        _ = await form.submit()
        bench.server.respond { _ in StubResponse(status: status) }
        _ = await form.submit()

        form.draft.name = "Oat bar, large"
        bench.server.respond { _ in Self.stored() }
        #expect(await form.submit() != nil)
        #expect(try bodies("PUT").count == puts)
        #expect(try bodies("POST").last?.name == (puts == 0 ? "Oat bar, large" : "Oat bar"))
    }

    @Test("what is typed while it is out is not lost: the next try changes the food")
    func typedWhileOut() async throws {
        let form = filled()
        bench.server.respond { _ in
            var answer = Self.stored()
            answer.before = { form.draft.name = "Oat bar, large" }
            return answer
        }
        #expect(await form.submit() == nil)
        #expect(makeForm().draft.name == "Oat bar, large")

        bench.server.respond { _ in Self.stored() }
        #expect(await form.submit() != nil)
        #expect(try bodies("PUT").map(\.name) == ["Oat bar, large"])
    }

    @Test("an own food is changed in place, and its unsaved form is its own")
    func changes() async throws {
        let own = try JSONDecoder().decode(OwnFood.self, from: Data(Self.stored().body.utf8))
        let form = makeForm(own)
        form.draft[.proteinG] = "4"
        #expect(!makeForm().wasKept)
        #expect(makeForm(own).wasKept)

        bench.server.respond { _ in Self.stored() }
        #expect(await form.submit() != nil)
        #expect(bench.sent == ["PUT my-foods/31"])
        #expect(!makeForm(own).wasKept)
    }
}
