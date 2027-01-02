import FittAPI
import FittCore
import Foundation

/// The meal and the day an Add Food sheet was opened for.
struct AddFoodTarget: Identifiable, Hashable {
    let meal: Meal
    let date: CalendarDate

    var id: Self { self }
}

/// What a try to log one thing left behind.
struct AddOutcome {
    /// What the server has now. It can be there beside a problem: an entry that was
    /// stored, and a change to it that was not.
    var entry: DiaryEntry?
    var problem: FoodProblem?
    /// What was sent and may be stored, for the next try.
    var unanswered: NewDiaryEntry?
}

/// A food added with one tap, and where to.
struct FoodTap: Hashable {
    let ref: String
    let meal: Meal
    let date: CalendarDate
}

/// What is known about the foods added with one tap.
struct FoodTaps {
    enum Row: Equatable { case sending, added }
    struct Problem: Equatable {
        let tap: FoodTap
        let message: String
    }
    struct Added: Equatable {
        let name: String
        let meal: Meal
        /// The same food twice is two events.
        let number: Int
    }

    /// A food that is not here has a plus.
    private(set) var rows: [FoodTap: Row] = [:]
    /// Entries that got no answer. The server may have them.
    private(set) var unanswered: [FoodTap: NewDiaryEntry] = [:]
    /// Why the last food that failed is not there. Another food does not clear it.
    var problem: Problem?
    private(set) var lastAdded: Added?
    private var numbers: [FoodTap: Int] = [:]
    /// The amount of the last tap, which an entry without an answer may not have.
    private var wanted: [FoodTap: FoodQuantity] = [:]
    private var count = 0

    mutating func start(_ tap: FoodTap, amount: FoodQuantity) -> Int {
        count += 1
        wanted[tap] = amount
        numbers[tap] = count
        rows[tap] = .sending
        if problem?.tap == tap { problem = nil }
        return count
    }

    mutating func finish(_ tap: FoodTap, name: String, with outcome: AddOutcome) {
        unanswered[tap] = outcome.unanswered
        guard let failed = outcome.problem else {
            rows[tap] = outcome.entry == nil ? nil : .added
            if outcome.entry != nil { lastAdded = Added(name: name, meal: tap.meal, number: numbers[tap] ?? 0) }
            return
        }
        rows[tap] = nil
        problem = Problem(tap: tap, message: outcome.unanswered == nil
            ? "\(name) was not added. \(failed.message)"
            : "No answer came for \(name). Add it again: it is not logged twice.")
    }

    /// The day shows that the entry got there, so the row says so like any other.
    /// False when it did not, or when the food was tapped again meanwhile.
    mutating func arrive(_ tap: FoodTap, name: String, number: Int) -> Bool {
        guard numbers[tap] == number, unanswered[tap] == nil, rows[tap] == nil else { return false }
        rows[tap] = .added
        lastAdded = Added(name: name, meal: tap.meal, number: number)
        return true
    }

    /// Added with its own amount, in the form. Its row says so like after one tap.
    mutating func confirm(_ tap: FoodTap, name: String, meal: Meal) -> Int {
        count += 1
        numbers[tap] = count
        rows[tap] = .added
        // An earlier tap without an answer went along with the form.
        unanswered[tap] = nil
        if problem?.tap == tap { problem = nil }
        lastAdded = Added(name: name, meal: meal, number: count)
        return count
    }

    /// The check turns back into a plus, unless the food was tapped again since.
    mutating func clearCheck(_ tap: FoodTap, number: Int) {
        if numbers[tap] == number { rows[tap] = nil }
    }

    /// Entries that turn out to be on the day did arrive, so the next tap is a new one.
    /// One in another amount than the last tap asked for still has to be changed.
    mutating func settle(with day: DiaryDay) {
        let stored = Set(day.meals.flatMap(\.entries).map(\.clientId))
        for (tap, entry) in unanswered where stored.contains(entry.clientId) && rows[tap] != .sending {
            guard let wanted = wanted[tap], entry.quantity == wanted.quantity, entry.unit == wanted.unit,
                  entry.unitLabel == wanted.unitLabel else { continue }
            unanswered[tap] = nil
            if problem?.tap == tap { problem = nil }
        }
    }
}

/// Adding to the diary and changing what is there.
extension FoodModel {
    /// Logs one thing. `unanswered` is what an earlier try with the same client id
    /// sent without getting an answer. The server answers a known id with what it
    /// stored first, so that one is sent again and then changed to what is wanted now.
    func add(_ entry: NewDiaryEntry, unanswered: NewDiaryEntry? = nil) async -> AddOutcome {
        let first = unanswered ?? entry
        switch await ask(felt: first == entry ? .done : nil, { try await $0.add([first], userId: $1) }) {
        case .dropped:
            // Cancelled or signed out: the next try, if there is one, must not lose it.
            return AddOutcome(unanswered: first)
        case .failed(let problem) where problem.isUnanswered || (problem.isForNow && unanswered != nil):
            if first != entry { haptics.play(.failed) }
            return AddOutcome(problem: problem, unanswered: first)
        case .failed(let problem):
            // A clear no: what was sent before is not stored, so only the new one counts.
            guard first != entry else { return AddOutcome(problem: problem) }
            return await add(entry)
        case .done(let stored):
            store(stored)
            guard let stored = stored.first else { return AddOutcome(problem: FoodProblem(.undecodableResponse)) }
            guard first != entry else { return AddOutcome(entry: stored) }
            switch await change(stored.id, to: DiaryEntryChange(entry)) {
            case .done(let changed): return AddOutcome(entry: changed)
            case .failed(let problem): return AddOutcome(entry: stored, problem: problem, unanswered: first)
            case .dropped: return AddOutcome(entry: stored, unanswered: first)
            }
        }
    }

