import FittCore
import Foundation
import Testing
@testable import FittAPI
@testable import FittUI

@Suite("Coach")
@MainActor
struct CoachTests {
    nonisolated static let now = Date(timeIntervalSince1970: 1_800_000_000)
    nonisolated static let reviewPath = "/api/users/7/coach/review"
    nonisolated static let reviewJSON = #"{"review":"Bench is **up**.","sessionsReviewed":8,"generatedAt":"2026-12-31T04:00:00Z","reviewsLeft":4}"#

    nonisolated static func statusJSON(
        available: Bool = true, granted: Bool = true, version: Int = 1, left: Int = 5, retryAfter: Int = 0
    ) -> String {
        #"{"available":\#(available),"consentGranted":\#(granted),"consentVersion":\#(version),"reviewsLeft":\#(left),"dailyLimit":5,"retryAfterSeconds":\#(retryAfter)}"#
    }

    /// Signed-in user 7 with the coach's status loaded. After that, requests go to `answer`.
    func model(
        _ server: StubServer, status: String = statusJSON(), wait: FakeReviewWait? = nil,
        pause: @escaping @Sendable (Duration) async -> Void = { _ in }, then answer: @escaping @Sendable (RecordedRequest) -> StubResponse
    ) async -> AppModel {
        let now = Self.now
        server.respond { request in
            request.path.hasSuffix("/coach") ? .json(200, status)
                : .json(200, #"{"biometricsComplete":true,"goalsComplete":true,"onboardingComplete":true}"#)
        }
        let store = InMemoryTokenStore(token: makeToken(userId: 7, expiresAt: now.addingTimeInterval(600)))
        let model = AppModel(backend: server.backend(tokenStore: store), tokenStore: store, reviewWait: wait, now: { now }, pause: pause)
        await model.start()
        await model.loadCoach()
        server.respond(answer)
        return model
    }

    private func reviews(_ server: StubServer) -> Int {
        server.requests.count { $0.path == Self.reviewPath }
    }

    private func problem(_ status: Int, _ detail: String, code: String? = nil) -> StubResponse {
        let properties = code.map { #","properties":{"code":"\#($0)"}"# } ?? ""
        return .json(status, #"{"status":\#(status),"detail":"\#(detail)"\#(properties)}"#)
    }

    // MARK: Backend

    @Test("the four coach calls use the server's routes")
    func routes() async throws {
        let server = StubServer()
        let backend = server.backend(tokenStore: InMemoryTokenStore(token: "stored"))
        server.respond { request in
            switch request.method + request.path {
            case "GET/api/users/7/coach": .json(200, Self.statusJSON(left: 0, retryAfter: 90))
            case "POST" + Self.reviewPath: .json(200, Self.reviewJSON)
            default: StubResponse(status: 204)
            }
        }

        let status = try await backend.coachStatus(userId: 7)
        try await backend.grantCoachConsent(version: 1, userId: 7)
        try await backend.withdrawCoachConsent(userId: 7)
        let review = try await backend.coachReview(userId: 7)

        #expect(status.reviewsLeft == 0)
        #expect(status.retryAfterSeconds == 90)
        #expect(review == CoachReview(review: "Bench is **up**.", sessionsReviewed: 8, reviewsLeft: 4))
        #expect(server.requests.map { "\($0.method) \($0.path)" } == [
            "GET /api/users/7/coach", "POST /api/users/7/coach/consent",
            "DELETE /api/users/7/coach/consent", "POST /api/users/7/coach/review",
        ])
        #expect(String(decoding: server.requests[1].body, as: UTF8.self) == #"{"version":1}"#)
        // The server decides what is sent to the model, so the app sends nothing.
        #expect(server.requests[3].body.isEmpty)
    }

    @Test("a review waits longer than the server's 60 seconds, other calls do not")
    func reviewTimeout() async throws {
        let server = StubServer()
        let backend = server.backend(tokenStore: InMemoryTokenStore(token: "stored"))
        server.respond { $0.method == "GET" ? .json(200, Self.statusJSON()) : .json(200, Self.reviewJSON) }

        _ = try await backend.coachStatus(userId: 7)
        _ = try await backend.coachReview(userId: 7)

        #expect(server.requests.map(\.timeout) == [60, 90])
    }

    @Test("a review that got no answer, or a server error, is sent once", arguments: [nil, 500, 502, 503, 504])
    func reviewIsNeverRepeated(status: Int?) async {
        let server = StubServer()
        if let status { server.respond { _ in StubResponse(status: status) } }
        // A refresh token is stored, so a repeat would be possible.
        let store = InMemoryTokenStore(token: "access-1", refreshToken: "refresh-1")

        await #expect(throws: BackendError.self) {
            try await server.backend(tokenStore: store).coachReview(userId: 7)
        }

        #expect(server.requests.map(\.path) == [Self.reviewPath])
    }

