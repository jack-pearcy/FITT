import FittCore
import Foundation
import Testing
@testable import FittAPI
@testable import FittUI

@Suite("Food week model", .timeLimit(.minutes(1)))
@MainActor
struct FoodWeekModelTests {
    private let bench = FoodBench()
    private func makeWeek() -> FoodWeekModel { FoodWeekModel(food: bench.model) }

    /// The seven days that were asked for, each with the same calories.
    nonisolated private static func answer(to request: RecordedRequest) -> StubResponse {
        let last = CalendarDate(iso: String(request.query?.suffix(10) ?? ""))!
        let days = (0..<7).map {
            #"{"date":"\#(last.adding(days: $0 - 6).iso)","kcal":2000,"proteinG":null,"carbsG":null,"fatG":null,"goalKcal":2400}"#
        }
        return .json(200, #"{"days":[\#(days.joined(separator: ","))],"averages":{"kcal":2000},"daysLogged":7}"#)
    }

    private var asked: [String] { bench.server.requests.compactMap(\.query) }

    @Test("it opens on the seven days up to today, and goes back and on a week at a time")
    func steps() async {
        bench.server.respond { Self.answer(to: $0) }
        let week = makeWeek()
        #expect(week.title == "Last 7 days")
        #expect(!week.canGoForward)
        week.step(forward: true)
        #expect(bench.felt.isEmpty)

        await week.load()
        #expect(!week.isStale)
        week.step(forward: false)
        #expect(week.isStale)
        #expect(week.week != nil)
        await week.load()
        #expect(!week.isStale)
        week.step(forward: true)
        #expect(!week.canGoForward)

        #expect(asked == ["from=2026-12-26&to=2027-01-01", "from=2026-12-19&to=2026-12-25"])
        #expect(bench.felt == [.step, .step])
    }

    @Test("an answer for seven days that were left is not shown")
    func late() async {
        let week = makeWeek()
        bench.server.respond { request in
            var answer = Self.answer(to: request)
            if request.query?.hasSuffix("2027-01-01") == true { answer.before = { week.step(forward: false) } }
            return answer
        }

        await week.load()
        #expect(week.week == nil)
        await week.load()
        #expect(week.week?.days.last?.date == CalendarDate(year: 2026, month: 12, day: 25))
    }

    @Test("a failed read keeps what is there and says why, until the next one works")
    func fails() async {
        bench.server.respond { Self.answer(to: $0) }
        let week = makeWeek()
        await week.load()
        bench.server.respond { _ in StubResponse(status: 500) }
        await week.load()
        #expect(week.week != nil)
        #expect(week.problem != nil)
        bench.server.respond { Self.answer(to: $0) }
        await week.load()
        #expect(week.problem == nil)
    }

    @Test("the days that were asked for are not read as the ones that failed to come")
    func failsOnStep() async {
        bench.server.respond { Self.answer(to: $0) }
        let week = makeWeek()
        await week.load()
        week.step(forward: false)
        bench.server.respond { _ in .failing(.notConnectedToInternet) }
        await week.load()
        #expect(week.isStale)
        #expect(week.problem?.isOffline == true)
    }

    @Test("a food that is stored meanwhile is a reason to read again")
    func stored() async {
        bench.server.respond { $0.method == "POST" ? FoodBench.stored(FoodBench.entry(5)) : Self.answer(to: $0) }
        let week = makeWeek()
        let before = week.reading
        await week.load()
        #expect(week.reading == before)
        _ = await bench.model.add(bench.grams(100))
        #expect(week.reading != before)
    }

    @Test("a day under the finger is felt once, and lifting it is not")
    func touch() async {
        bench.server.respond { Self.answer(to: $0) }
        let week = makeWeek()
        await week.load()

        week.touch(bench.today)
        week.touch(bench.today)
        #expect(week.touched?.date == bench.today)
        #expect(bench.felt == [.step])
        week.touch(bench.today.adding(days: -1))
        week.touch(nil)
        #expect(week.touched == nil)
        #expect(bench.felt == [.step, .step])

        // Days that are on their way out are not read.
        week.step(forward: false)
        week.touch(bench.today)
        #expect(week.touched == nil)
    }

    @Test("a delete that was still waiting for Undo is sent before the week is read")
    func afterDelete() async {
        let bench = FoodBench { _ in try? await Task.sleep(for: .seconds(30)) }
        bench.server.respond { request in
            switch (request.method, request.path.hasSuffix("summary")) {
            case ("DELETE", _): StubResponse(status: 204)
            case (_, true): Self.answer(to: request)
            default: FoodBench.day(FoodBench.entry(5))
            }
        }
        await bench.model.load()
        guard let entry = bench.model.day?.meals.flatMap(\.entries).first else {
            Issue.record("No entry")
            return
        }
        bench.model.delete(entry)

        await FoodWeekModel(food: bench.model).load()

        #expect(bench.sent.suffix(2) == ["DELETE diary/entries/5", "GET diary/summary"])
    }
}
