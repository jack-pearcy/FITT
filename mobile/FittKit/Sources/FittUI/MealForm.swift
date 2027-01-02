import FittCore
import Foundation
import Observation

/// One form for something to log, or to change on a day, from the first key to the
/// server's yes. Something new is kept on the device all the way, and goes only
/// once it is stored.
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
    /// The entry this form changes. Nil for something new.
    let entry: DiaryEntry?
    /// Where a new one was opened, which is where it is found again. The meal and
    /// the day in the draft can be changed by then.
    private let slot: (meal: Meal, date: CalendarDate)?
    /// What the server has as far as is known: the form as it was opened. Nil once
    /// a change was sent, until there is an answer.
    @ObservationIgnored private var stored: MealDraft?
    /// A form that is stored, or that the user threw away, is not kept again.
    @ObservationIgnored private var isOver = false

    init(food: FoodModel, draft: MealDraft, meal: Meal, date: CalendarDate) {
        self.food = food
        self.draft = draft
        entry = nil
        slot = (meal, date)
    }

    /// For an entry that is on the day already. `draft` holds it as it is.
    init(food: FoodModel, changing entry: DiaryEntry, draft: MealDraft) {
        self.food = food
        self.draft = draft
        self.entry = entry
        slot = nil
        stored = draft
    }

    /// True when an entry would lose something if the form was closed now.
    var isChanged: Bool { entry != nil && stored != draft }

    /// What the amount comes to, while it is one the server takes. An entry in the
    /// amount it has keeps its own numbers, also when the food has changed since.
    var nutrients: Nutrients? {
        guard case .food(let amount) = draft.content else { return nil }
        if let entry, amount.typed == entry.amount { return entry.nutrients }
        return amount.nutrients
    }

    /// The calories as they are typed now. Nil while they mean nothing.
    private var kcal: Decimal? {
        switch draft.content {
        case .food: nutrients?.kcal
        case .quickAdd(let typed): DecimalInput.parse(typed.kcal)
        }
    }

    /// "Leaves 776 calories today", once the day is known and has a goal.
    var leavesText: String? {
        guard let kcal, let day = food.loaded(draft.date) else { return nil }
        // The entry is on the day already, so its old numbers come off first.
        guard let text = day.without(entry.map { [$0.id] } ?? []).leavesText(adding: kcal) else { return nil }
        return draft.date == food.today ? "\(text) today" : text
    }

    /// True once the server has it, so the screen knows to close. The button is off
    /// while this runs.
    func submit() async -> Bool {
        guard !isSending, !isOver else { return false }
        problem = nil
        if let stored, stored == draft { return true }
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
        if let id = self.entry?.id { return await change(id, to: entry) }
        // Kept before it goes out: if the app is closed meanwhile, the next try
        // knows what the server may have.
        if draft.unanswered == nil { draft.unanswered = entry }
        let outcome = await food.add(entry, unanswered: draft.unanswered)
        if draft.unanswered != outcome.unanswered { draft.unanswered = outcome.unanswered }
        if let lost = outcome.problem, lost.isUnanswered {
            // It can be there all the same, and then the day has to show it.
            await food.check(entry.date)
            if outcome.unanswered == entry, food.isStored(entry), (try? draft.entry()) == entry {
                food.haptics.play(.done)
                discard()
                return true
            }
            problem = FoodProblem(
                message: "No answer came. Add it again: it is not logged twice.", isOffline: lost.isOffline, isUnanswered: true)
        } else {
            problem = outcome.problem
        }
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
        if let slot { food.keepDraft(nil, of: draft.foodRef, for: slot.meal, on: slot.date) }
    }

    private func change(_ id: Int64, to entry: NewDiaryEntry) async -> Bool {
        let sent = draft
        // From here the server may have it, whatever the answer.
        stored = nil
        switch await food.change(id, to: DiaryEntryChange(entry)) {
        case .done:
            stored = sent
            // Typed in while it was out: the next try sends the rest.
            guard draft == sent else { return false }
            isOver = true
            return true
        case .failed(let problem):
            self.problem = problem
            return false
        case .dropped:
            return false
        }
    }

    private func keep() {
        if let slot, !isOver { food.keepDraft(draft, of: draft.foodRef, for: slot.meal, on: slot.date) }
    }
}