    /// Changes an entry. The same change can be sent twice, so there is no id to keep.
    func change(_ entryId: Int64, to change: DiaryEntryChange) async -> FoodOutcome<DiaryEntry> {
        let outcome = await ask(felt: .done) { backend, userId in
            try await backend.twiceOnConflict { try await backend.updateFood(change, entryId: entryId, userId: userId) }
        }
        if case .done(let entry) = outcome { store([entry]) }
        return outcome
    }

    /// Copies a day or a meal. Nothing to copy is an answer too, and is not felt.
    func copy(_ copy: DiaryCopy) async -> FoodOutcome<[DiaryEntry]> {
        let outcome = await ask { backend, userId in
            try await backend.twiceOnConflict { try await backend.copyFood(copy, userId: userId) }
        }
        switch outcome {
        case .done(let entries):
            store(entries)
            if !entries.isEmpty { haptics.play(.done) }
        case .failed: haptics.play(.failed)
        case .dropped: break
        }
        return outcome
    }

    // MARK: One tap

    /// Adds a food with one tap. Nothing is sent while the same food is out. A tap
    /// after a lost answer goes on with that entry, in the amount tapped now.
    func tap(_ tap: FoodTap, name: String, amount: FoodQuantity) async {
        guard taps.rows[tap] != .sending else { return }
        let session = session
        let number = taps.start(tap, amount: amount)
        // The form of this food can be what got no answer, and then this goes on with it.
        let earlier = taps.unanswered[tap] ?? savedDraft(of: tap.ref, for: tap.meal, on: tap.date)?.unanswered
        let entry = NewDiaryEntry(
            foodRef: tap.ref, amount: amount, date: tap.date, meal: tap.meal,
            clientId: earlier.flatMap { UUID(uuidString: $0.clientId) } ?? UUID())
        let outcome = await add(entry, unanswered: earlier)
        guard session == self.session else { return }
        taps.finish(tap, name: name, with: outcome)
        if earlier != nil, outcome.entry != nil, outcome.unanswered == nil { keepDraft(nil, of: tap.ref, for: tap.meal, on: tap.date) }
        if outcome.problem != nil || outcome.entry == nil {
            guard outcome.unanswered != nil else { return }
            await check(tap.date)
            guard session == self.session, taps.arrive(tap, name: name, number: number) else { return }
            haptics.play(.done)
        }
        await pause(.seconds(1.5))
        taps.clearCheck(tap, number: number)
    }

    func closeAddProblem() { taps.problem = nil }

    /// Shows the check on the row of a food that was added in the form. `meal` is
    /// where it went, which can be another one than the sheet was opened for.
    func confirm(_ tap: FoodTap, name: String, meal: Meal) async {
        let number = taps.confirm(tap, name: name, meal: meal)
        await pause(.seconds(1.5))
        taps.clearCheck(tap, number: number)
    }

    // MARK: Unsaved forms

    /// The forms left unsaved for this meal that have not expired: one for each
    /// food, and one for a quick add.
    func savedDrafts(for meal: Meal, on date: CalendarDate) -> [MealDraft] {
        draftKey(meal, date).flatMap { drafts?.load([MealDraft].self, key: $0) } ?? []
    }

    /// The one for this food, or the quick add.
    func savedDraft(of ref: String? = nil, for meal: Meal, on date: CalendarDate) -> MealDraft? {
        savedDrafts(for: meal, on: date).first { $0.foodRef == ref }
    }

    /// Nil takes the kept form away.
    func keepDraft(_ draft: MealDraft?, of ref: String? = nil, for meal: Meal, on date: CalendarDate) {
        guard let key = draftKey(meal, date) else { return }
        var kept = savedDrafts(for: meal, on: date)
        let index = kept.firstIndex { $0.foodRef == ref } ?? kept.endIndex
        kept.replaceSubrange(index..<min(index + 1, kept.endIndex), with: draft.map { [$0] } ?? [])
        if kept.isEmpty { drafts?.remove(key: key) } else { drafts?.save(kept, key: key) }
    }

    /// True when the day, as far as it was read, has this entry.
    func isStored(_ entry: NewDiaryEntry) -> Bool {
        loaded(entry.date)?.meals.contains { $0.entries.contains { $0.clientId == entry.clientId } } ?? false
    }

    /// What got no answer and is on the day after all is done, also a form that was
    /// left. One that was changed since still has to be sent.
    func settle(with day: DiaryDay) {
        taps.settle(with: day)
        for meal in Meal.allCases {
            for draft in savedDrafts(for: meal, on: day.date) {
                guard let sent = draft.unanswered, isStored(sent), (try? draft.entry()) == sent else { continue }
                keepDraft(nil, of: draft.foodRef, for: meal, on: day.date)
            }
        }
    }

    private func draftKey(_ meal: Meal, _ date: CalendarDate) -> String? {
        userId.map { "\($0).meal.\(date.iso).\(meal.rawValue)" }
    }
}

private extension Backend {
    func add(_ entries: [NewDiaryEntry], userId: Int64) async throws -> [DiaryEntry] {
        try await twiceOnConflict { try await addFood(entries, userId: userId) }
    }
}

extension Backend {
    /// A 409 on a diary write means that two changes met and nothing was stored, so
    /// the same request is sent once more.
    func twiceOnConflict<Value: Sendable>(_ request: @Sendable () async throws -> Value) async throws -> Value {
        do {
            return try await request()
        } catch let error as BackendError where error.status == 409 {
            return try await request()
        }
    }
}
