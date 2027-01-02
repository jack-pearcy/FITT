import FittCore
import Foundation

/// What can go wrong on a call to the FITT API.
public enum BackendError: Error, Equatable, Sendable {
    /// 401. On login the credentials were wrong; anywhere else the token is missing or expired.
    case unauthorized
    /// 429 from the auth rate limiter or the coach's daily limit, with the server's Retry-After in seconds when present.
    case rateLimited(retryAfter: Int?)
    /// Any other 4xx or 5xx that came with a problem body.
    case problem(status: Int, APIProblem)
    /// A status outside 2xx with no readable body.
    case unexpectedStatus(Int)
    /// The response was 2xx but the body did not match the expected type.
    case undecodableResponse
    /// The request never got an HTTP response (offline, timeout, TLS failure).
    case transport
    /// A paid call that never left the phone, so it cost nothing. Only the coach
    /// review throws it: other calls do not need to know the difference.
    case notSent
    /// 409 on start: a workout is already open, on this device or another, and
    /// the server names it so the caller can resume it instead.
    case openSessionExists(openSessionId: Int64)
}

/// The id a 409 on start carries. The server writes problem properties under
/// `properties`; a top-level `openSessionId` is read too, in case that changes.
struct OpenSessionConflict: Decodable {
    let openSessionId: Int64

    private enum CodingKeys: String, CodingKey {
        case openSessionId, properties
    }

    private struct Properties: Decodable {
        let openSessionId: Int64?
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let nested = try container.decodeIfPresent(Properties.self, forKey: .properties)?.openSessionId {
            openSessionId = nested
        } else {
            openSessionId = try container.decode(Int64.self, forKey: .openSessionId)
        }
    }
}

/// Every call the app makes to the FITT API goes through this type.
public struct Backend: Sendable {
    private let transport: Transport
    private let tokenStore: any TokenStore
    private let refresher: TokenRefresher
    private let now: @Sendable () -> Date

    public init(
        config: BackendConfig,
        tokenStore: any TokenStore,
        session: URLSession = .shared,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        let transport = Transport(config: config, session: session)
        self.transport = transport
        self.tokenStore = tokenStore
        self.refresher = TokenRefresher(transport: transport, tokenStore: tokenStore)
        self.now = now
    }

    // MARK: Auth

    public func login(_ credentials: Credentials) async throws -> SessionTokens {
        let response: TokenResponse = try await send("POST", "/api/identity/auth/login", body: credentials, authenticated: false)
        return SessionTokens(response)
    }

    public func register(_ credentials: Credentials) async throws -> SessionTokens {
        let response: TokenResponse = try await send("POST", "/api/identity/auth/register", body: credentials, authenticated: false)
        return SessionTokens(response)
    }

    /// Tells the server to end the login this refresh token belongs to.
    public func logout(refreshToken: String) async throws {
        _ = try await perform("POST", "/api/identity/auth/logout", body: RefreshRequest(refreshToken: refreshToken), authenticated: false)
    }

    // MARK: Connecting a second device

    /// Asks the server for a code that lets a second device, the watch, sign in
    /// with a session of its own.
    ///
    /// The server wants the refresh token as well as the access token, so a
    /// stolen access token alone cannot be turned into a long-lived session.
    /// That is why this does not go through `perform`: a refresh replaces the
    /// refresh token, so the body has to be built after any refresh, not before.
    public func deviceLinkCode() async throws -> DeviceLinkCode {
        // A Keychain that cannot be read (a locked phone) is an error, not a signed-out user.
        guard var tokens = try tokenStore.read(), tokens.refreshToken != nil else {
            throw BackendError.unauthorized
        }
        if isExpired(tokens.accessToken) {
            tokens = try await refresher.refresh(replacing: tokens.accessToken)
        }
        do {
            return try await sendDeviceLinkRequest(with: tokens)
        } catch BackendError.unauthorized {
            // Either token may be the stale one. One refresh renews both.
            let renewed = try await refresher.refresh(replacing: tokens.accessToken)
            return try await sendDeviceLinkRequest(with: renewed)
        }
    }

