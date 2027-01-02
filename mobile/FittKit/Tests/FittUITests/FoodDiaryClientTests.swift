import FittCore
import Foundation
import Testing
@testable import FittAPI
@testable import FittUI

@Suite("Food diary client")
struct FoodDiaryClientTests {
    private static let entryJSON = #"{"id":5,"clientId":"6f9619ff-8b86-d011-b42d-00c04fc964ff","date":"2027-01-01","meal":"LUNCH","foodRef":"usda:s1","name":"Banana","brand":null,"quantity":1.000,"unit":"MEASURE","unitLabel":"1 medium","basis":"G","basisAmount":118.000,"nutrients":{"kcal":105.020},"estimated":false}"#

    private let day = CalendarDate(year: 2027, month: 1, day: 1)
    private let server = StubServer()
    private var backend: Backend { server.backend(tokenStore: InMemoryTokenStore(token: "stored")) }

    private var sent: [String] {
        server.requests.map { "\($0.method) \($0.path)" + ($0.query.map { "?\($0)" } ?? "") }
    }

    private func banana() -> NewDiaryEntry {
        NewDiaryEntry(
            foodRef: "usda:s1", amount: FoodQuantity(quantity: 1, unit: .measure, unitLabel: "1 medium"), date: day, meal: .lunch)
    }

