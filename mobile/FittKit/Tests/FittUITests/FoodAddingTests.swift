import FittCore
import Foundation
import Testing
@testable import FittAPI
@testable import FittUI

/// A food model for user 7 on a stub server, and the answers the food tests share.
@MainActor
struct FoodBench {
    nonisolated static let noon = CalendarDate(year: 2027, month: 1, day: 1).date()!.addingTimeInterval(12 * 3600)
    let today = CalendarDate(year: 2027, month: 1, day: 1)
    let server = StubServer()
    let haptics = HapticEvents()
    let model: FoodModel

    init(drafts: DraftStore? = nil, pause: @escaping @Sendable (Duration) async -> Void = { _ in }) {
        model = FoodModel(
            backend: server.backend(tokenStore: InMemoryTokenStore(token: "stored")), haptics: haptics, drafts: drafts,
            now: { Self.noon }, pause: pause)
        model.begin(userId: 7)
    }

    nonisolated static func entry(_ id: Int, meal: String = "LUNCH", quantity: Int = 100, date: String = "2027-01-01") -> String {
        #"{"id":\#(id),"clientId":"c\#(id)","date":"\#(date)","meal":"\#(meal)","foodRef":"usda:s1","name":"Rice","brand":null,"quantity":\#(quantity),"unit":"G","unitLabel":null,"basis":"G","basisAmount":\#(quantity),"nutrients":{"kcal":\#(quantity)},"estimated":false}"#
    }

