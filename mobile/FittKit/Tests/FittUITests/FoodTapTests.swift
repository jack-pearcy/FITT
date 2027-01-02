import FittCore
import Foundation
import Testing
@testable import FittAPI
@testable import FittUI

@Suite("Adding with one tap", .timeLimit(.minutes(1)))
@MainActor
struct FoodTapTests {
    private let bench = FoodBench()
    private var model: FoodModel { bench.model }
    private var rice: FoodTap { FoodTap(ref: "usda:s1", meal: .lunch, date: bench.today) }

    private func grams(_ quantity: Decimal) -> FoodQuantity { FoodQuantity(quantity: quantity, unit: .g) }
    private func add(_ quantity: Decimal = 100) async { await model.tap(rice, name: "Rice", amount: grams(quantity)) }

    /// Posts get this answer. The day cannot be read.
    private func posts(_ answer: StubResponse) {
        bench.server.respond { $0.method == "POST" ? answer : .failing(.notConnectedToInternet) }
    }

    @Test("a food is off while it is out, then checked, then ready for another")
    func row() async throws {
        let model = model, rice = rice
        let seen = Locked<[FoodTaps.Row?]>([])
        bench.server.respond { _ in
            var answer = FoodBench.stored(FoodBench.entry(5))
            answer.before = {
                seen.withLock { $0.append(model.taps.rows[rice]) }
                // A second tap while it is out does nothing.
                await model.tap(rice, name: "Rice", amount: FoodQuantity(quantity: 100, unit: .g))
            }
            return answer
        }

        await add()
        #expect(seen.withLock { $0 } == [.sending])
        #expect(model.taps.rows[rice] == nil)
        #expect(model.taps.lastAdded?.name == "Rice")
        #expect(bench.sent == ["POST diary/entries"])

        posts(FoodBench.stored(FoodBench.entry(6)))
        await add()
        #expect(Set(try bench.posted().map(\.clientId)).count == 2)
    }

    @Test("a tap on the check adds another, and the check of the first does not end the second")
    func tapOnCheck() async throws {
        let isOver = Locked(false)
        let bench = FoodBench { _ in
            while !isOver.withLock({ $0 }), !Task.isCancelled { try? await Task.sleep(for: .milliseconds(1)) }
        }
        let rice = FoodTap(ref: "usda:s1", meal: .lunch, date: bench.today)
        bench.server.respond { _ in FoodBench.stored(FoodBench.entry(5)) }

        let first = Task { await bench.model.tap(rice, name: "Rice", amount: grams(100)) }
        while bench.model.taps.rows[rice] != .added { await Task.yield() }
        let number = try #require(bench.model.taps.lastAdded?.number)
        let second = Task { await bench.model.tap(rice, name: "Rice", amount: grams(100)) }
        while bench.model.taps.lastAdded?.number == number { await Task.yield() }

        bench.model.taps.clearCheck(rice, number: number)
        #expect(bench.model.taps.rows[rice] == .added)

        isOver.withLock { $0 = true }
        await first.value
        await second.value
        #expect(bench.model.taps.rows[rice] == nil)
        #expect(Set(try bench.posted().map(\.clientId)).count == 2)
    }

    @Test("a tap after a lost answer sends the same entry, also from a sheet that was opened again")
    func retry() async throws {
        posts(.failing(.networkConnectionLost))
        await add()
        #expect(model.taps.problem?.message == "No answer came for Rice. Add it again: it is not logged twice.")
        #expect(model.taps.rows[rice] == nil)

        _ = FoodPicker(food: model, meal: .lunch, date: bench.today)
        posts(FoodBench.stored(FoodBench.entry(5)))
        await add()

        let posted = try bench.posted()
        #expect(posted.count == 2)
        #expect(posted.first == posted.last)
        #expect(model.taps.problem == nil)
        #expect(model.taps.unanswered.isEmpty)
    }

    @Test("a tap in another amount after a lost answer logs that amount, once")
    func otherAmount() async throws {
        posts(.failing(.networkConnectionLost))
        await add(100)

        bench.server.respond {
            $0.method == "PUT" ? .json(200, FoodBench.entry(5, quantity: 250)) : FoodBench.stored(FoodBench.entry(5, quantity: 100))
        }
        await add(250)

        #expect(try bench.posted().map(\.quantity) == [100, 100])
        #expect(Set(try bench.posted().map(\.clientId)).count == 1)
        #expect(try bench.change().quantity == 250)
    }

