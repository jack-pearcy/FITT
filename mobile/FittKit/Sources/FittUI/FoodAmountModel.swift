import FittCore
import Foundation
import Observation

/// What the Amount screen is opened for.
enum AmountSubject: Equatable {
    /// A food from a list, in the amount its row shows.
    case adding(ref: String, amount: FoodQuantity?, to: AddFoodTarget)
    /// An entry that is on a day already.
    case changing(DiaryEntry)

    /// Nil when there is no food to ask the server for.
    var ref: String? {
        switch self {
        case .adding(let ref, _, _): ref
        case .changing(let entry): entry.foodRef
        }
    }
}

/// Reads the food the Amount screen is opened for, and then holds the form.
@MainActor
@Observable
final class FoodAmountModel {
    private(set) var form: MealForm?
    private(set) var problem: FoodProblem?
    /// True when the food is no longer there, so it cannot be added.
    private(set) var isGone = false

    let subject: AmountSubject
    private let food: FoodModel

    init(food: FoodModel, subject: AmountSubject) {
        self.food = food
        self.subject = subject
        switch subject {
        case .adding(let ref, _, let target):
            // Left here earlier, and maybe sent without an answer: it goes on as it was.
            if var kept = food.savedDraft(of: ref, for: target.meal, on: target.date) {
                if kept.unanswered == nil, let tapped = Self.unanswered(ref, target, food) { kept = kept.going(on: tapped) }
                form = MealForm(food: food, draft: kept, meal: target.meal, date: target.date)
            }
        case .changing: break
        }
        if subject.ref == nil { open(nil) }
    }

    func load() async {
        guard form == nil, !isGone else { return }
        problem = nil
        guard let ref = subject.ref else { return }
        switch await food.ask({ try await $0.food(ref, userId: $1) }) {
        case .done(let found): open(found)
        case .failed(let problem): self.problem = problem
        case .dropped: break
        }
    }

    /// What one tap on the plus of this food sent without an answer. It may have got there.
    private static func unanswered(_ ref: String, _ target: AddFoodTarget, _ food: FoodModel) -> NewDiaryEntry? {
        food.taps.unanswered[FoodTap(ref: ref, meal: target.meal, date: target.date)]
    }

    /// Opens the form with the food as it is now, or nil when it is gone.
    private func open(_ found: Food?) {
        switch subject {
        case .adding(let ref, let asked, let target):
            guard let found else { break }
            var draft = MealDraft(.food(.init(food: found, amount: found.start(from: asked))), meal: target.meal, date: target.date)
            if let tapped = Self.unanswered(ref, target, food) { draft = draft.going(on: tapped) }
            form = MealForm(food: food, draft: draft, meal: target.meal, date: target.date)
        case .changing(let entry):
            form = MealDraft(changing: entry, food: found).map { MealForm(food: food, changing: entry, draft: $0) }
        }
        isGone = form == nil
    }
}