    private func sendDeviceLinkRequest(with tokens: SessionTokens) async throws -> DeviceLinkCode {
        guard let refreshToken = tokens.refreshToken,
              let claims = try? TokenClaims(token: tokens.accessToken) else {
            throw BackendError.unauthorized
        }
        let body = try JSONEncoder().encode(RefreshRequest(refreshToken: refreshToken))
        let data = try await transport.send(
            "POST", "/api/users/\(claims.userId)/identity/device-link", body: body, accessToken: tokens.accessToken)
        guard let code = try? JSONDecoder().decode(DeviceLinkCode.self, from: data) else {
            throw BackendError.undecodableResponse
        }
        return code
    }

    /// Trades a code from `deviceLinkCode()` for this device's own session. The
    /// caller stores the tokens. A 401 means the code was used, expired or wrong.
    public func redeemDeviceLink(code: String) async throws -> SessionTokens {
        let response: TokenResponse = try await send(
            "POST", "/api/identity/auth/device-link", body: DeviceLinkRedeem(code: code), authenticated: false)
        return SessionTokens(response)
    }

    /// Deletes the account and everything stored for it. The server answers 400
    /// with a message for `password` when the password is wrong. After a 204 every
    /// token of the account is dead, so the caller must forget the session.
    public func deleteAccount(_ deletion: AccountDeletion, userId: Int64) async throws {
        try await post("/api/users/\(userId)/identity/account/delete", body: deletion)
    }

    /// Changes the password. The server ends every session of the account,
    /// this one included, and answers with a new pair: the caller must store it,
    /// because the tokens it holds stop working the moment this returns.
    public func changePassword(_ change: PasswordChange, userId: Int64) async throws -> SessionTokens {
        let response: TokenResponse = try await send("POST", "/api/users/\(userId)/identity/account/password", body: change, authenticated: true)
        return SessionTokens(response)
    }

    // MARK: Onboarding

    public func onboardingStatus(userId: Int64) async throws -> OnboardingStatus {
        try await get("/api/users/\(userId)/identity/onboarding/status")
    }

    public func saveBiometrics(_ biometrics: Biometrics, userId: Int64) async throws {
        try await post("/api/users/\(userId)/identity/onboarding/biometrics", body: biometrics)
    }

    /// Maintenance calories, derived by the server from the saved biometrics.
    public func maintenanceCalories(userId: Int64) async throws -> Int {
        let response: Tdee = try await get("/api/users/\(userId)/identity/onboarding/tdee")
        return response.tdee
    }

    // MARK: Settings

    /// The saved biometrics, or nil when the server answers 404 because the
    /// user has saved none.
    public func biometrics(userId: Int64) async throws -> Biometrics? {
        do {
            return try await get("/api/users/\(userId)/identity/biometrics") as Biometrics
        } catch BackendError.problem(status: 404, _), BackendError.unexpectedStatus(404) {
            return nil
        }
    }

    /// Changes the units alone. The server answers 404 when no biometrics are saved.
    public func setUnits(_ units: UnitsPreference, userId: Int64) async throws {
        _ = try await perform("PUT", "/api/users/\(userId)/identity/biometrics/units", body: UnitsChange(unitsPreference: units), authenticated: true)
    }

    // MARK: Goals

    /// The saved goals. In automatic mode `calorieGoal` is the number the server worked out.
    public func goals(userId: Int64) async throws -> Goals {
        try await get("/api/users/\(userId)/identity/goals")
    }

    public func saveGoals(_ goals: Goals, userId: Int64) async throws {
        try await post("/api/users/\(userId)/identity/goals", body: goals)
    }

    // MARK: Workouts

    /// What to train next, from the active plan and the sessions finished so far.
    public func nextLift(userId: Int64) async throws -> NextLift {
        try await get("/api/users/\(userId)/next-lift")
    }

    public func workoutPlans(userId: Int64) async throws -> [WorkoutPlan] {
        try await get("/api/users/\(userId)/workout-plans")
    }

    /// Makes this the active plan. The server deactivates the previous one and
    /// returns the plan as it now stands.
    public func activatePlan(_ planId: Int64, userId: Int64) async throws -> WorkoutPlan {
        try await send("POST", "/api/users/\(userId)/workout-plans/\(planId)/activate", body: nil as NoBody?, authenticated: true)
    }

    /// The shared exercise library plus this user's custom exercises.
    public func exercises(userId: Int64) async throws -> [Exercise] {
        try await get("/api/users/\(userId)/exercises")
    }

