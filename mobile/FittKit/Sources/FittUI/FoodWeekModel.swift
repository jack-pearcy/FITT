import FittAPI
import FittCore
import Foundation
import Observation

/// Seven days of food, and the ones before them.
@MainActor
@Observable
final class FoodWeekModel {
    /// The last of the seven days.
    private(set) var lastDay: CalendarDate
    /// The seven days that were read last. They stay, dimmed, until the next ones are here.
    private(set) var week: FoodSummaryOfDays?
    private(set) var problem: FoodProblem?
    /// The day under the finger. Nil shows the average.
    private(set) var touched: FoodSummaryOfDays.Day?

    private let food: FoodModel

    init(food: FoodModel) {
        self.food = food
        lastDay = food.today
    }

    var isStale: Bool { week?.days.last?.date != lastDay }
    var canGoForward: Bool { lastDay < food.today }
    var canGoBack: Bool { lastDay.adding(days: -13) >= FoodModel.firstDate }
    var title: String { lastDay.weekText(today: food.today) }

    /// What the screen reads for. It changes too when something is stored meanwhile,
    /// such as a food that was still on its way.
    struct Reading: Equatable {
        let lastDay: CalendarDate
        let changes: Int
    }
    var reading: Reading { Reading(lastDay: lastDay, changes: food.changes) }

    /// Seven days back, or on. The newest seven end today.
    func step(forward: Bool) {
        guard forward ? canGoForward : canGoBack else { return }
        lastDay = forward ? min(lastDay.adding(days: 7), food.today) : lastDay.adding(days: -7)
        touched = nil
        problem = nil
        food.haptics.play(.step)
    }

    func load() async {
        let asked = lastDay
        // A delete that is still waiting would be counted.
        await food.sendDelete()?.value
        await food.sending?.value
        let outcome = await food.ask { try await $0.foodSummary(from: asked.adding(days: -6), to: asked, userId: $1) }
        guard asked == lastDay else { return }
        switch outcome {
        case .done(let found):
            week = found
            problem = nil
        case .failed(let failed): problem = failed
        case .dropped: break
        }
    }

    /// Reads the day under the finger, and nil once it is lifted. Each new day is felt.
    func touch(_ date: CalendarDate?) {
        let day = isStale ? nil : week?.days.first { $0.date == date }
        guard day != touched else { return }
        touched = day
        if day != nil { food.haptics.play(.step) }
    }
}