    @Test("after a 401, which the server answers before the coach, a review is sent once more and no further")
    func reviewAfterUnauthorized() async {
        let server = StubServer()
        server.respond { request in
            request.path.hasSuffix("/refresh")
                ? .json(200, #"{"token":"access-2","refreshToken":"refresh-2"}"#) : StubResponse(status: 401)
        }
        let store = InMemoryTokenStore(token: "access-1", refreshToken: "refresh-1")

        await #expect(throws: BackendError.unauthorized) {
            try await server.backend(tokenStore: store).coachReview(userId: 7)
        }

        #expect(reviews(server) == 2)
    }

    // MARK: Agreement

    @Test("agreeing sends the version built in beside the text, never the one the server named")
    func agreeSendsOwnVersion() async throws {
        let server = StubServer()
        let model = await model(server, status: Self.statusJSON(granted: false, version: 2)) { _ in StubResponse(status: 204) }

        await model.setCoachConsent(true)

        let sent = try #require(server.requests.last)
        #expect(String(decoding: sent.body, as: UTF8.self) == #"{"version":\#(CoachConsent.version)}"#)
        #expect(model.coachStatus?.consentGranted == true)
    }

    @Test("a refused wording is not sent again: the status is read and the screen asks for an update")
    func wordingChanged() async {
        let server = StubServer()
        let changed = problem(409, "The coach's consent text has changed", code: "COACH_CONSENT_VERSION")
        let model = await model(server, status: Self.statusJSON(granted: false)) { request in
            request.method == "GET" ? .json(200, Self.statusJSON(granted: false, version: 2)) : changed
        }

        await model.setCoachConsent(true)

        #expect(server.requests.count { $0.path.hasSuffix("/consent") } == 1)
        #expect(model.coachStatus?.canAskForConsent == false)
        #expect(model.coachProblem == nil)
    }

    @Test("taking the agreement back removes the review on screen")
    func withdraw() async {
        let server = StubServer()
        let model = await model(server) { $0.method == "DELETE" ? StubResponse(status: 204) : .json(200, Self.reviewJSON) }
        await model.askCoach()
        #expect(model.coachReview != nil)

        await model.setCoachConsent(false)

        #expect(model.coachStatus?.consentGranted == false)
        #expect(model.coachReview == nil)
        #expect(!model.isWorking)
    }

    @Test("an agreement that could not be taken back still shows as given, with the reason")
    func withdrawFails() async {
        let server = StubServer()
        let model = await model(server) { _ in StubResponse(status: 500) }

        await model.setCoachConsent(false)

        #expect(model.coachStatus?.consentGranted == true)
        #expect(model.coachProblem != nil)
        #expect(model.errorMessage == nil)
    }

    @Test("a status read that is older than a change to the agreement does not undo it")
    func staleStatus() async {
        let server = StubServer()
        let model = await model(server) { _ in StubResponse(status: 204) }
        server.respond { request in
            guard request.method == "GET" else { return StubResponse(status: 204) }
            var answer = StubResponse.json(200, Self.statusJSON(granted: true))
            answer.before = { await model.setCoachConsent(false) }
            return answer
        }

        await model.loadCoach()

        #expect(model.coachStatus?.consentGranted == false)
    }

    // MARK: Asking

    @Test("an answer is shown and the count goes down")
    func answer() async {
        let server = StubServer()
        let model = await model(server) { _ in .json(200, Self.reviewJSON) }

        await model.askCoach()

        #expect(model.coachReview?.sessionsReviewed == 8)
        #expect(model.coachStatus?.reviewsLeft == 4)
        #expect(!model.isAskingCoach)
    }