    @Test("an entry that turns out to be on the day shows its check, and the next tap adds another")
    func arrived() async throws {
        let isOver = Locked(false)
        let bench = FoodBench { _ in
            while !isOver.withLock({ $0 }), !Task.isCancelled { try? await Task.sleep(for: .milliseconds(1)) }
        }
        let model = bench.model, server = bench.server
        bench.server.respond { request in
            guard request.method == "GET" else { return .failing(.networkConnectionLost) }
            let id = server.requests.last { $0.method == "POST" }
                .flatMap { try? JSONDecoder().decode([String: [NewDiaryEntry]].self, from: $0.body)["entries"]?.first?.clientId }
            return FoodBench.day(FoodBench.entry(5).replacing("\"c5\"", with: "\"\(id ?? "")\""))
        }

        let first = Task { await model.tap(rice, name: "Rice", amount: grams(100)) }
        while model.taps.rows[rice] != .added { try await Task.sleep(for: .milliseconds(1)) }
        #expect(bench.ids() == [5])
        #expect(model.taps.unanswered.isEmpty)
        #expect(model.taps.problem == nil)
        #expect(model.taps.lastAdded?.name == "Rice")
        #expect(bench.haptics.latest?.haptic == .done)
        isOver.withLock { $0 = true }
        await first.value
        #expect(model.taps.rows[rice] == nil)

        server.respond { _ in FoodBench.stored(FoodBench.entry(6)) }
        await model.tap(rice, name: "Rice", amount: grams(100))
        #expect(Set(try bench.posted().map(\.clientId)).count == 2)
    }

    @Test("an entry that is on the day in an older amount is not taken for the last tap", arguments: ["POST", "PUT"])
    func arrivedInOldAmount(lost: String) async throws {
        posts(.failing(.networkConnectionLost))
        await add(100)
        let id = try #require(try bench.posted().first?.clientId)
        let stored = FoodBench.entry(5, quantity: 100).replacing("\"c5\"", with: "\"\(id)\"")
        bench.server.respond { request in
            switch request.method {
            case "GET": FoodBench.day(stored)
            case lost: .failing(.networkConnectionLost)
            default: FoodBench.stored(stored)
            }
        }

        await add(250)
        #expect(model.taps.problem != nil)
        #expect(model.taps.rows[rice] == nil)

        bench.server.respond { $0.method == "PUT" ? .json(200, FoodBench.entry(5, quantity: 250)) : FoodBench.stored(stored) }
        await add(250)
        #expect(try bench.change().quantity == 250)
        #expect(Set(try bench.posted().map(\.clientId)).count == 1)
        #expect(model.taps.problem == nil)
    }

    @Test("a no that is only for now keeps the lost entry", arguments: [429, 409])
    func forNow(status: Int) async throws {
        posts(.failing(.networkConnectionLost))
        await add()
        posts(StubResponse(status: status))
        await add()
        posts(FoodBench.stored(FoodBench.entry(5)))
        await add()

        #expect(Set(try bench.posted().map(\.clientId)).count == 1)
        #expect(model.taps.unanswered.isEmpty)
    }

    @Test("another food that is added does not take the message away")
    func twoFoods() async {
        posts(StubResponse(status: 400))
        await add()
        let message = model.taps.problem?.message
        #expect(message?.hasPrefix("Rice was not added.") == true)

        posts(FoodBench.stored(FoodBench.entry(6)))
        await model.tap(FoodTap(ref: "usda:s2", meal: .lunch, date: bench.today), name: "Egg", amount: grams(50))
        #expect(model.taps.problem?.message == message)

        model.closeAddProblem()
        #expect(model.taps.problem == nil)
    }

    @Test("the next person finds nothing of it")
    func signOut() async {
        posts(.failing(.networkConnectionLost))
        await add()
        model.end()
        #expect(model.taps.unanswered.isEmpty)
        #expect(model.taps.problem == nil)
    }
}