    /// Creates an exercise only this user can see. The server answers with the
    /// exercise as stored, `custom` set to true.
    public func createExercise(_ exercise: NewExercise, userId: Int64) async throws -> Exercise {
        try await send("POST", "/api/users/\(userId)/exercises", body: exercise, authenticated: true)
    }

    /// Deletes a custom exercise. The server answers 409 when a plan or a logged
    /// session still uses it.
    public func deleteExercise(_ exerciseId: Int64, userId: Int64) async throws {
        _ = try await perform("DELETE", "/api/users/\(userId)/exercises/\(exerciseId)", body: nil as NoBody?, authenticated: true)
    }

    /// Creates a plan. The server stores it as not active.
    public func createPlan(_ plan: NewWorkoutPlan, userId: Int64) async throws -> WorkoutPlan {
        try await send("POST", "/api/users/\(userId)/workout-plans", body: plan, authenticated: true)
    }

    /// Replaces the whole plan: the server drops its days and rebuilds them from
    /// `plan`. Whether the plan is active does not change.
    ///
    /// The response body is not read. The server answers before the rebuilt days
    /// have ids, so they come back as null; the caller reads the plan again instead.
    public func updatePlan(_ plan: NewWorkoutPlan, planId: Int64, userId: Int64) async throws {
        _ = try await perform("PUT", "/api/users/\(userId)/workout-plans/\(planId)", body: plan, authenticated: true)
    }

    /// Sessions logged with the plan are kept.
    public func deletePlan(_ planId: Int64, userId: Int64) async throws {
        _ = try await perform("DELETE", "/api/users/\(userId)/workout-plans/\(planId)", body: nil as NoBody?, authenticated: true)
    }

    // MARK: Sessions

    /// Every session of this user, newest first.
    public func sessions(userId: Int64) async throws -> [WorkoutSession] {
        try await get("/api/users/\(userId)/workout-sessions")
    }

    /// The session started and not yet finished, on any device, or nil when the
    /// server answers 204 because there is none.
    public func openSession(userId: Int64) async throws -> WorkoutSession? {
        let data = try await perform("GET", "/api/users/\(userId)/workout-sessions/open", body: nil as NoBody?, authenticated: true)
        guard !data.isEmpty else { return nil }
        do {
            return try JSONDecoder().decode(WorkoutSession.self, from: data)
        } catch {
            throw BackendError.undecodableResponse
        }
    }

    public func session(_ sessionId: Int64, userId: Int64) async throws -> WorkoutSession {
        try await get("/api/users/\(userId)/workout-sessions/\(sessionId)")
    }

    /// Creates an empty session. Its exercises are added one by one with `addEntry`.
    /// Throws `openSessionExists` when the server already has one open.
    public func startSession(_ session: NewWorkoutSession, userId: Int64) async throws -> WorkoutSession {
        try await send("POST", "/api/users/\(userId)/workout-sessions", body: session, authenticated: true)
    }

    /// Adds an exercise with a new id. The watch calls this one.
    public func addEntry(exerciseId: Int64, sessionId: Int64, userId: Int64) async throws -> WorkoutSession {
        try await addEntry(exerciseId: exerciseId, sessionId: sessionId, userId: userId, clientId: UUID())
    }

    public func addEntry(exerciseId: Int64, sessionId: Int64, userId: Int64, clientId: UUID) async throws -> WorkoutSession {
        try await send("POST", "/api/users/\(userId)/workout-sessions/\(sessionId)/entries",
                       body: NewExerciseEntry(exerciseId: exerciseId, clientId: clientId), authenticated: true)
    }

    /// Removes an exercise from a session, along with the sets logged for it.
    public func removeEntry(_ entryId: Int64, sessionId: Int64, userId: Int64) async throws -> WorkoutSession {
        try await send("DELETE", "/api/users/\(userId)/workout-sessions/\(sessionId)/entries/\(entryId)", body: nil as NoBody?, authenticated: true)
    }

    public func logSet(_ set: LoggedSet, entryId: Int64, sessionId: Int64, userId: Int64) async throws -> WorkoutSession {
        try await send("POST", "/api/users/\(userId)/workout-sessions/\(sessionId)/entries/\(entryId)/sets", body: set, authenticated: true)
    }

    public func deleteSet(_ setId: Int64, entryId: Int64, sessionId: Int64, userId: Int64) async throws -> WorkoutSession {
        try await send("DELETE", "/api/users/\(userId)/workout-sessions/\(sessionId)/entries/\(entryId)/sets/\(setId)", body: nil as NoBody?, authenticated: true)
    }