    @Test("a second tap while a review is out sends nothing, and the rest of the app stays usable")
    func oneReviewAtATime() async {
        let server = StubServer()
        let model = await model(server) { _ in StubResponse(status: 500) }
        let wasWorking = Locked(true)
        server.respond { _ in
            var answer = StubResponse.json(200, Self.reviewJSON)
            answer.before = {
                #expect(model.isAskingCoach)
                wasWorking.withLock { $0 = model.isWorking }
                await model.askCoach()
            }
            return answer
        }

        await model.askCoach()

        #expect(reviews(server) == 1)
        #expect(wasWorking.withLock { $0 } == false)
    }

    @Test("a failed review is shown on the coach screen only, sent once, and the count is read again")
    func reviewFails() async {
        let server = StubServer()
        let failed = problem(502, "The coach could not answer right now")
        let model = await model(server) { $0.method == "GET" ? .json(200, Self.statusJSON(left: 4)) : failed }

        await model.askCoach()

        // The server counts a review before it asks the model, so this one is used up.
        #expect(model.coachReviewProblem == "The coach could not answer right now. The review was counted.")
        #expect(model.errorMessage == nil)
        #expect(model.coachStatus?.reviewsLeft == 4)
        #expect(reviews(server) == 1)
        // Reading the status again, as on the way back to the screen, keeps the message.
        await model.loadCoach()
        #expect(model.coachReviewProblem != nil)
    }

    @Test("a review with no answer says it may have been counted", arguments: [URLError.Code.timedOut, .networkConnectionLost])
    func reviewGetsNoAnswer(_ failure: URLError.Code) async {
        let server = StubServer()
        let model = await model(server) { _ in .failing(failure) }

        await model.askCoach()

        #expect(model.coachReviewProblem == "No answer came back. The review may still have been counted.")
        #expect(!model.isAskingCoach)
        #expect(reviews(server) == 1)
    }

    @Test("a review that never reached the server says that none was used",
          arguments: [URLError.Code.notConnectedToInternet, .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed])
    func reviewNeverSent(_ failure: URLError.Code) async throws {
        let server = StubServer()
        let model = await model(server) { _ in .failing(failure) }

        await model.askCoach()

        let message = try #require(model.coachReviewProblem)
        #expect(message.contains("No review was used"))
        #expect(!message.contains("counted"))
    }

    @Test("a session that could not be renewed before the review went out says that none was used",
          arguments: [StubResponse.failing(.timedOut), .failing(.notConnectedToInternet), StubResponse(status: 503)])
    func renewalFailsBeforeReview(_ answer: StubResponse) async {
        let server = StubServer()
        server.respond { _ in answer }
        let expired = makeToken(userId: 7, expiresAt: Self.now.addingTimeInterval(-60))
        let store = InMemoryTokenStore(token: expired, refreshToken: "refresh-1")
        let now = Self.now

        await #expect(throws: BackendError.notSent) {
            try await server.backend(tokenStore: store, now: { now }).coachReview(userId: 7)
        }

