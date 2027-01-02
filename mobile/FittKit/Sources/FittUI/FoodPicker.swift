import FittAPI
import FittCore
import Foundation
import Observation

/// The state of one Add Food sheet: what is offered before anything is typed, and
/// the search.
@MainActor
@Observable
final class FoodPicker {
    enum Results: Equatable {
        /// Fewer than two characters: the usual foods are shown.
        case none
        case searching
        /// With the words that were searched, which the field can be past by now.
        case found([FoodSummary], words: String)
        case failed(FoodProblem)
    }

    let meal: Meal
    let date: CalendarDate
    private(set) var suggestions: FoodSuggestions?
    private(set) var suggestionsProblem: FoodProblem?
    private(set) var results = Results.none

    private let food: FoodModel
    /// Goes up with each change of the text, so only the answer for the text that
    /// is still in the field is shown.
    @ObservationIgnored private var searches = 0

    static let searchDelay = Duration.milliseconds(250)
    static let searchLength = 2...100

    init(food: FoodModel, meal: Meal, date: CalendarDate) {
        self.food = food
        self.meal = meal
        self.date = date
    }

    func loadSuggestions() async {
        suggestionsProblem = nil
        let (meal, date) = (meal, date)
        switch await food.ask({ try await $0.foodSuggestions(for: meal, on: date, userId: $1) }) {
        case .done(let found): suggestions = found
        case .failed(let problem): suggestionsProblem = problem
        case .dropped: break
        }
    }

    /// Searches for the text once the typing stops. Run by `.task(id: text)`, which
    /// cancels the search for the text before.
    func search(_ text: String) async {
        searches += 1
        let search = searches
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard words.count >= Self.searchLength.lowerBound else {
            results = .none
            return
        }
        // Earlier results stay while the next ones are on their way.
        if case .found = results {} else { results = .searching }
        await food.pause(Self.searchDelay)
        guard !Task.isCancelled, search == searches else { return }
        let sent = String(words.prefix(Self.searchLength.upperBound))
        let outcome = await food.ask { try await $0.searchFoods(sent, userId: $1) }
        guard search == searches else { return }
        switch outcome {
        case .done(let foods): results = .found(foods, words: sent)
        case .failed(let problem): results = .failed(problem)
        case .dropped: break
        }
    }
}
