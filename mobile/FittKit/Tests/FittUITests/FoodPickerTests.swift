import FittCore
import Foundation
import Testing
@testable import FittAPI
@testable import FittUI

@Suite("Food picker", .timeLimit(.minutes(1)))
@MainActor
struct FoodPickerTests {
    private let bench = FoodBench()
    private func makePicker() -> FoodPicker { FoodPicker(food: bench.model, meal: .lunch, date: bench.today) }

    nonisolated private static func found(_ names: String...) -> StubResponse {
        let foods = names.map {
            #"{"ref":"usda:\#($0)","name":"\#($0)","brand":null,"source":"USDA","basis":"G","defaultAmount":{"quantity":100,"unit":"G","unitLabel":null},"kcalForDefault":165}"#
        }
        return .json(200, #"{"foods":[\#(foods.joined(separator: ","))]}"#)
    }

    private func names(_ results: FoodPicker.Results) -> [String]? {
        guard case .found(let foods, _) = results else { return nil }
        return foods.map(\.name)
    }

    @Test("one letter is not searched, two are, without the space around them")
    func length() async {
        bench.server.respond { _ in Self.found("rice") }
        let picker = makePicker()

        await picker.search(" r ")
        #expect(picker.results == .none)
        #expect(bench.sent.isEmpty)

        await picker.search(" ri ")
        #expect(names(picker.results) == ["rice"])
        #expect(bench.server.requests.first?.query == "q=ri&limit=25")
        // The words that were searched, for the text of an empty result.
        guard case .found(_, let words) = picker.results else { return }
        #expect(words == "ri")

        await picker.search("")
        #expect(picker.results == .none)
    }

    @Test("a search waits for the typing to stop, and one that was overtaken is never sent")
    func waits() async {
        let picked = Locked<[Duration]>([])
        let bench = FoodBench { duration in
            let isFirst = picked.withLock { $0.append(duration); return $0.count == 1 }
            // The typing goes on during the first wait, however slow this machine is.
            while isFirst, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(1)) }
        }
        bench.server.respond { _ in Self.found("rice") }
        let picker = FoodPicker(food: bench.model, meal: .lunch, date: bench.today)

        let first = Task { await picker.search("ri") }
        while picked.withLock({ $0.isEmpty }) { await Task.yield() }
        first.cancel()
        await picker.search("rice")
        await first.value

        #expect(picked.withLock { $0 } == [.milliseconds(250), .milliseconds(250)])
        #expect(bench.server.requests.compactMap(\.query) == ["q=rice&limit=25"])
    }

    @Test("an answer for an older text does not replace the newer one")
    func lateSearch() async {
        let picker = makePicker()
        bench.server.respond { request in
            guard request.query?.contains("q=rice") != true else { return Self.found("rice") }
            var old = Self.found("rib")
            old.before = { await picker.search("rice") }
            return old
        }

        await picker.search("ri")

        #expect(names(picker.results) == ["rice"])
    }

    @Test("no result and a failed search are two things")
    func emptyAndFailed() async {
        let picker = makePicker()
        bench.server.respond { _ in Self.found() }
        await picker.search("zz")
        #expect(names(picker.results) == [])

        bench.server.respond(nil)
        await picker.search("zzz")
        guard case .failed(let problem) = picker.results else {
            Issue.record("\(picker.results)")
            return
        }
        #expect(problem.isOffline)
        // A search is not something to feel.
        #expect(bench.felt.isEmpty)
    }

    @Test("the usual foods are read for the meal and the day")
    func suggestions() async {
        let picker = makePicker()
        bench.server.respond { _ in .json(200, #"{"usual":[],"recent":[{"ref":"usda:s1","name":"Rice","brand":null,"quantity":null,"unit":null,"unitLabel":null,"kcal":null}],"favorites":[]}"#) }

        await picker.loadSuggestions()

        #expect(picker.suggestions?.recent.map(\.name) == ["Rice"])
        #expect(bench.server.requests.first?.query == "meal=LUNCH&date=2027-01-01")

        bench.server.respond { _ in StubResponse(status: 500) }
        await picker.loadSuggestions()
        #expect(picker.suggestionsProblem != nil)
        #expect(picker.suggestions != nil)
    }
}