        #expect(reviews(server) == 0)
        #expect(server.requests.count == 1)
    }

    @Test("a session the server refuses to renew is over, before a review as anywhere else")
    func renewalRefusedBeforeReview() async {
        let server = StubServer()
        server.respond { _ in StubResponse(status: 401) }
        let store = InMemoryTokenStore(token: "access-1", refreshToken: "refresh-1")

        await #expect(throws: BackendError.unauthorized) {
            try await server.backend(tokenStore: store).coachReview(userId: 7)
        }
    }

    @Test("only the review tells never sent apart: other calls stay offline")
    func otherCallsStayTransport() async {
        let server = StubServer()

        await #expect(throws: BackendError.transport) {
            try await server.backend(tokenStore: InMemoryTokenStore(token: "stored")).coachStatus(userId: 7)
        }
    }

    @Test("an answer the app cannot use says the review may have been counted", arguments: [
        StubResponse(status: 500), StubResponse(status: 502), StubResponse(status: 504),
        .json(500, #"{"status":500,"detail":"An unexpected error occurred"}"#), .json(200, "not a review"),
    ])
    func unusableAnswer(_ answer: StubResponse) async throws {
        let server = StubServer()
        let model = await model(server) { $0.method == "GET" ? .json(200, Self.statusJSON(left: 4)) : answer }

        await model.askCoach()

        #expect(try #require(model.coachReviewProblem).contains("may still have been counted"))
    }

    @Test("a coach that is switched off says so, and counts nothing")
    func coachSwitchedOff() async {
        let server = StubServer()
        let off = problem(503, "The coach is not set up on this server")
        let model = await model(server) { $0.method == "GET" ? .json(200, Self.statusJSON()) : off }

        await model.askCoach()

        #expect(model.coachReviewProblem == "The coach is not set up on this server")
    }

    @Test("the last review used reads when the next one comes back")
    func lastReviewUsed() async {
        let server = StubServer()
        let last = Self.reviewJSON.replacingOccurrences(of: #""reviewsLeft":4"#, with: #""reviewsLeft":0"#)
        let model = await model(server) { $0.method == "GET" ? .json(200, Self.statusJSON(left: 0, retryAfter: 3600)) : .json(200, last) }

        await model.askCoach()

        #expect(model.coachReview != nil)
        #expect(model.coachRetryAt == Self.now.addingTimeInterval(3600))
    }

    @Test("a 429 says when to try again")
    func limited() async throws {
        let server = StubServer()
        let model = await model(server) { request in
            request.method == "GET" ? .json(200, Self.statusJSON(left: 0, retryAfter: 7200))
                : StubResponse(status: 429, headers: ["Retry-After": "7200"])
        }

        await model.askCoach()

        let time = CoachStatus.timeText(Self.now.addingTimeInterval(7200))
        #expect(try #require(model.coachReviewProblem).contains(time))
        #expect(model.coachRetryAt == Self.now.addingTimeInterval(7200))
    }

    @Test("an agreement taken back on another device brings the question back")
    func consentGone() async {
        let server = StubServer()
        let refused = problem(403, "Agree to share your training with the coach first", code: "COACH_CONSENT_REQUIRED")
        // The read after it fails: the refusal alone is enough to ask again.
        let model = await model(server) { $0.method == "GET" ? StubResponse(status: 500) : refused }

        await model.askCoach()

        #expect(model.coachStatus?.consentGranted == false)
        #expect(model.coachStatus?.canAskForConsent == true)
        #expect(model.coachReviewProblem == nil)
    }

    @Test("an agreement to an older wording leads to the update page, not to a question the server refuses")
    func consentOutdated() async {
        let server = StubServer()
        let refused = problem(403, "Agree to share your training with the coach first", code: "COACH_CONSENT_REQUIRED")
        let model = await model(server) { request in
            request.method == "GET" ? .json(200, Self.statusJSON(granted: false, version: 2)) : refused
        }

        await model.askCoach()

        #expect(model.coachStatus?.consentGranted == false)
        #expect(model.coachStatus?.canAskForConsent == false)
    }

    @Test("an old failure is gone when the screen is opened again, but not while a review is out")
    func oldFailureIsCleared() async {
        let server = StubServer()
        let model = await model(server) { _ in StubResponse(status: 500) }
        await model.askCoach()
        #expect(model.coachReviewProblem != nil)

        model.clearCoachReviewProblem()

        #expect(model.coachReviewProblem == nil)
    }

    @Test("the status is read again when the next review comes back")
    func retryTimeReached() async {
        let server = StubServer()
        let waited = Locked<[Duration]>([])
        let model = await model(
            server, status: Self.statusJSON(left: 0, retryAfter: 90), pause: { time in waited.withLock { $0.append(time) } }
        ) { _ in .json(200, Self.statusJSON(left: 1)) }

        await model.waitForCoachRetry()

        #expect(waited.withLock { $0 } == [.seconds(90)])
        #expect(model.coachStatus?.reviewsLeft == 1)
        #expect(model.coachRetryAt == nil)
        // With reviews left there is nothing to wait for.
        let sent = server.requests.count
        await model.waitForCoachRetry()
        #expect(server.requests.count == sent)
    }

    @Test("a status read that fails at that time is tried again every minute until one answers")
    func retryTimeReadFails() async {
        let server = StubServer()
        let waited = Locked<[Duration]>([])
        let model = await model(
            server, status: Self.statusJSON(left: 0, retryAfter: 90), pause: { time in waited.withLock { $0.append(time) } }
        ) { _ in waited.withLock { $0.count } < 3 ? .failing(.notConnectedToInternet) : .json(200, Self.statusJSON(left: 1)) }

        await model.waitForCoachRetry()

        #expect(waited.withLock { $0 } == [.seconds(90), .seconds(60), .seconds(60)])
        #expect(model.coachStatus?.reviewsLeft == 1)
        #expect(model.coachProblem == nil)
    }

    @Test("a wait whose screen went away stops trying")
    func retryIsCancelled() async {
        let server = StubServer()
        let waiting = Locked<Task<Void, Never>?>(nil)
        let waits = Locked(0)
        let model = await model(server, status: Self.statusJSON(left: 0, retryAfter: 90), pause: { _ in
            // The screen goes away during the second wait.
            if waits.withLock({ $0 += 1; return $0 }) == 2 { waiting.withLock { $0?.cancel() } }
        }) { _ in .failing(.notConnectedToInternet) }
        let before = server.requests.count

        let task = Task { await model.waitForCoachRetry() }
        waiting.withLock { $0 = task }
        await task.value

        #expect(waits.withLock { $0 } == 2)
        #expect(server.requests.count == before + 1)
    }

    @Test("a review that is back takes the message about the limit away, and no other message", arguments: [429, 502])
    func limitMessageIsCleared(status: Int) async {
        let server = StubServer()
        let used = Self.statusJSON(left: 0, retryAfter: 90)
        let model = await model(server, status: used) { request in
            request.method == "GET" ? .json(200, used)
                : StubResponse(status: status, headers: ["Retry-After": "90"])
        }
        await model.askCoach()
        #expect(model.coachReviewProblem != nil)
        server.respond { _ in .json(200, Self.statusJSON(left: 1)) }

        await model.waitForCoachRetry()

        #expect(model.coachStatus?.reviewsLeft == 1)
        #expect((model.coachReviewProblem == nil) == (status == 429))
    }

    @Test("a wait for the next review that outlives its session reads nothing")
    func retryAfterSignOut() async {
        let server = StubServer()
        let signOut = Locked<(@MainActor @Sendable () async -> Void)?>(nil)
        let model = await model(
            server, status: Self.statusJSON(left: 0, retryAfter: 90), pause: { _ in await signOut.withLock { $0 }?() }
        ) { _ in StubResponse(status: 204) }
        signOut.withLock { $0 = { await model.signOut() } }
        let before = server.requests.count { $0.path.hasSuffix("/coach") }

        await model.waitForCoachRetry()

        #expect(server.requests.count { $0.path.hasSuffix("/coach") } == before)
    }

    @Test("a workout finished elsewhere replaces the page for no workouts")
    func emptyHistoryIsReadAgain() async {
        let server = StubServer()
        let model = await model(server) { _ in .json(200, "[]") }
        // A history that was never read is not an empty one.
        await model.reloadEmptyHistory()
        #expect(model.history == nil)
        await model.loadSessions()
        #expect(model.history?.isEmpty == true)

        server.respond { _ in StubResponse(status: 500) }
        await model.reloadEmptyHistory()
        #expect(model.history?.isEmpty == true)
        #expect(model.errorMessage == nil)

        server.respond { _ in
            .json(200, #"[{"id":12,"ownerUserId":7,"planId":null,"startedAt":"2026-11-16T05:20:32Z","finishedAt":"2026-11-16T06:00:00Z","notes":null,"exerciseEntries":[]}]"#)
        }
        await model.reloadEmptyHistory()
        #expect(model.history?.map(\.id) == [12])
    }

    @Test("an answer that lands after the agreement was taken back is not shown")
    func answerAfterWithdrawal() async {
        let server = StubServer()
        let model = await model(server) { _ in StubResponse(status: 204) }
        server.respond { request in
            guard request.path == Self.reviewPath else { return StubResponse(status: 204) }
            var answer = StubResponse.json(200, Self.reviewJSON)
            answer.before = { await model.setCoachConsent(false) }
            return answer
        }

        await model.askCoach()

        #expect(model.coachReview == nil)
        #expect(model.coachStatus?.reviewsLeft == 4)
    }

    @Test("sign-out clears the review, its count, its time and its messages")
    func signOutClearsTheCoach() async {
        let server = StubServer()
        let last = Self.reviewJSON.replacingOccurrences(of: #""reviewsLeft":4"#, with: #""reviewsLeft":0"#)
        let model = await model(server) { $0.method == "GET" ? .json(200, Self.statusJSON(left: 0, retryAfter: 3600)) : .json(200, last) }
        await model.askCoach()
        server.respond { _ in StubResponse(status: 500) }
        await model.askCoach()
        #expect(model.coachReview != nil)
        #expect(model.coachRetryAt != nil)
        #expect(model.coachReviewProblem != nil)
        #expect(model.coachProblem != nil)

        await model.signOut()

        #expect(model.coachStatus == nil)
        #expect(model.coachRetryAt == nil)
        #expect(model.coachReview == nil)
        #expect(model.coachReviewProblem == nil)
        #expect(model.coachProblem == nil)
        #expect(!model.isAskingCoach)
    }

    @Test("signing out while a review is out drops the answer and everything the coach held")
    func answerAfterSignOut() async {
        let server = StubServer()
        let model = await model(server) { _ in StubResponse(status: 204) }
        server.respond { request in
            guard request.path == Self.reviewPath else { return StubResponse(status: 204) }
            var answer = StubResponse.json(200, Self.reviewJSON)
            answer.before = { await model.signOut() }
            return answer
        }

        await model.askCoach()

        #expect(model.phase == .signedOut)
        #expect(model.coachReview == nil)
        #expect(model.coachStatus == nil)
        #expect(!model.isAskingCoach)
    }

    @Test("a status read that lands after sign-out leaves nothing for the next user")
    func statusAfterSignOut() async {
        let server = StubServer()
        let model = await model(server) { _ in StubResponse(status: 204) }
        server.respond { request in
            guard request.path.hasSuffix("/coach") else { return StubResponse(status: 204) }
            var answer = StubResponse.json(200, Self.statusJSON())
            answer.before = { await model.signOut() }
            return answer
        }

        await model.loadCoach()

        #expect(model.phase == .signedOut)
        #expect(model.coachStatus == nil)
    }

    @Test("a review refused for good ends the session")
    func sessionOver() async {
        let server = StubServer()
        let model = await model(server) { _ in StubResponse(status: 401) }

        await model.askCoach()

        #expect(model.phase == .signedOut)
        #expect(model.errorMessage == "Your session ended. Sign in again.")
        #expect(!model.isAskingCoach)
    }

    // MARK: What the text says

    @Test("the time shown is never before the review is back")
    func timeIsRoundedUp() {
        let minute = Date(timeIntervalSinceReferenceDate: 60 * 13_000_000)
        #expect(CoachStatus.timeText(minute) == minute.formatted(date: .abbreviated, time: .shortened))
        #expect(CoachStatus.timeText(minute.addingTimeInterval(1)) == CoachStatus.timeText(minute.addingTimeInterval(60)))
        #expect(CoachStatus.timeText(minute.addingTimeInterval(1)) != CoachStatus.timeText(minute))
    }

    @Test("an answer is split at its blank lines and keeps every other character")
    func paragraphs() {
        func parts(_ text: String) -> [String] { CoachReview(review: text, sessionsReviewed: 1, reviewsLeft: 1).paragraphs }
        #expect(parts("One.\n\nTwo **bold**.\n- a\n- b\n \n\nThree.\n") == ["One.", "Two **bold**.\n- a\n- b", "Three."])
        #expect(parts("One.\r\n\r\nTwo.") == ["One.", "Two."])
        #expect(parts("One.") == ["One."])
    }

    @Test("the agreement names what is sent and who receives it")
    func consentText() {
        #expect(CoachConsent.text.contains("recent workouts and your goal"))
        #expect(CoachConsent.recipient.contains("Anthropic"))
    }

    @Test("the answer says how many sessions it is based on")
    func basis() {
        #expect(CoachReview(review: "", sessionsReviewed: 1, reviewsLeft: 4).basisText == "Based on your last session.")
        #expect(CoachReview(review: "", sessionsReviewed: 8, reviewsLeft: 4).basisText == "Based on your last 8 sessions.")
    }
}
