import FittCore
import Foundation
import Testing
@testable import FittAPI
@testable import FittUI

@Suite("Food targets", .timeLimit(.minutes(1)))
@MainActor
struct FoodTargetsTests {
    private let bench = FoodBench()
    private func makeTargets() -> FoodTargetsModel { FoodTargetsModel(food: bench.model) }

    nonisolated private static let suggested = #"{"proteinG":136,"carbsG":284,"fatG":80}"#
    nonisolated private static let none = #"{"proteinG":null,"carbsG":null,"fatG":null}"#

    nonisolated private static func answer(_ grams: (Int, Int, Int)?, suggested: String = suggested) -> StubResponse {
        let values = grams ?? (136, 284, 80)
        return .json(200, #"{"proteinG":\#(values.0),"carbsG":\#(values.1),"fatG":\#(values.2),"suggested":\#(suggested),"custom":\#(grams != nil)}"#)
    }

    private func respond(targets: StubResponse) {
        bench.server.respond { $0.path.hasSuffix("targets") ? targets : FoodBench.day() }
    }

    @Test("it starts from what holds now, and adds up what is typed as a label does")
    func starts() async {
        respond(targets: Self.answer(nil))
        await bench.model.load()
        let model = makeTargets()
        await model.load()

        #expect(model.draft?.proteinG == "136")
        #expect(model.targets?.suggestionText == "Protein 136 g, carbs 284 g, fat 80 g")
        #expect(model.draft?.sumText(goal: model.calorieGoal) == "Together 2,400 calories. Your goal is 2,000.")
        #expect(model.draft?.sumText(goal: nil) == "Together 2,400 calories.")
        model.draft?.fatG = ""
        #expect(model.draft?.sumText(goal: 2000) == nil)
    }

    @Test("without a goal or a weight there is no suggestion and nothing is guessed")
    func noSuggestion() async throws {
        let empty = #"{"proteinG":null,"carbsG":null,"fatG":null,"suggested":\#(Self.none),"custom":false}"#
        respond(targets: .json(200, empty))
        let model = makeTargets()
        await model.load()
        #expect(model.draft?.proteinG == "")
        #expect(model.targets?.suggestionText == nil)
    }

    @Test("saved targets are sent once, and the days on screen are read again")
    func saves() async throws {
        respond(targets: Self.answer(nil))
        await bench.model.load()
        let model = makeTargets()
        await model.load()
        respond(targets: Self.answer((180, 250, 70)))
        model.draft?.proteinG = "180"
        model.draft?.carbsG = "250"
        model.draft?.fatG = "70"

        #expect(await model.save())
        await model.refresh?.value
        let put = try #require(bench.server.requests.last { $0.method == "PUT" })
        #expect(try JSONDecoder().decode(NewFoodTargets.self, from: put.body) == NewFoodTargets(proteinG: 180, carbsG: 250, fatG: 70))
        #expect(bench.sent.suffix(2) == ["PUT targets", "GET diary/days/2027-01-01"])
        #expect(model.targets?.custom == true)
        #expect(bench.felt == [.done])
    }

    @Test("today is read again too when another day is open, and an older answer does not bring old targets back")
    func otherDay() async {
        let food = bench.model
        respond(targets: Self.answer((180, 250, 70)))
        await food.load()
        food.step(forward: false)
        let model = makeTargets()
        await model.load()
        let reads = Locked(0)
        bench.server.respond { request in
            guard request.path.hasSuffix("days/2026-12-31") else {
                return request.path.hasSuffix("targets") ? Self.answer((180, 250, 70)) : FoodBench.day()
            }
            var answer = FoodBench.day()
            if reads.withLock({ $0 += 1; return $0 }) == 1 { answer.before = { _ = await model.save() } }
            return answer
        }

        await food.load()
        await model.refresh?.value

        // The read that was out during the save is done again.
        #expect(reads.withLock { $0 } >= 3)
        // It can end before or after today, which is read by another task.
        let saved = bench.sent.lastIndex(of: "PUT targets") ?? bench.sent.endIndex
        #expect(bench.sent[saved...].contains("GET diary/days/2027-01-01"))
    }

    @Test("a suggestion that is saved as it stands stays a suggestion, and own numbers are always sent")
    func unchanged() async {
        respond(targets: Self.answer(nil))
        let model = makeTargets()
        await model.load()
        #expect(await model.save())
        #expect(bench.sent == ["GET targets"])

        respond(targets: Self.answer((180, 250, 70)))
        let own = makeTargets()
        await own.load()
        #expect(await own.save())
        #expect(bench.sent.contains("PUT targets"))
    }

    @Test("only whole grams from 0 to 2000 are taken", arguments: ["", "12.5", "-1", "2001", "99999999999999999999", "x"])
    func refused(text: String) async {
        respond(targets: Self.answer(nil))
        let model = makeTargets()
        await model.load()
        model.draft?.carbsG = text

        #expect(await model.save() == false)
        #expect(model.problem?.fields == ["carbsG": "Carbs must be a whole number from 0 to 2000"])
        #expect(!bench.sent.contains { $0.hasPrefix("PUT") })
        #expect(bench.felt == [.failed])
        model.draft?.carbsG = "0"
        #expect(model.problem == nil)
    }

    @Test("what was typed stays when it could not be saved, and goes when the suggestion is used")
    func failsAndClears() async {
        respond(targets: Self.answer((180, 250, 70)))
        let model = makeTargets()
        await model.load()
        model.draft?.fatG = "75"
        respond(targets: StubResponse(status: 500))
        #expect(await model.save() == false)
        #expect(model.problem != nil)
        #expect(model.draft?.fatG == "75")

        respond(targets: Self.answer(nil))
        await model.useSuggested()
        #expect(bench.sent.contains("DELETE targets"))
        #expect(model.draft?.fatG == "80")
        #expect(model.targets?.custom == false)
        #expect(model.problem == nil)
    }
}
