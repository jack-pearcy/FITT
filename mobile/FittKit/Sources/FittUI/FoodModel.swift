import FittAPI
import FittCore
import Foundation
import Observation

/// Why the last thing asked of the food diary did not work.
public struct FoodProblem: Equatable, Sendable {
    let message: String
    var isOffline = false
    /// A message per field of a form, under the server's names.
    var fields: [String: String] = [:]
    /// True when the server may have done it all the same: the answer was lost, or
    /// it broke off on its side. False when it said no, and nothing was stored.
    var isUnanswered = false
    /// True for a no that is about the moment and not about what was sent: too many
    /// requests, or two changes that met. It tells nothing about an earlier try.
    var isForNow = false

    /// All there is to say, in the order of the fields on a form.
    var lines: [String] {
        guard !fields.isEmpty else { return [message] }
        let order = ["name", "brand", "servingLabel", "servingAmount"]
            + Nutrient.allCases.flatMap { ["nutrients.\($0.rawValue)", $0.rawValue] }
        return fields.sorted { one, other in
            let places = (order.firstIndex(of: one.key) ?? order.count, order.firstIndex(of: other.key) ?? order.count)
            return places.0 == places.1 ? one.key < other.key : places.0 < places.1
        }.map(\.value)
    }
}

/// What came of something the user asked for.
enum FoodOutcome<Value: Sendable>: Sendable {
    case done(Value)
    case failed(FoodProblem)
    /// The session ended meanwhile, or nobody waits for the answer. Nothing to show.
    case dropped
}

/// All state of the food diary. `AppModel` owns the only one, and tells it who is
/// signed in. An answer that belongs to an earlier session is dropped, and each
/// day is kept under its own date, so a late one never shows as another day.
@MainActor
@Observable
public final class FoodModel {
    /// The phone's own calendar day.
    public private(set) var today: CalendarDate
    /// The day the Food tab shows.
    public private(set) var date: CalendarDate
    /// Which way the last move between days went, for the slide.
    public private(set) var movedForward = true
    /// What went wrong on the day shown.
    public private(set) var problem: FoodProblem?
    /// Says which entry could not be deleted and came back. It stays until it is
    /// closed or the next delete, since the user may be on another day by then.
    public private(set) var deleteProblem: String?
    /// The entry that was just deleted and can still come back. The server has
    /// not been asked yet.
    public private(set) var undoable: DiaryEntry?

    /// The foods being added with one tap. They live here and not with the sheet,
    /// which can be closed and opened again while one is out.
    var taps = FoodTaps()

    private var days: [CalendarDate: DiaryDay] = [:]
    /// Goes up with each change the server has stored, so a read that was sent
    /// before it can be told apart.
    private(set) var changes = 0
    /// Goes up when the Food tab is opened on today from elsewhere, so a screen that
    /// was left open there makes way.
    private(set) var openings = 0
    /// True while a form is open over the day. The day does not move on under it.
    @ObservationIgnored public var isAdding = false {
        didSet { if !isAdding { refreshToday() } }
    }
    /// Entries that are deleted, or about to be. They stay here once they are gone,
    /// so a read that was sent before the delete cannot bring one back.
    private var deleted: Set<Int64> = []

    /// Called when the server no longer accepts the session.
    @ObservationIgnored var sessionRefused: () -> Void = {}
    @ObservationIgnored private(set) var undoTimer: Task<Void, Never>?
    /// The last delete that was sent. The app asks for time to finish it when it
    /// goes to the background.
    @ObservationIgnored private(set) var sending: Task<Void, Never>?
    @ObservationIgnored private(set) var userId: Int64?
    /// Goes up when a user signs in or out.
    @ObservationIgnored private(set) var session = 0

    private let backend: Backend
    let haptics: HapticEvents
    /// Unsaved forms, kept on the device.
    let drafts: DraftStore?
    private let now: @Sendable () -> Date
    let pause: @Sendable (Duration) async -> Void

    /// How long Undo is offered. VoiceOver first has to read out that it is there.
    static let undoTime = Duration.seconds(5)
    static let spokenUndoTime = Duration.seconds(15)
    /// The first day the server takes, and how far ahead it looks.
    static let firstDate = CalendarDate(year: 2000, month: 1, day: 1)
    static let daysAhead = 365

