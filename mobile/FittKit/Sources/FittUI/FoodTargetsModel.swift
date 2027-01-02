import FittAPI
import FittCore
import Foundation
import Observation

/// The daily targets for protein, carbs and fat. Both writes can be sent again
/// without harm, so a lost answer needs nothing more than another tap.
@MainActor
@Observable
final class FoodTargetsModel {
    /// Nil until read.
    private(set) var targets: FoodTargets?
    /// Why they could not be read, or not be saved.
    private(set) var problem: FoodProblem?
    private(set) var isSending = false
    /// A change takes away the message about the try before.
    var draft: FoodTargetsDraft? {
        didSet { if draft != oldValue { problem = nil } }
    }

    /// Reads the days again after a save.
    @ObservationIgnored private(set) var refresh: Task<Void, Never>?

    private let food: FoodModel

    init(food: FoodModel) { self.food = food }

    /// What is typed is held against it.
    var calorieGoal: Int? { food.todaysDay?.goal.kcal }

    func load() async {
        problem = nil
        switch await food.ask({ try await $0.foodTargets(userId: $1) }) {
        case .done(let found):
            targets = found
            // What was typed meanwhile stays.
            if draft == nil { draft = FoodTargetsDraft(found) }
        case .failed(let failed): problem = failed
        case .dropped: break
        }
    }

    /// True once the server has them, or when nothing was changed.
    func save() async -> Bool {
        guard !isSending, let draft else { return false }
        problem = nil
        do {
            let new = try draft.targets()
            // Saving the suggestion as it stands would make it the user's own, and
            // then it no longer follows the calorie goal and the body weight.
            if let targets, !targets.custom, draft == FoodTargetsDraft(targets) { return true }
            return await send { try await $0.setFoodTargets(new, userId: $1) }
        } catch {
            problem = FoodProblem(message: error.fields.values.sorted().first ?? "", fields: error.fields)
            food.haptics.play(.failed)
            return false
        }
    }

    /// Back to what the server works out from the calorie goal and the body weight.
    func useSuggested() async {
        guard !isSending else { return }
        problem = nil
        if await send({ try await $0.clearFoodTargets(userId: $1) }), let targets { draft = FoodTargetsDraft(targets) }
    }

    private func send(_ call: @Sendable (Backend, Int64) async throws -> FoodTargets) async -> Bool {
        isSending = true
        defer { isSending = false }
        switch await food.ask(felt: .done, call) {
        case .done(let stored):
            targets = stored
            // Nothing here waits for it: the targets are stored.
            refresh = Task { await food.goalsChanged() }
            return true
        case .failed(let failed):
            problem = failed
            return false
        case .dropped:
            return false
        }
    }
}
