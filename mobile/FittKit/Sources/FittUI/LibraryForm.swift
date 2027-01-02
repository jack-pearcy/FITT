import FittAPI
import FittCore
import Foundation
import Observation

/// A form for something the user keeps, such as an own food: made once, and changed
/// as often as wanted. What is typed is kept on the device until the server has it.
@MainActor
@Observable
final class LibraryForm<Draft: Codable & Equatable, Request: Codable & Equatable & Sendable, Stored: Sendable> {
    /// How the form is turned into a request, and where that goes.
    struct Calls {
        let request: (Draft) throws(ValidationFailure) -> Request
        let create: @Sendable (Backend, Request, Int64) async throws -> Stored
        let update: @Sendable (Backend, Request, _ id: Int64, _ userId: Int64) async throws -> Stored
        let id: (Stored) -> Int64
    }

    /// What is kept on the device.
    private struct Kept: Codable {
        let draft: Draft
        let unanswered: Request?
    }

    /// Each change is kept, and takes away the message about the try before.
    var draft: Draft {
        didSet {
            guard draft != oldValue else { return }
            problem = nil
            keep()
        }
    }
    private(set) var isSending = false
    private(set) var problem: FoodProblem?
    /// True when the form was left here earlier.
    let wasKept: Bool

    /// True when the server may have this one already, and a save then changes it.
    var mayBeStored: Bool { unanswered != nil }

    private let food: FoodModel
    private let calls: Calls
    private let key: String?
    /// Nil for something new.
    private let id: Int64?
    /// A new one that was sent without an answer. The server may have it, and then
    /// it answers its client id with what it stored first.
    private var unanswered: Request?
    @ObservationIgnored private var isOver = false

    /// `name` is the kind of form, and `start` what it opens with when none was left.
    init(food: FoodModel, name: String, id: Int64? = nil, start: Draft, calls: Calls) {
        self.food = food
        self.calls = calls
        self.id = id
        let key = food.userId.map { "\($0).\(name).\(id.map(String.init) ?? "new")" }
        self.key = key
        let kept = key.flatMap { food.drafts?.load(Kept.self, key: $0) }
        draft = kept?.draft ?? start
        unanswered = kept?.unanswered
        wasKept = kept != nil
    }

    /// What the server has once it said yes to the form as it stands, so the screen
    /// knows to close. The button is off while this runs.
    func submit() async -> Stored? {
        guard !isSending, !isOver else { return nil }
        problem = nil
        let request: Request
        do {
            request = try calls.request(draft)
        } catch {
            problem = FoodProblem(message: error.fields.values.sorted().first ?? "", fields: error.fields)
            food.haptics.play(.failed)
            return nil
        }
        isSending = true
        defer { isSending = false }
        let outcome = if let id { await update(request, id: id) } else { await create(request) }
        switch outcome {
        case .done(let stored):
            guard (try? calls.request(draft)) == request else {
                // Changed while it was out. That is stored already, so the next try changes it.
                if id == nil { unanswered = request }
                keep()
                return nil
            }
            discard()
            return stored
        case .failed(let problem):
            self.problem = problem
            return nil
        case .dropped:
            return nil
        }
    }

    /// Takes the kept form away. This one is not kept again.
    func discard() {
        isOver = true
        if let key { food.drafts?.remove(key: key) }
    }

    private func create(_ request: Request) async -> FoodOutcome<Stored> {
        let isRetry = unanswered != nil
        let first = unanswered ?? request
        // Kept before it goes out: if the app is closed meanwhile, the next try
        // knows what the server may have.
        unanswered = first
        keep()
        let send = calls.create
        let outcome = await food.ask(felt: first == request ? .done : nil) { backend, userId in
            try await backend.twiceOnConflict { try await send(backend, first, userId) }
        }
        switch outcome {
        case .done(let stored):
            // Still unanswered when the change after it fails: the next try finds the
            // same one again.
            if first != request { return await update(request, id: calls.id(stored)) }
        case .failed(let problem) where problem.isUnanswered || (problem.isForNow && isRetry):
            if first != request { food.haptics.play(.failed) }
        case .failed:
            // A clear no: the first is not stored, so only what is wanted now counts.
            unanswered = nil
            keep()
            if first != request { return await create(request) }
        case .dropped:
            break
        }
        return outcome
    }

    private func update(_ request: Request, id: Int64) async -> FoodOutcome<Stored> {
        let send = calls.update
        return await food.ask(felt: .done) { backend, userId in
            try await backend.twiceOnConflict { try await send(backend, request, id, userId) }
        }
    }

    private func keep() {
        if let key, !isOver { food.drafts?.save(Kept(draft: draft, unanswered: unanswered), key: key) }
    }
}

typealias OwnFoodForm = LibraryForm<OwnFoodDraft, NewOwnFood, OwnFood>

extension LibraryForm where Draft == OwnFoodDraft, Request == NewOwnFood, Stored == OwnFood {
    /// A new food, or one to change.
    convenience init(food: FoodModel, changing own: OwnFood? = nil, named name: String = "") {
        var start = own.map(OwnFoodDraft.init(food:)) ?? OwnFoodDraft()
        // A search is typed in small letters, a name mostly is not.
        if own == nil { start.name = name.prefix(1).uppercased() + name.dropFirst() }
        self.init(food: food, name: "food", id: own?.id, start: start, calls: Calls(
            request: { draft throws(ValidationFailure) in try draft.food() },
            create: { try await $0.createFood($1, userId: $2) },
            update: { try await $0.updateOwnFood($1, foodId: $2, userId: $3) },
            id: \.id))
    }
}