    init(
        backend: Backend, haptics: HapticEvents, drafts: DraftStore? = nil, now: @escaping @Sendable () -> Date,
        pause: @escaping @Sendable (Duration) async -> Void
    ) {
        self.backend = backend
        self.haptics = haptics
        self.drafts = drafts
        self.now = now
        self.pause = pause
        let today = CalendarDate(now())
        self.today = today
        date = today
    }

    // MARK: Session

    func begin(userId: Int64) {
        end()
        self.userId = userId
    }

    func end() {
        session += 1
        userId = nil
        undoTimer?.cancel()
        undoTimer = nil
        undoable = nil
        days = [:]
        deleted = []
        problem = nil
        deleteProblem = nil
        taps = FoodTaps()
        isAdding = false
        today = CalendarDate(now())
        date = today
    }

    // MARK: Days

    /// The day the Food tab shows. Nil until loaded.
    public var day: DiaryDay? { loaded(date) }
    /// Today, whatever day the Food tab shows. Nil until loaded.
    public var todaysDay: DiaryDay? { loaded(today) }

    /// Any day that was read already, as it is shown.
    func loaded(_ date: CalendarDate) -> DiaryDay? { days[date]?.without(deleted) }

    public var canGoBack: Bool { date > Self.firstDate }
    public var canGoForward: Bool { date < today.adding(days: Self.daysAhead) }

    /// Shows the day before, or the day after.
    public func step(forward: Bool) {
        guard forward ? canGoForward : canGoBack else { return }
        show(date.adding(days: forward ? 1 : -1))
    }

    public func showToday() { show(today) }

    /// For a tap that opens the Food tab. Opening a screen has no haptic.
    func openToday() {
        openings += 1
        show(today, felt: false)
    }

    /// `felt` is false too for a day that was opened from another screen.
    func show(_ new: CalendarDate, felt: Bool = true) {
        guard new != date else { return }
        sendDelete()
        movedForward = new > date
        date = new
        problem = nil
        if felt { haptics.play(.step) }
    }

    /// Called when the app comes back. After midnight a screen that showed today
    /// moves to the new day, and one that showed another day stays there.
    public func refreshToday() {
        let new = CalendarDate(now())
        guard new != today, !isAdding else { return }
        if date == today {
            sendDelete()
            movedForward = new > date
            date = new
            problem = nil
        }
        today = new
    }

    public func load() async { await load(date) }
    /// For the card on the Today tab.
    public func loadToday() async { await load(today) }

    /// New targets change what is left on every day, so the ones on screen are read
    /// again. Any other day is read when it is opened.
    func goalsChanged() async {
        changes += 1
        await load()
        if date != today { await loadToday() }
    }

    /// Reads a day that may have changed without an answer. Nobody asked for it, so
    /// a failure says nothing.
    func check(_ date: CalendarDate) async {
        guard let userId else { return }
        let session = session, before = changes
        guard let day = try? await backend.diaryDay(date, userId: userId), session == self.session, before == changes else { return }
        days[date] = day
        settle(with: day)
    }

    private func load(_ asked: CalendarDate) async {
        guard let userId else { return }
        let session = session
        if asked == date { problem = nil }
        do {
            // Read again when something was stored while the read was out: it may
            // be older than what is shown.
            var day: DiaryDay, before: Int
            repeat {
                before = changes
                day = try await backend.diaryDay(asked, userId: userId)
                guard session == self.session else { return }
            } while before != changes
            days[asked] = day
            settle(with: day)
        } catch {
            guard session == self.session else { return }
            // Cancelled with its screen: nobody is waiting for the answer.
            let error = error as? BackendError
            if error == .transport, Task.isCancelled { return }
            if error == .unauthorized { return sessionRefused() }
            // Only the day on screen has a place to say it.
            guard asked == date else { return }
            // Every day has a diary, so a 404 means that this server has none yet.
            problem = error?.status == 404 ? FoodProblem(message: "Food is not ready yet. Try again later.") : FoodProblem(error)
        }
    }

    // MARK: Asking