    nonisolated static func stored(_ entries: String...) -> StubResponse {
        .json(201, #"{"entries":[\#(entries.joined(separator: ","))]}"#)
    }

    /// Today with these lunches, out of a goal of 2000.
    nonisolated static func day(_ lunches: String...) -> StubResponse {
        let none = #"{"count":0,"nutrients":{"kcal":0},"known":{"kcal":0}}"#
        let meals = ["BREAKFAST", "LUNCH", "DINNER", "SNACK"].map {
            #"{"meal":"\#($0)","entries":[\#($0 == "LUNCH" ? lunches.joined(separator: ",") : "")],"totals":\#(none)}"#
        }.joined(separator: ",")
        return .json(200, #"{"date":"2027-01-01","goal":{"kcal":2000},"totals":\#(none),"remaining":{"kcal":2000},"meals":[\#(meals)]}"#)
    }

    var sent: [String] { server.requests.map { "\($0.method) \($0.path.replacing("/api/users/7/nutrition/", with: ""))" } }
    var felt: [Haptic] { haptics.latest.map { Array(repeating: $0.haptic, count: $0.number) } ?? [] }
    func ids(_ meal: Meal = .lunch) -> [Int64]? { model.day?.meals.first { $0.meal == meal }?.entries.map(\.id) }

    func grams(_ quantity: Decimal, id: UUID = UUID()) -> NewDiaryEntry {
        NewDiaryEntry(foodRef: "usda:s1", amount: FoodQuantity(quantity: quantity, unit: .g), date: today, meal: .lunch, clientId: id)
    }

    struct SentChange: Decodable {
        let quantity: Decimal?
        let nutrients: Nutrients?
        struct Nutrients: Decodable { let kcal: Decimal? }
    }

    /// What the last change sent.
    func change() throws -> SentChange {
        let body = try #require(server.requests.last { $0.method == "PUT" }?.body)
        return try JSONDecoder().decode(SentChange.self, from: body)
    }

    /// The quantity of each entry posted, and the client ids.
    func posted() throws -> [NewDiaryEntry] {
        try server.requests.filter { $0.method == "POST" }.flatMap {
            try JSONDecoder().decode([String: [NewDiaryEntry]].self, from: $0.body)["entries"] ?? []
        }
    }
}

@Suite("Adding food", .timeLimit(.minutes(1)))
@MainActor
struct FoodAddingTests {
    @Test("an added food shows on the day with the server's numbers, and is felt once")
    func adds() async {
        let bench = FoodBench()
        bench.server.respond { $0.method == "GET" ? FoodBench.day() : FoodBench.stored(FoodBench.entry(5, quantity: 150)) }
        await bench.model.load()

        let outcome = await bench.model.add(bench.grams(150))

        #expect(outcome.entry?.id == 5)
        #expect(outcome.problem == nil)
        #expect(outcome.unanswered == nil)
        #expect(bench.ids() == [5])
        #expect(bench.model.day?.remaining.kcal == 1850)
        #expect(bench.felt == [.done])
    }

    @Test("a lost answer keeps what was sent, and the next try sends the very same", arguments: [0, 500, 502])
    func lostAnswer(status: Int) async throws {
        let bench = FoodBench()
        bench.server.respond { _ in
            switch status {
            case 0: .failing(.networkConnectionLost)
            case 500: .json(500, #"{"status":500,"detail":"Something broke"}"#)
            default: StubResponse(status: status)
            }
        }
        let entry = bench.grams(150)

        let first = await bench.model.add(entry)
        #expect(first.entry == nil)
        #expect(first.problem?.isUnanswered == true)
        #expect(first.unanswered == entry)

        bench.server.respond { _ in FoodBench.stored(FoodBench.entry(5, quantity: 150)) }
        let second = await bench.model.add(entry, unanswered: first.unanswered)

        #expect(second.unanswered == nil)
        #expect(try bench.posted() == [entry, entry])
        #expect(bench.sent.contains { $0.hasPrefix("PUT") } == false)
        #expect(bench.felt.count == 2)
        #expect(bench.haptics.latest?.haptic == .done)
    }

    @Test("a form changed after a lost answer sends the old one again and then the change")
    func changedAfterLost() async throws {
        let bench = FoodBench()
        let id = UUID()
        let old = bench.grams(150, id: id), new = bench.grams(200, id: id)
        bench.server.respond { request in
            switch request.method {
            case "GET": FoodBench.day()
            case "PUT": .json(200, FoodBench.entry(5, quantity: 200))
            default: FoodBench.stored(FoodBench.entry(5, quantity: 150))
            }
        }
        await bench.model.load()

        let outcome = await bench.model.add(new, unanswered: old)

        #expect(try bench.posted() == [old])
        #expect(bench.sent.last == "PUT diary/entries/5")
        #expect(try bench.change().quantity == 200)
        #expect(outcome.entry?.quantity == 200)
        #expect(outcome.unanswered == nil)
        #expect(bench.model.day?.remaining.kcal == 1800)
        // One tap, one haptic.
        #expect(bench.felt == [.done])
    }

    @Test("when the change after it fails, what is stored shows and the next try starts over")
    func changeFails() async {
        let bench = FoodBench()
        let id = UUID()
        let old = bench.grams(150, id: id)
        bench.server.respond { request in
            switch request.method {
            case "GET": FoodBench.day()
            case "PUT": .failing(.networkConnectionLost)
            default: FoodBench.stored(FoodBench.entry(5, quantity: 150))
            }
        }
        await bench.model.load()

        let outcome = await bench.model.add(bench.grams(200, id: id), unanswered: old)

        #expect(outcome.entry?.quantity == 150)
        #expect(outcome.problem != nil)
        #expect(outcome.unanswered == old)
        #expect(bench.ids() == [5])
        #expect(bench.felt == [.failed])
    }

    @Test("when the server turns the old one down, only the new one is sent after it")
    func oldRefused() async throws {
        let bench = FoodBench()
        let id = UUID()
        let old = bench.grams(99_999, id: id), new = bench.grams(200, id: id)
        let tries = Locked(0)
        bench.server.respond { _ in
            tries.withLock { $0 += 1; return $0 } == 1
                ? .json(400, #"{"status":400,"properties":{"errors":{"entries[0].quantity":"Too much"}}}"#)
                : FoodBench.stored(FoodBench.entry(5, quantity: 200))
        }

        let outcome = await bench.model.add(new, unanswered: old)

        #expect(try bench.posted() == [old, new])
        #expect(outcome.entry?.quantity == 200)
        #expect(outcome.problem == nil)
        #expect(bench.felt == [.done])
    }

    @Test("a refused field is named as the form knows it, and nothing is kept for the next try")
    func refusedField() async {
        let bench = FoodBench()
        bench.server.respond { _ in
            .json(400, #"{"status":400,"properties":{"errors":{"entries[0].unit":"This food cannot be entered in CUP"}}}"#)
        }

        let outcome = await bench.model.add(bench.grams(1))

        #expect(outcome.problem?.fields == ["unit": "This food cannot be entered in CUP"])
        #expect(outcome.problem?.message == "This food cannot be entered in CUP")
        #expect(outcome.unanswered == nil)
        #expect(bench.felt == [.failed])
    }

    @Test("a 409 is sent once more by itself")
    func conflict() async {
        let bench = FoodBench()
        let tries = Locked(0)
        bench.server.respond { _ in
            tries.withLock { $0 += 1; return $0 } == 1 ? StubResponse(status: 409) : FoodBench.stored(FoodBench.entry(5))
        }

        let outcome = await bench.model.add(bench.grams(100))

        #expect(outcome.entry?.id == 5)
        #expect(tries.withLock { $0 } == 2)
    }

    @Test("a read that was out while a food was added is made again")
    func staleRead() async {
        let bench = FoodBench()
        let model = bench.model, entry = bench.grams(100)
        let reads = Locked(0)
        bench.server.respond { request in
            guard request.method == "GET" else { return FoodBench.stored(FoodBench.entry(5)) }
            guard reads.withLock({ $0 += 1; return $0 }) == 1 else { return FoodBench.day(FoodBench.entry(5)) }
            var old = FoodBench.day()
            old.before = { _ = await model.add(entry) }
            return old
        }

        await model.load()

        #expect(reads.withLock { $0 } == 2)
        #expect(bench.ids() == [5])
    }

    @Test("a changed entry moves to its new meal")
    func changes() async {
        let bench = FoodBench()
        bench.server.respond { request in
            request.method == "GET" ? FoodBench.day(FoodBench.entry(5)) : .json(200, FoodBench.entry(5, meal: "DINNER"))
        }
        await bench.model.load()

        _ = await bench.model.change(5, to: DiaryEntryChange(bench.grams(100)))

        #expect(bench.ids(.lunch) == [])
        #expect(bench.ids(.dinner) == [5])
        #expect(bench.felt == [.done])
    }

    @Test("a copied meal is felt once, and one with nothing in it is not felt", arguments: [[6, 7], []])
    func copies(ids: [Int]) async {
        let bench = FoodBench()
        bench.server.respond { request in
            request.method == "GET" ? FoodBench.day()
                : .json(201, #"{"entries":[\#(ids.map { FoodBench.entry($0) }.joined(separator: ","))]}"#)
        }
        await bench.model.load()

        _ = await bench.model.copy(DiaryCopy(.lunch, on: bench.today.adding(days: -1), to: .lunch, on: bench.today))

        #expect(bench.ids() == ids.map(Int64.init))
        #expect(bench.felt == (ids.isEmpty ? [] : [.done]))
    }

    @Test("an answer for the user before changes nothing for the next one", arguments: [201, 500, 401])
    func lateAnswer(status: Int) async {
        let bench = FoodBench()
        let model = bench.model
        let refused = Locked(false)
        model.sessionRefused = { refused.withLock { $0 = true } }
        bench.server.respond { _ in
            var answer = status == 201 ? FoodBench.stored(FoodBench.entry(5)) : StubResponse(status: status)
            answer.before = { model.begin(userId: 8) }
            return answer
        }

        let outcome = await model.add(bench.grams(100))

        #expect(outcome.entry == nil)
        #expect(outcome.problem == nil)
        #expect(bench.felt.isEmpty)
        #expect(refused.withLock { !$0 })
    }

    @Test("an unsaved form is kept for its user, day and meal, and taken away when told")
    func drafts() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "food-drafts-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let bench = FoodBench(drafts: DraftStore(directory: folder))
        var typed = MealDraft.QuickAdd()
        typed.kcal = "350"
        let draft = MealDraft(.quickAdd(typed), meal: .lunch, date: bench.today)

        bench.model.keepDraft(draft, for: .lunch, on: bench.today)

        #expect(bench.model.savedDraft(for: .lunch, on: bench.today) == draft)
        #expect(bench.model.savedDraft(for: .dinner, on: bench.today) == nil)
        #expect(bench.model.savedDraft(for: .lunch, on: bench.today.adding(days: 1)) == nil)
        bench.model.begin(userId: 8)
        #expect(bench.model.savedDraft(for: .lunch, on: bench.today) == nil)
        bench.model.begin(userId: 7)
        bench.model.keepDraft(nil, for: .lunch, on: bench.today)
        #expect(bench.model.savedDraft(for: .lunch, on: bench.today) == nil)
    }
}
