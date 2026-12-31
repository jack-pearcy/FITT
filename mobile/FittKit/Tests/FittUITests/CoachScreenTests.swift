import FittCore
import Foundation
import Testing
@testable import FittAPI
@testable import FittUI

/// Counts the waits that are open, and how many were ever started.
@MainActor
final class FakeReviewWait: ReviewWait {
    private(set) var open: Set<UUID> = []
    private(set) var started = 0

    func begin() -> UUID {
        let id = UUID()
        open.insert(id)
        started += 1
        return id
    }

    func end(_ id: UUID) { open.remove(id) }
}

/// What the coach's screens show, and the phone kept awake while they wait.
extension CoachTests {
    private func status(available: Bool = true, granted: Bool = true, version: Int = 1, left: Int = 5) -> CoachStatus {
        CoachStatus(available: available, consentGranted: granted, consentVersion: version, reviewsLeft: left, dailyLimit: 5, retryAfterSeconds: 0)
    }

    @Test("the phone is kept awake while a review is out, and let go whatever comes back", arguments: [
        StubResponse.json(200, reviewJSON), StubResponse(status: 502), StubResponse(status: 401), .failing(.timedOut),
        .json(403, #"{"status":403,"properties":{"code":"COACH_CONSENT_REQUIRED"}}"#),
    ])
    func waitIsReleased(_ answer: StubResponse) async {
        let server = StubServer()
        let wait = FakeReviewWait()
        let openWhileOut = Locked(0)
        let model = await model(server, wait: wait) { request in
            guard request.path == Self.reviewPath else { return .json(200, Self.statusJSON()) }
            var held = answer
            held.before = { openWhileOut.withLock { $0 = wait.open.count } }
            return held
        }

        await model.askCoach()

        #expect(openWhileOut.withLock { $0 } == 1)
        #expect(wait.started == 1)
        #expect(wait.open.isEmpty)
    }

    @Test("signing out while a review is out lets the phone sleep again")
    func waitIsReleasedAfterSignOut() async {
        let server = StubServer()
        let wait = FakeReviewWait()
        let model = await model(server, wait: wait) { _ in StubResponse(status: 204) }
        server.respond { request in
            guard request.path == Self.reviewPath else { return StubResponse(status: 204) }
            var answer = StubResponse.json(200, Self.reviewJSON)
            answer.before = { await model.signOut() }
            return answer
        }

        await model.askCoach()

        #expect(wait.started == 1)
        #expect(wait.open.isEmpty)
    }

    @Test("each status has its page")
    func pages() {
        func page(_ status: CoachStatus?, history: [WorkoutSession]? = nil, problem: CoachProblem? = nil) -> ScreenState<CoachPage> {
            CoachPage.state(status: status, history: history, problem: problem)
        }
        #expect(page(nil) == .loading)
        #expect(page(nil, problem: CoachProblem(message: "No", isOffline: true)) == .offline)
        #expect(page(nil, problem: CoachProblem(message: "No")) == .failed("No"))
        #expect(page(status(available: false, granted: false)) == .content(.unavailable))
        #expect(page(status(granted: false)) == .content(.consent))
        #expect(page(status(granted: false, version: 2)) == .content(.updateNeeded))
        #expect(page(status(), history: []) == .empty)
        // A history not loaded yet is not an empty one, and a failed refresh keeps the page.
        #expect(page(status(), problem: CoachProblem(message: "No")) == .content(.ready(status())))
    }

    @Test("Settings can always take an agreement back, and never give one")
    func settingsSwitch() {
        #expect(CoachConsentSection.isShown(status: status(available: false), problem: nil))
        #expect(CoachConsentSection.isShown(status: status(version: 2), problem: "No"))
        #expect(!CoachConsentSection.isShown(status: status(granted: false), problem: nil))
        // The answer to Agree was lost: the server may hold an agreement the app does not know of.
        #expect(CoachConsentSection.isShown(status: status(granted: false), problem: "No"))
        #expect(!CoachConsentSection.canWithdraw(status(granted: false)))
        #expect(!CoachConsentSection.canWithdraw(nil))
        #expect(CoachConsentSection.canWithdraw(status(available: false)))
        // Unread is not the same as not given.
        #expect(CoachConsentSection.isShown(status: nil, problem: "Cannot reach the server."))
        #expect(!CoachConsentSection.isShown(status: nil, problem: nil))
    }

    @Test("the switch in Settings does not wait for the body measures")
    func settingsSwitchWithoutMeasures() {
        for state in [ScreenState<Biometrics>.empty, .failed("No"), .offline] {
            #expect(SettingsContent.showsCoachBeside(state, coachIsShown: true))
            #expect(!SettingsContent.showsCoachBeside(state, coachIsShown: false))
        }
        // The loaded list has the section itself.
        #expect(!SettingsContent.showsCoachBeside(.loading, coachIsShown: true))
    }

    @Test("the start and the end of the wait are spoken")
    func announcements() {
        #expect(CoachContent.announcement(isAsking: true, problem: nil, hasReview: true) == CoachContent.waiting)
        #expect(CoachContent.waiting.contains("Keep FITT open"))
        #expect(CoachContent.announcement(isAsking: false, problem: nil, hasReview: true) == "Your review is ready.")
        #expect(CoachContent.announcement(isAsking: false, problem: "No", hasReview: true) == "No")
        #expect(CoachContent.announcement(isAsking: false, problem: nil, hasReview: false) == nil)
    }

    @Test("the reviews left, or when the next one comes back")
    func reviewsLeft() {
        let retryAt = Self.now.addingTimeInterval(7200)
        #expect(CoachContent.reviewsLeftText(status(left: 3), retryAt: nil) == "3 of 5 reviews left.")
        #expect(CoachContent.reviewsLeftText(status(left: 0), retryAt: retryAt)
            == "No reviews left. Try again after \(CoachStatus.timeText(retryAt)).")
        #expect(CoachContent.reviewsLeftText(status(left: 0), retryAt: nil) == "No reviews left right now.")
    }
}