    @Test("a day is read by its date")
    func readsDay() async throws {
        let totals = #"{"count":0,"nutrients":{"kcal":0},"known":{"kcal":0}}"#
        server.respond { _ in
            .json(200, #"{"date":"2027-01-01","goal":{"kcal":null},"totals":\#(totals),"remaining":{"kcal":null},"meals":[{"meal":"LUNCH","entries":[\#(Self.entryJSON)],"totals":\#(totals)}]}"#)
        }

        let read = try await backend.diaryDay(day, userId: 7)

        #expect(read.meals[0].entries.map(\.name) == ["Banana"])
        #expect(read.goal.kcal == nil)
        #expect(sent == ["GET /api/users/7/nutrition/diary/days/2027-01-01"])
    }

    @Test("adding wraps the entries and reads the stored ones, for a first try and for a retry", arguments: [201, 200])
    func adds(status: Int) async throws {
        server.respond { _ in .json(status, #"{"entries":[\#(Self.entryJSON)]}"#) }
        let entry = banana()

        let stored = try await backend.addFood([entry], userId: 7)

        #expect(stored.map(\.id) == [5])
        #expect(sent == ["POST /api/users/7/nutrition/diary/entries"])
        let body = try JSONDecoder().decode([String: [NewDiaryEntry]].self, from: server.requests[0].body)
        #expect(body == ["entries": [entry]])
    }

    @Test("the same entry sent again after a lost answer carries the same client id")
    func retryKeepsTheId() async throws {
        let entry = banana()
        server.respond { _ in .failing(.networkConnectionLost) }
        await #expect(throws: BackendError.transport) { try await backend.addFood([entry], userId: 7) }
        server.respond { _ in .json(200, #"{"entries":[\#(Self.entryJSON)]}"#) }
        _ = try await backend.addFood([entry], userId: 7)

        let bodies = try server.requests.map { try JSONDecoder().decode([String: [NewDiaryEntry]].self, from: $0.body) }
        #expect(bodies == [["entries": [entry]], ["entries": [entry]]])
    }

    @Test("a refused row is named by its place in the list")
    func refusedRow() async {
        server.respond { _ in
            .json(400, #"{"status":400,"properties":{"errors":{"entries[0].unit":"This food cannot be entered in CUP"}}}"#)
        }

        await #expect(throws: BackendError.problem(
            status: 400, APIProblem(status: 400, fieldErrors: ["entries[0].unit": "This food cannot be entered in CUP"]))
        ) { try await backend.addFood([banana()], userId: 7) }
    }

    @Test("a change, a delete and a copy use their own routes")
    func changes() async throws {
        server.respond { request in
            switch request.method {
            case "PUT": .json(200, Self.entryJSON)
            case "DELETE": StubResponse(status: 204)
            default: .json(200, #"{"entries":[]}"#)
            }
        }

        let changed = try await backend.updateFood(
            DiaryEntryChange(amount: FoodQuantity(quantity: 1, unit: .cup), date: day, meal: .lunch), entryId: 5, userId: 7)
        try await backend.deleteFood(5, userId: 7)
        let copied = try await backend.copyFood(DiaryCopy(day: day, to: day), userId: 7)

        #expect(changed.id == 5)
        #expect(copied.isEmpty)
        #expect(sent == [
            "PUT /api/users/7/nutrition/diary/entries/5", "DELETE /api/users/7/nutrition/diary/entries/5",
            "POST /api/users/7/nutrition/diary/copy",
        ])
    }

    @Test("a suggestion that was never logged has no amount to add with one tap")
    func suggestions() async throws {
        server.respond { _ in
            .json(200, #"""
            {"usual":[{"ref":"usda:s1","name":"Banana","brand":null,"quantity":1,"unit":"MEASURE","unitLabel":"1 medium","kcal":105.02}],
             "recent":[],"favorites":[{"ref":"mine:2","name":"Shake","brand":null,"quantity":null,"unit":null,"unitLabel":null,"kcal":null}]}
            """#)
        }

        let found = try await backend.foodSuggestions(for: .lunch, on: day, userId: 7)

        #expect(found.usual[0].amount == FoodQuantity(quantity: 1, unit: .measure, unitLabel: "1 medium"))
        #expect(found.favorites[0].amount == nil)
        #expect(sent == ["GET /api/users/7/nutrition/diary/suggestions?meal=LUNCH&date=2027-01-01"])
    }

    @Test("a week says nothing for a day with nothing logged, which is not a day with zero")
    func week() async throws {
        server.respond { _ in
            .json(200, #"""
            {"days":[{"date":"2026-12-31","kcal":2100.5,"proteinG":150,"carbsG":null,"fatG":70,"goalKcal":2400},
                     {"date":"2027-01-01","kcal":null,"proteinG":null,"carbsG":null,"fatG":null,"goalKcal":null}],
             "averages":{"kcal":2100.5,"proteinG":150,"carbsG":null,"fatG":70},"daysLogged":1}
            """#)
        }

        let week = try await backend.foodSummary(from: CalendarDate(year: 2026, month: 12, day: 31), to: day, userId: 7)

        #expect(week.days.map(\.kcal) == [Decimal(string: "2100.5"), nil])
        #expect(week.averages.carbsG == nil)
        #expect(week.daysLogged == 1)
        #expect(sent == ["GET /api/users/7/nutrition/diary/summary?from=2026-12-31&to=2027-01-01"])
    }

    @Test("targets are read, set and put back to the suggestion, and each answers with what now counts")
    func targets() async throws {
        server.respond { request in
            request.method == "DELETE"
                ? .json(200, #"{"proteinG":null,"carbsG":null,"fatG":null,"suggested":{"proteinG":null,"carbsG":null,"fatG":null},"custom":false}"#)
                : .json(200, #"{"proteinG":180,"carbsG":250,"fatG":70,"suggested":{"proteinG":165,"carbsG":260,"fatG":71},"custom":true}"#)
        }

        let read = try await backend.foodTargets(userId: 7)
        let set = try await backend.setFoodTargets(NewFoodTargets(proteinG: 180, carbsG: 250, fatG: 70), userId: 7)
        let cleared = try await backend.clearFoodTargets(userId: 7)

        #expect(read.suggested.proteinG == 165)
        #expect(set.custom)
        #expect(!cleared.custom && cleared.proteinG == nil)
        #expect(try JSONDecoder().decode([String: Int].self, from: server.requests[1].body) == ["proteinG": 180, "carbsG": 250, "fatG": 70])
        #expect(sent == ["GET", "PUT", "DELETE"].map { "\($0) /api/users/7/nutrition/targets" })
    }
}