    /// Replaces the reps, weight and RPE of a logged set. The server answers with the session.
    public func updateSet(_ set: EditedSet, setId: Int64, entryId: Int64, sessionId: Int64, userId: Int64) async throws -> WorkoutSession {
        try await send("PUT", "/api/users/\(userId)/workout-sessions/\(sessionId)/entries/\(entryId)/sets/\(setId)", body: set, authenticated: true)
    }

    /// Changes a finished session's start, finish and notes. The server answers with the session.
    public func updateSession(_ edit: SessionEdit, sessionId: Int64, userId: Int64) async throws -> WorkoutSession {
        try await send("PATCH", "/api/users/\(userId)/workout-sessions/\(sessionId)", body: edit, authenticated: true)
    }

    /// Marks the session finished. Safe to repeat: the server keeps the first finish time.
    public func finishSession(_ sessionId: Int64, finish: FinishSession, userId: Int64) async throws -> WorkoutSession {
        try await send("POST", "/api/users/\(userId)/workout-sessions/\(sessionId)/finish", body: finish, authenticated: true)
    }

    /// Replaces the notes of a session. The server answers with the session as stored.
    public func updateNotes(_ notes: SessionNotes, sessionId: Int64, userId: Int64) async throws -> WorkoutSession {
        try await send("PUT", "/api/users/\(userId)/workout-sessions/\(sessionId)/notes", body: notes, authenticated: true)
    }

    public func deleteSession(_ sessionId: Int64, userId: Int64) async throws {
        _ = try await perform("DELETE", "/api/users/\(userId)/workout-sessions/\(sessionId)", body: nil as NoBody?, authenticated: true)
    }

    // MARK: Progression

    /// What to do next for one exercise, worked out by the user's chosen model.
    public func suggestion(exerciseId: Int64, userId: Int64) async throws -> ProgressionSuggestion {
        try await get("/api/users/\(userId)/progression/suggestions", query: [URLQueryItem(name: "exerciseId", value: String(exerciseId))])
    }

    /// The chosen model. The server answers with double progression for a user
    /// who has never chosen one. The body is a bare JSON string, not an object.
    public func progressionModel(userId: Int64) async throws -> ProgressionModel {
        try await get("/api/users/\(userId)/progression/preference")
    }

    public func setProgressionModel(_ model: ProgressionModel, userId: Int64) async throws {
        _ = try await perform("PUT", "/api/users/\(userId)/progression/preference", body: ProgressionPreference(progressionModel: model), authenticated: true)
    }

    // MARK: Body weight

    /// Entries from the last `days` days (1 to 365), newest first.
    public func bodyWeights(userId: Int64, days: Int) async throws -> [BodyWeightEntry] {
        try await get("/api/users/\(userId)/measurements/weight", query: [URLQueryItem(name: "days", value: String(days))])
    }

    /// Zero when nothing was logged in the last seven days.
    public func bodyWeightAverage(userId: Int64) async throws -> Decimal {
        let response: BodyWeightAverage = try await get("/api/users/\(userId)/measurements/weight/average")
        return response.average
    }

    /// Logs a weight for a day, replacing that day's entry if there is one.
    public func logBodyWeight(_ entry: NewBodyWeight, userId: Int64) async throws -> BodyWeightEntry {
        try await send("POST", "/api/users/\(userId)/measurements/weight", body: entry, authenticated: true)
    }

    public func deleteBodyWeight(_ entryId: Int64, userId: Int64) async throws {
        _ = try await perform("DELETE", "/api/users/\(userId)/measurements/weight/\(entryId)", body: nil as NoBody?, authenticated: true)
    }

    // MARK: Coach

    /// Whether the coach can be asked, and how many reviews are left. Uses none.
    public func coachStatus(userId: Int64) async throws -> CoachStatus {
        try await get("/api/users/\(userId)/coach")
    }

    /// Stores the user's agreement to the wording with this version. The server
    /// answers 409 when it asks for another one.
    public func grantCoachConsent(version: Int, userId: Int64) async throws {
        try await post("/api/users/\(userId)/coach/consent", body: CoachConsentGrant(version: version))
    }

