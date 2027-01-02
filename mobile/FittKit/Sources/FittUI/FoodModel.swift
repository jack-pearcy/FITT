import FittAPI
import FittCore
import Foundation
import Observation

/// Why the last thing asked of the food diary did not work.
public struct FoodProblem: Equatable, Sendable {
    let message: String
    var isOffline = false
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

    private var days: [CalendarDate: DiaryDay] = [:]
    /// Entries that are deleted, or about to be. They stay here once they are gone,
    /// so a read that was sent before the delete cannot bring one back.
    private var deleted: Set<Int64> = []

    /// Called when the server no longer accepts the session.
    @ObservationIgnored var sessionRefused: () -> Void = {}
    @ObservationIgnored private(set) var undoTimer: Task<Void, Never>?
    /// The last delete that was sent. The app asks for time to finish it when it
    /// goes to the background.
    @ObservationIgnored private(set) var sending: Task<Void, Never>?
    @ObservationIgnored private var userId: Int64?
    /// Goes up when a user signs in or out.
    @ObservationIgnored private var session = 0

    private let backend: Backend
    private let haptics: HapticEvents
    private let now: @Sendable () -> Date
    private let pause: @Sendable (Duration) async -> Void

    /// How long Undo is offered. VoiceOver first has to read out that it is there.
    static let undoTime = Duration.seconds(5)
    static let spokenUndoTime = Duration.seconds(15)
    /// The first day the server takes, and how far ahead it looks.
    static let firstDate = CalendarDate(year: 2000, month: 1, day: 1)
    static let daysAhead = 365

    init(
        backend: Backend, haptics: HapticEvents, now: @escaping @Sendable () -> Date,
        pause: @escaping @Sendable (Duration) async -> Void
    ) {
        self.backend = backend
        self.haptics = haptics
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
        today = CalendarDate(now())
        date = today
    }

    // MARK: Days

    /// The day the Food tab shows. Nil until loaded.
    public var day: DiaryDay? { days[date]?.without(deleted) }
    /// Today, whatever day the Food tab shows. Nil until loaded.
    public var todaysDay: DiaryDay? { days[today]?.without(deleted) }

    public var canGoBack: Bool { date > Self.firstDate }
    public var canGoForward: Bool { date < today.adding(days: Self.daysAhead) }

    /// Shows the day before, or the day after.
    public func step(forward: Bool) {
        guard forward ? canGoForward : canGoBack else { return }
        show(date.adding(days: forward ? 1 : -1))
    }

    /// `felt` is false when the tap opened the Food tab: opening a screen has no haptic.
    public func showToday(felt: Bool = true) { show(today, felt: felt) }

    private func show(_ new: CalendarDate, felt: Bool = true) {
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
        guard new != today else { return }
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

    private func load(_ asked: CalendarDate) async {
        guard let userId else { return }
        let session = session
        if asked == date { problem = nil }
        do {
            let day = try await backend.diaryDay(asked, userId: userId)
            guard session == self.session else { return }
            days[asked] = day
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
            do {
                try await backend.deleteFood(id, userId: userId)
            } catch let error as BackendError where error.status == 409 {
                // Two changes to the day met. Nothing was stored, so it is sent once more.
                try await backend.deleteFood(id, userId: userId)
            }
        } catch let error as BackendError where error.status == 404 {
            // Already gone, as after an answer that got lost.
        }
    }
}

extension FoodProblem {
    init(_ error: BackendError?) {
        switch error {
        case .transport, .notSent:
            self.init(message: "Cannot reach the server. Check the connection.", isOffline: true)
        case .problem(_, let problem):
            self.init(message: problem.detail ?? "The request was rejected.")
        case .rateLimited(let seconds?):
            self.init(message: "Too many requests. Try again in \(seconds) seconds.")
        case .rateLimited(nil):
            self.init(message: "Too many requests. Try again in a minute.")
        default:
            self.init(message: "The server gave an unexpected answer. Try again.")
        }
    }
}

private extension BackendError {
    var status: Int? {
        switch self {
        case .problem(let status, _), .unexpectedStatus(let status): status
        default: nil
        }
    }
}