    /// Runs something the user asked for. An answer for a session that has ended is
    /// dropped, and one that ends the session is passed on. `felt` is played once
    /// the server has said yes, and a failure is felt too when there is one.
    func ask<Value: Sendable>(
        felt: Haptic? = nil, _ call: @Sendable (Backend, Int64) async throws -> Value
    ) async -> FoodOutcome<Value> {
        guard let userId else { return .dropped }
        let session = session
        do {
            let value = try await call(backend, userId)
            guard session == self.session else { return .dropped }
            if let felt { haptics.play(felt) }
            return .done(value)
        } catch {
            guard session == self.session else { return .dropped }
            let error = error as? BackendError
            if error == .transport, Task.isCancelled { return .dropped }
            if error == .unauthorized { sessionRefused() }
            if felt != nil { haptics.play(.failed) }
            return error == .unauthorized ? .dropped : .failed(FoodProblem(error))
        }
    }

    /// Shows what the server has just stored on every day that is loaded.
    func store(_ entries: [DiaryEntry]) {
        guard !entries.isEmpty else { return }
        changes += 1
        days = days.mapValues { $0.with(entries) }
    }

    // MARK: Deleting

    /// Takes the entry off the day at once and offers Undo. The request goes out
    /// when the time is up, or when `sendDelete` is called before that.
    public func delete(_ entry: DiaryEntry, voiceOver: Bool = false) {
        guard userId != nil, !deleted.contains(entry.id) else { return }
        // One Undo at a time: the one before it is now final.
        sendDelete()
        deleteProblem = nil
        deleted.insert(entry.id)
        undoable = entry
        let pause = pause
        undoTimer = Task { [weak self] in
            await pause(voiceOver ? Self.spokenUndoTime : Self.undoTime)
            guard !Task.isCancelled else { return }
            await self?.sendDelete()?.value
        }
    }

    /// Nothing was sent, so there is nothing to ask the server.
    public func undoDelete() {
        guard let entry = undoable else { return }
        undoTimer?.cancel()
        undoTimer = nil
        undoable = nil
        deleted.remove(entry.id)
        haptics.play(.done)
    }

    public func closeDeleteProblem() { deleteProblem = nil }

    /// Ends the time for Undo and sends the delete. Called too when the user
    /// leaves the screen or the app. It runs on by itself, so a screen that goes
    /// away does not cancel it.
    @discardableResult
    public func sendDelete() -> Task<Void, Never>? {
        guard let entry = undoable, let userId else { return nil }
        // The timer can be what called this. Its own work is over by then.
        undoTimer?.cancel()
        undoTimer = nil
        undoable = nil
        let session = session
        let task = Task {
            do {
                try await deleteFromServer(entry.id, userId: userId)
                guard session == self.session else { return }
                haptics.play(.removed)
            } catch {
                guard session == self.session else { return }
                deleted.remove(entry.id)
                let error = error as? BackendError
                if error == .unauthorized {
                    sessionRefused()
                } else {
                    deleteProblem = "\(entry.shortName) was not deleted. \(FoodProblem(error).message)"
                }
                haptics.play(.failed)
            }
        }
        sending = task
        return task
    }

    private func deleteFromServer(_ id: Int64, userId: Int64) async throws {
        do {
            try await backend.twiceOnConflict { try await backend.deleteFood(id, userId: userId) }
        } catch let error as BackendError where error.status == 404 {
            // Already gone, as after an answer that got lost.
        }
    }
}

extension FoodProblem {
    init(_ error: BackendError?) {
        switch error {
        case .transport, .notSent:
            self.init(message: "Cannot reach the server. Check the connection.", isOffline: true, isUnanswered: error == .transport)
        case .problem(let status, let problem):
            self.init(
                message: problem.fieldErrors.values.sorted().first ?? problem.detail ?? "The request was rejected.",
                // The list of entries is how the app sends one, not what the user filled in.
                fields: Dictionary(problem.fieldErrors.map { ($0.key.replacing("entries[0].", with: ""), $0.value) }) { first, _ in first },
                isUnanswered: status >= 500, isForNow: status == 409)
        case .rateLimited(let seconds?):
            self.init(message: "Too many requests. Try again in \(seconds) seconds.", isForNow: true)
        case .rateLimited(nil):
            self.init(message: "Too many requests. Try again in a minute.", isForNow: true)
        default:
            self.init(message: "The server gave an unexpected answer. Try again.", isUnanswered: (error?.status ?? 500) >= 500,
                      isForNow: error?.status == 409)
        }
    }
}

extension BackendError {
    /// The HTTP status of an answer that was not a yes.
    var status: Int? {
        switch self {
        case .problem(let status, _), .unexpectedStatus(let status): status
        default: nil
        }
    }
}