    public func withdrawCoachConsent(userId: Int64) async throws {
        _ = try await perform("DELETE", "/api/users/\(userId)/coach/consent", body: nil as NoBody?, authenticated: true)
    }

    /// Asks for one review. Every review is a paid call to the model, so a
    /// failure or a timeout is never sent again from here: only the user asks
    /// again. The one repeat is after a 401, which the server answers before the
    /// coach is reached, so nothing was paid for.
    public func coachReview(userId: Int64) async throws -> CoachReview {
        try await send("POST", "/api/users/\(userId)/coach/review", body: nil as NoBody?, authenticated: true, paid: true)
    }

    // MARK: Transport
    // `get`, `send`, `perform` and `NoBody` are not private, so that a group of
    // routes can live in a file of its own, such as Backend+Food.swift.

    /// Mirrors the backend `CoachConsentRequest` record.
    private struct CoachConsentGrant: Encodable {
        let version: Int
    }

    struct NoBody: Encodable {}

    /// Mirrors the backend `UpdateUnitsRequest` record.
    private struct UnitsChange: Encodable {
        let unitsPreference: UnitsPreference
    }

    func get<Response: Decodable>(_ path: String, query: [URLQueryItem] = []) async throws -> Response {
        try await send("GET", path, query: query, body: nil as NoBody?, authenticated: true)
    }

    /// For the write routes that answer 204 with no body.
    private func post(_ path: String, body: some Encodable) async throws {
        _ = try await perform("POST", path, body: body, authenticated: true)
    }

    func send<Response: Decodable>(
        _ method: String,
        _ path: String,
        query: [URLQueryItem] = [],
        body: (some Encodable)?,
        authenticated: Bool,
        paid: Bool = false
    ) async throws -> Response {
        let data = try await perform(method, path, query: query, body: body, authenticated: authenticated, paid: paid)
        do {
            return try JSONDecoder().decode(Response.self, from: data)
        } catch {
            throw BackendError.undecodableResponse
        }
    }

    /// A refresh that fails comes before the paid call, or after the server
    /// refused it with a 401, so nothing was paid for. A refused refresh still
    /// ends the session.
    private func renew(_ tokens: SessionTokens, paid: Bool) async throws -> SessionTokens {
        do {
            return try await refresher.refresh(replacing: tokens.accessToken)
        } catch let error as BackendError where paid && error != .unauthorized {
            throw BackendError.notSent
        }
    }

    /// Sends one request and returns the body of a 2xx response. Anything else throws a `BackendError`,
    /// except a token store that cannot be read, which throws its own error and sends nothing.
    ///
    /// For an authenticated route this also keeps the session alive: an access
    /// token that has expired is renewed first, and one the server rejects is
    /// renewed and the request sent once more. A 401 means the server did nothing
    /// with the request, so sending it again is safe even for a write.
    func perform(
        _ method: String,
        _ path: String,
        query: [URLQueryItem] = [],
        body: (some Encodable)?,
        authenticated: Bool,
        paid: Bool = false
    ) async throws -> Data {
        let bodyData = try body.map { try JSONEncoder().encode($0) }
        // The auth routes never get the token: a stale one would be rejected
        // before the credentials are even looked at.
        guard authenticated else {
            return try await transport.send(method, path, query: query, body: bodyData, accessToken: nil, paid: paid)
        }

        // A Keychain that cannot be read (a locked phone) throws its own error.
        // Sent without a token, the request would come back 401 and end the
        // session. Only an empty store goes on without one.
        var tokens = try tokenStore.read()
        if let current = tokens, current.refreshToken != nil, isExpired(current.accessToken) {
            tokens = try await renew(current, paid: paid)
        }
        do {
            return try await transport.send(method, path, query: query, body: bodyData, accessToken: tokens?.accessToken, paid: paid)
        } catch BackendError.unauthorized {
            guard let rejected = tokens, rejected.refreshToken != nil else {
                throw BackendError.unauthorized
            }
            let renewed = try await renew(rejected, paid: paid)
            return try await transport.send(method, path, query: query, body: bodyData, accessToken: renewed.accessToken, paid: paid)
        }
    }

    /// False for a token that cannot be read, so the server gets to judge it.
    private func isExpired(_ accessToken: String) -> Bool {
        guard let claims = try? TokenClaims(token: accessToken) else { return false }
        return claims.isExpired(at: now())
    }
}
