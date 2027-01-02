import FittCore
import Foundation

/// The food diary: what was eaten on a day.
extension Backend {
    // MARK: Diary

    /// One day with its four meals. A day with nothing logged is not an error.
    public func diaryDay(_ date: CalendarDate, userId: Int64) async throws -> DiaryDay {
        try await get("\(nutrition(userId))/diary/days/\(date.iso)")
    }

    /// Adds 1 to 50 entries, all or none, and answers with them in the order
    /// sent. Safe to repeat with the same entries: their client ids are known, and
    /// the answer is what was stored first. An entry changed after a lost answer
    /// needs `updateFood` after it.
    public func addFood(_ entries: [NewDiaryEntry], userId: Int64) async throws -> [DiaryEntry] {
        let response: DiaryEntries = try await send(
            "POST", "\(nutrition(userId))/diary/entries", body: NewDiaryEntries(entries: entries), authenticated: true)
        return response.entries
    }

    /// Changes the amount, meal or day. The server answers with the new numbers.
    public func updateFood(_ change: DiaryEntryChange, entryId: Int64, userId: Int64) async throws -> DiaryEntry {
        try await send("PUT", "\(nutrition(userId))/diary/entries/\(entryId)", body: change, authenticated: true)
    }

    public func deleteFood(_ entryId: Int64, userId: Int64) async throws {
        _ = try await perform("DELETE", "\(nutrition(userId))/diary/entries/\(entryId)", body: nil as NoBody?, authenticated: true)
    }

    /// Copies a day or a meal with its numbers as they are. Empty when there was
    /// nothing to copy. Safe to repeat with the same client id.
    public func copyFood(_ copy: DiaryCopy, userId: Int64) async throws -> [DiaryEntry] {
        let response: DiaryEntries = try await send("POST", "\(nutrition(userId))/diary/copy", body: copy, authenticated: true)
        return response.entries
    }

    /// What this user usually eats at `meal`, ate lately, and marked with a star.
    public func foodSuggestions(for meal: Meal, on date: CalendarDate, userId: Int64) async throws -> FoodSuggestions {
        try await get("\(nutrition(userId))/diary/suggestions", query: [
            URLQueryItem(name: "meal", value: meal.rawValue), URLQueryItem(name: "date", value: date.iso),
        ])
    }

    // MARK: Week and targets

    /// One row per day from `from` to `to`, both included, at most 92 days.
    public func foodSummary(from: CalendarDate, to: CalendarDate, userId: Int64) async throws -> FoodSummaryOfDays {
        try await get("\(nutrition(userId))/diary/summary", query: [
            URLQueryItem(name: "from", value: from.iso), URLQueryItem(name: "to", value: to.iso),
        ])
    }

    public func foodTargets(userId: Int64) async throws -> FoodTargets {
        try await get("\(nutrition(userId))/targets")
    }

    public func setFoodTargets(_ targets: NewFoodTargets, userId: Int64) async throws -> FoodTargets {
        try await send("PUT", "\(nutrition(userId))/targets", body: targets, authenticated: true)
    }

    /// Back to what the server suggests.
    public func clearFoodTargets(userId: Int64) async throws -> FoodTargets {
        try await send("DELETE", "\(nutrition(userId))/targets", body: nil as NoBody?, authenticated: true)
    }

    private struct NewDiaryEntries: Encodable {
        let entries: [NewDiaryEntry]
    }

    /// Internal, because logging a recipe answers the same way.
    struct DiaryEntries: Decodable {
        let entries: [DiaryEntry]
    }
}
