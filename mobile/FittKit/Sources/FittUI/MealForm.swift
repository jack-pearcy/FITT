import FittCore
import Foundation
import Observation

/// One form for something to log, from the first key to the server's yes. What is
/// typed is kept on the device all the way, and goes only once it is stored.
@MainActor
@Observable
final class MealForm {
    /// Each change is kept, and takes away the message about the try before.
    var draft: MealDraft {
        didSet {
            guard draft != oldValue else { return }
            problem = nil
            keep()
        }
    }
    private(set) var isSending = false
    private(set) var problem: FoodProblem?

    private let food: FoodModel
    /// Where the form was opened, which is where it is found again. The meal and
    /// the day in the draft can be changed by then.
    private let slot: (meal: Meal, date: CalendarDate)
    /// A form that is stored, or that the user threw away, is not kept again.
    @ObservationIgnored private var isOver = false

    init(food: FoodModel, draft: MealDraft, meal: Meal, date: CalendarDate) {
        self.food = food
        self.draft = draft
        slot = (meal, date)
    }

    /// True once the server has it, so the screen knows to close. The button is off
    /// while this runs.
    func submit() async -> Bool {
        guard !isSending, !isOver else { return false }
        problem = nil
        let entry: NewDiaryEntry
        do {
            entry = try draft.entry()
        } catch {
            problem = FoodProblem(message: error.fields.values.sorted().first ?? "", fields: error.fields)
            food.haptics.play(.failed)
            return false
        }
        isSending = true
        defer { isSending = false }
        // Kept before it goes out: if the app is closed meanwhile, the next try
        // knows what the server may have.
        if draft.unanswered == nil { draft.unanswered = entry }
        let outcome = await food.add(entry, unanswered: draft.unanswered)
        if draft.unanswered != outcome.unanswered { draft.unanswered = outcome.unanswered }
        problem = outcome.problem
        guard outcome.entry != nil, outcome.problem == nil, outcome.unanswered == nil else { return false }
        guard (try? draft.entry()) == entry else {
            // Changed while it was out. That is stored already, so the next try changes it.
            draft.unanswered = entry
            return false
        }
        discard()
        return true
    }

    func discard() {
        isOver = true
        food.keepDraft(nil, for: slot.meal, on: slot.date)
    }

    private func keep() {
        if !isOver { food.keepDraft(draft, for: slot.meal, on: slot.date) }
    }
}
