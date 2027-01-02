import FittAPI
import FittCore
import Foundation
import Observation

/// The single source of truth for app state. Screens read it and call its methods.
@MainActor
@Observable
public final class AppModel {
    public enum Phase: Equatable, Sendable {
        case loading
        case signedOut
        case signedIn(userId: Int64)
    }

    public private(set) var phase: Phase = .loading
    /// Nil until the server has answered, or when it could not be reached.
    public private(set) var onboarding: OnboardingStatus?
    /// Maintenance calories per day, once biometrics are saved and the server has been asked.
    public private(set) var maintenanceCalories: Int?
    /// The units the user works in. They come from the onboarding status, so they
    /// are right after a relaunch and on a second device. Metric until that loads.
    public private(set) var units = UnitsPreference.metric
    /// The saved body measures, for Settings. Nil until loaded.
    public private(set) var biometrics: Biometrics?
    /// True once the server has said this user has no biometrics saved.
    public private(set) var hasNoBiometrics = false
    public private(set) var isWorking = false
    public private(set) var errorMessage: String?
    /// True when the last error was that the server could not be reached.
    public private(set) var isOffline = false
    /// Something that went right and is worth saying once, such as "Your account
    /// was deleted." It is not an error and `clearErrors()` leaves it alone:
    /// screens clear errors when they appear, disappear and on every keystroke,
    /// and that would wipe it before it was read. It goes when the next sign in
    /// or registration starts.
    public private(set) var notice: String?
    /// Per-field messages from a 400, keyed by the request field name.
    public private(set) var fieldErrors: [String: String] = [:]

    /// What to train next. Nil until loaded.
    public private(set) var nextLift: NextLift?
    /// The user's plans. Nil until loaded, empty when there are none.
    public private(set) var plans: [WorkoutPlan]?

    /// The saved goals. Nil until loaded.
    public private(set) var goals: Goals?
    /// Body weight entries, newest first. Nil until loaded.
    public private(set) var weightEntries: [BodyWeightEntry]?
    /// Average of the last seven days. Nil until loaded, or when nothing was logged in them.
    public private(set) var weightAverage: Decimal?
    /// The workout in progress, if there is one. Rest ends with it, however it
    /// ends: finished, discarded, on the other device, or at sign-out.
    public private(set) var activeSession: WorkoutSession? {
        didSet {
            if activeSession == nil, restTimer != nil { skipRest() }
            if activeSession == nil { pickedTrainingDay = nil }
            // A new workout, started here or on another device, ends the last summary.
            if activeSession != nil { summary = nil }
        }
    }
    /// The plan day the open workout trains when the user picked one on Today.
    /// The server does not send the day back, so this lasts until the workout
    /// ends; after a relaunch `planTarget(forExercise:)` finds it in the plan.
    public private(set) var pickedTrainingDay: WorkoutPlanDay?
    /// The rest running after the last logged set. Nil when there is none.
    public private(set) var restTimer: RestTimer?
    /// The rest length chosen in Settings. Kept on this device only.
    public private(set) var restLength: TimeInterval
    /// Finished workouts, newest first. Nil until loaded.
    public private(set) var history: [WorkoutSession]?
    /// What the workout that was just finished adds up to, until the user closes it.
    public private(set) var summary: WorkoutSummary?
    /// The workout whose record was felt, so leaving the tab and coming back does not repeat it.
    @ObservationIgnored private var feltRecord: Int64?
    /// True while the workout screen's read of the history is out, so a second
    /// visit does not send another.
    @ObservationIgnored private var isLoadingHistory = false
    /// Goes up with each change to units or body measures the server accepts,
    /// so a read that was sent before the change can be told apart.
    @ObservationIgnored private var biometricsChanges = 0
    /// The model the server uses for suggestions. Nil until loaded.
    public private(set) var progressionModel: ProgressionModel?
    /// What to do next for an exercise, by exercise id. An exercise is missing
    /// until its suggestion has loaded, and stays missing if that load fails.
    public private(set) var suggestions: [Int64: ProgressionSuggestion] = [:]
    /// The exercise library. Nil until loaded.
    public private(set) var exercises: [Exercise]?

    /// Whether the coach can be asked, and how many reviews are left. Nil until loaded.
    public private(set) var coachStatus: CoachStatus?
    /// When a used review comes back. Nil while there are reviews left.
    public private(set) var coachRetryAt: Date?
    /// The last review. Kept in memory only, so it is gone when the app closes.
    public private(set) var coachReview: CoachReview?
    /// True while a review is out, which can take a minute. Kept apart from
    /// `isWorking`, so the wait does not stop the user from starting a workout.
    public private(set) var isAskingCoach = false
    /// Why the last review failed. The coach keeps its messages apart from
    /// `errorMessage`: a review can fail when another screen is already up.
    public private(set) var coachReviewProblem: String?
    /// True when `coachReviewProblem` came from a 429.
    @ObservationIgnored private var coachReviewWasLimited = false
    /// Why the coach's status could not be read, or the agreement not changed.
    public private(set) var coachProblem: CoachProblem?
    /// Goes up with each review answered and each change to the agreement, so a
    /// status read that was sent before it can be told apart.
    @ObservationIgnored private var coachChanges = 0

    /// What the user feels. The root view plays it.
    public let haptics: HapticEvents
    /// The food diary. It has a model of its own and lives by this one's session.
    public let food: FoodModel

    public var onboardingComplete: Bool? { onboarding?.onboardingComplete }

    private let backend: Backend
    private let tokenStore: any TokenStore
    private let now: @Sendable () -> Date
    /// Unsaved forms kept on the device. Nil keeps nothing, which is what the
    /// tests and previews get unless they pass a store.
    private let drafts: DraftStore?
    /// Waits between the reads that follow a resumed workout. The tests pass
    /// one that returns at once.
    private let pause: @Sendable (Duration) async -> Void
    /// The alert when rest is over. Nil schedules none, which is what the tests
    /// and previews get unless they pass one.
    private let restAlerts: (any RestAlerts)?
    private let reviewWait: (any ReviewWait)?
    /// The countdown on the Lock Screen and in the Dynamic Island. Nil shows
    /// none, which is what the tests and previews get unless they pass one.
    private let restActivities: (any RestActivities)?
    /// The exercise the running rest follows, shown beside the countdown.
    private var restExercise: String?
    private let deviceSettings: DeviceSettings
    /// The permission question and the scheduling that follows it. Kept so a
    /// newer rest, or a skip, can stop an older one that is still waiting.
    private(set) var restAlertTask: Task<Void, Never>?
    /// Waits for the running rest to end, so its end is felt on any screen.
    private(set) var restEndTask: Task<Void, Never>?

    public init(
        backend: Backend,
        tokenStore: any TokenStore,
        drafts: DraftStore? = nil,
        restAlerts: (any RestAlerts)? = nil,
        restActivities: (any RestActivities)? = nil,
        reviewWait: (any ReviewWait)? = nil,
        deviceSettings: DeviceSettings = DeviceSettings(),
        now: @escaping @Sendable () -> Date = { Date() },
        pause: @escaping @Sendable (Duration) async -> Void = { try? await Task.sleep(for: $0) }
    ) {
        self.backend = backend
        self.tokenStore = tokenStore
        self.drafts = drafts
        self.restAlerts = restAlerts
        self.restActivities = restActivities
        self.reviewWait = reviewWait
        self.deviceSettings = deviceSettings
        self.restLength = deviceSettings.restLength
        self.haptics = HapticEvents(deviceSettings: deviceSettings)
        self.now = now
        self.pause = pause
        food = FoodModel(backend: backend, haptics: haptics, drafts: drafts, now: now, pause: pause)
        food.sessionRefused = { [weak self] in
            guard let self else { return }
            show(.unauthorized, duringSignIn: false, session: sessionEpoch)
        }
    }

    /// What to say when the Keychain cannot be read, as on a phone that has
    /// not been unlocked since it started.
    static let keychainLockedMessage = "Unlock your iPhone to continue."

    /// Restores the session from the Keychain on launch. Also the retry when
    /// the Keychain could not be read.
    public func start() async {
        let stored: SessionTokens?
        do {
            stored = try tokenStore.read()
        } catch {
            // A Keychain that cannot be read says nothing about the session.
            // It stays stored, with every draft, until the user tries again.
            phase = .loading
            errorMessage = Self.keychainLockedMessage
            return
        }
        errorMessage = nil
        // An expired access token is fine while a refresh token is stored:
        // the backend client renews it on the first request.
        guard let tokens = stored,
              let claims = try? TokenClaims(token: tokens.accessToken),
              tokens.refreshToken != nil || !claims.isExpired(at: now())
        else {
            endSession()
            return
        }
        food.begin(userId: claims.userId)
        phase = .signedIn(userId: claims.userId)
        await loadOnboardingStatus(userId: claims.userId)
    }

    public func signIn(email: String, password: String) async {
        notice = nil
        await authenticate { try await self.backend.login(Credentials(email: email, password: password)) }
    }

    public func register(email: String, password: String) async {
        notice = nil
        if let problem = PasswordRule.problem(with: password) {
            errorMessage = nil
            refuse(["password": problem])
            return
        }
        await authenticate { try await self.backend.register(Credentials(email: email, password: password)) }
    }

    /// The user chose to sign out. The device forgets the session first, so the
    /// screen changes at once, then the server is told to end the login. That
    /// call is best effort: offline, the refresh token simply expires unused.
    /// A Keychain that cannot be read or cannot delete the session leaves the
    /// user signed in and says so: shown as signed out, the session would come
    /// back at the next launch.
    public func signOut() async {
        let refreshToken: String?
        do {
            refreshToken = try tokenStore.read()?.refreshToken
        } catch {
            errorMessage = Self.keychainLockedMessage
            haptics.play(.failed)
            return
        }
        if !endSession(onlyIfForgotten: true) {
            errorMessage = "This device could not forget the session. Try signing out again."
            haptics.play(.failed)
        }
        // The server ends the login either way: the user asked to leave, and a token
        // this device could not delete then dies at its next refresh.
        if let refreshToken {
            try? await backend.logout(refreshToken: refreshToken)
        }
    }

    /// Deletes the account on the server, then forgets the session here. The order
    /// is the reverse of sign out on purpose: the device keeps the session until
    /// the server has confirmed, so the user is never told an account is gone
    /// while it still exists. Returns true when the account was deleted.
    public func deleteAccount(password: String) async -> Bool {
        guard case .signedIn = phase else { return false }
        clearErrors()
        guard !password.isEmpty else {
            refuse(["password": "Enter your password"])
            return false
        }
        let epoch = startWorking()
        defer { stopWorking(epoch) }
        var deleted = false
        // A deletion that lands after sign-out must not end the next user's session.
        let stillCurrent = await load(asked: true) { userId in
            try await self.backend.deleteAccount(AccountDeletion(password: password), userId: userId)
            deleted = true
        }
        guard deleted, stillCurrent else { return false }
        // The account is gone on the server, so the session ends here even if
        // the Keychain could not delete it: the next launch is refused anyway.
        endSession()
        notice = "Your account was deleted."
        haptics.play(.removed)
        return true
    }

    /// Changes the password and keeps this device signed in with the pair the
    /// server hands back. Every other device is signed out by the server.
    /// Returns true when the password was changed and the new session is stored.
    public func changePassword(current: String, new: String) async -> Bool {
        guard case .signedIn = phase else { return false }
        clearErrors()
        var problems: [String: String] = [:]
        if current.isEmpty {
            problems["currentPassword"] = "Enter your current password"
        }
        if let problem = PasswordRule.problem(with: new) {
            problems["newPassword"] = problem
        } else if new == current {
            problems["newPassword"] = "New password must be different from the current one"
        }
        guard problems.isEmpty else {
            refuse(problems)
            return false
        }
        let epoch = startWorking()
        defer { stopWorking(epoch) }
        var issued: SessionTokens?
        // A new pair that lands after sign-out belongs to an ended session: storing
        // it would bring that account back at the next launch.
        let stillCurrent = await load(asked: true) { userId in
            issued = try await self.backend.changePassword(
                PasswordChange(currentPassword: current, newPassword: new), userId: userId)
        }
        guard stillCurrent else {
            // The dropped pair would stay good on the server until it expires.
            // No device holds it, so the server is told to end it, as at sign
            // out. Best effort: offline, it expires unused.
            if let refreshToken = issued?.refreshToken {
                try? await backend.logout(refreshToken: refreshToken)
            }
            return false
        }
        guard let issued else { return false }
        do {
            try tokenStore.save(issued)
        } catch {
            // The password did change, and the tokens this device held died with
            // the old one. Without the new pair there is no session to continue.
            endSession()
            errorMessage = "Password changed, but this device could not save the session. Sign in again."
            haptics.play(.failed)
            return false
        }
        haptics.play(.done)
        return true
    }

    // MARK: Unsaved plan forms

    /// The plan form this user left unsaved, if it was kept and has not expired.
    /// `planId` is nil for a new plan.
    public func savedPlanDraft(editing planId: Int64?) -> PlanDraft? {
        guard let key = planDraftKey(planId) else { return nil }
        return drafts?.load(PlanDraft.self, key: key)
    }

    /// Keeps the plan form on the device until it is saved, discarded or expires.
    public func keepPlanDraft(_ draft: PlanDraft, editing planId: Int64?) {
        guard let key = planDraftKey(planId) else { return }
        drafts?.save(draft, key: key)
    }

    public func discardPlanDraft(editing planId: Int64?) {
        guard let key = planDraftKey(planId) else { return }
        drafts?.remove(key: key)
    }

    /// One draft per user and plan, so a second account on the phone never
    /// opens the first one's form.
    private func planDraftKey(_ planId: Int64?) -> String? {
        guard case .signedIn(let userId) = phase else { return nil }
        return "\(userId).plan.\(planId.map(String.init) ?? "new")"
    }

    /// Goes up each time a session ends or a new one begins. A request notes it
    /// before it waits, so an answer for an earlier session is known as stale.
    @ObservationIgnored private var sessionEpoch = 0

    /// Marks work as under way and returns the session it belongs to.
    private func startWorking() -> Int {
        isWorking = true
        return sessionEpoch
    }

    /// Ends work that `startWorking` began. A call from a session that has
    /// ended leaves the flag alone: it belongs to the next session by then.
    private func stopWorking(_ session: Int) {
        if session == sessionEpoch { isWorking = false }
    }

    /// Forgets the session on this device and shows the sign-in screen.
    /// Returns false when the Keychain could not delete the stored session.
    /// With `onlyIfForgotten`, nothing else changes then either, so the user
    /// stays signed in and can try again.
    @discardableResult
    private func endSession(onlyIfForgotten: Bool = false) -> Bool {
        let forgotten: Bool
        do {
            try tokenStore.clear()
            forgotten = true
        } catch {
            forgotten = false
        }
        if onlyIfForgotten, !forgotten { return false }
        sessionEpoch += 1
        // Work still under way belongs to the session that just ended. Its
        // call no longer resets the flag, so it is reset here.
        isWorking = false
        drafts?.removeAll()
        pendingActionIds = [:]
        startClientIds = [:]
        onboarding = nil
        maintenanceCalories = nil
        nextLift = nil
        plans = nil
        exercises = nil
        activeSession = nil
        history = nil
        summary = nil
        progressionModel = nil
        suggestions = [:]
        weightEntries = nil
        weightAverage = nil
        goals = nil
        units = .metric
        biometrics = nil
        hasNoBiometrics = false
        coachStatus = nil
        coachRetryAt = nil
        coachReview = nil
        isAskingCoach = false
        coachReviewProblem = nil
        coachProblem = nil
        food.end()
        phase = .signedOut
        return forgotten
    }

    // MARK: Onboarding

    /// Asks the server again which onboarding steps are done, for a retry after a failed load.
    public func refreshOnboarding() async {
        guard case .signedIn(let userId) = phase else { return }
        clearErrors()
        let epoch = startWorking()
        defer { stopWorking(epoch) }
        await loadOnboardingStatus(userId: userId)
    }

    public func saveBiometrics(_ draft: BiometricsDraft) async {
        guard case .signedIn(let userId) = phase else { return }
        clearErrors()
        let biometrics: Biometrics
        do {
            biometrics = try draft.biometrics(today: CalendarDate(now(), calendar: CalendarDate.utc))
        } catch {
            refuse(error.fields)
            return
        }
        let session = sessionEpoch
        await save(userId: userId) {
            try await self.backend.saveBiometrics(biometrics, userId: userId)
            // Dropped after a sign-out: the units belong to the account that saved them.
            guard session == self.sessionEpoch else { return }
            self.units = biometrics.unitsPreference
        }
    }

    public func saveGoals(_ draft: GoalsDraft) async {
        guard case .signedIn(let userId) = phase else { return }
        clearErrors()
        let goals: Goals
        do {
            goals = try draft.goals(units: units)
        } catch {
            refuse(error.fields)
            return
        }
        await save(userId: userId) {
            try await self.backend.saveGoals(goals, userId: userId)
        }
    }

    /// Loads maintenance calories for the goals step. The step works without the
    /// number, so a failure here is shown but does not block it.
    public func loadMaintenanceCalories() async {
        guard case .signedIn(let userId) = phase else { return }
        let session = sessionEpoch
        do {
            let calories = try await backend.maintenanceCalories(userId: userId)
            // The answer is dropped if the session ended while it was on its way.
            guard session == sessionEpoch else { return }
            maintenanceCalories = calories
        } catch let error as BackendError {
            show(error, duringSignIn: false, session: session)
        } catch {
            if session == sessionEpoch { errorMessage = "Something went wrong. Try again." }
        }
    }

    // MARK: Settings

    public func loadBiometrics() async {
        // A read whose screen has already gone away is not sent at all. Without
        // this, a cancelled read still went out and relied on the network call
        // failing, and a fast answer could land anyway.
        guard !Task.isCancelled else { return }
        await load { userId in
            let changes = self.biometricsChanges
            let saved = try await self.backend.biometrics(userId: userId)
            // The answer is dropped if the user signed out while it was on its
            // way, so body measures never reach the next account on this phone.
            // It is also dropped if a change was accepted while it was out: it
            // may have been read before the change and would undo it here.
            guard case .signedIn(userId) = self.phase, changes == self.biometricsChanges else { return }
            self.biometrics = saved
            self.hasNoBiometrics = saved == nil
            if let saved {
                self.units = saved.unitsPreference
            }
        }
    }

    /// Changes the units on the server first, so the phone, the watch and the
    /// web agree. Every weight on screen reads `units`, so all of them follow.
    /// A change the server did not take leaves the units as they were.
    public func setUnits(_ chosen: UnitsPreference) async {
        guard case .signedIn = phase, !isWorking, chosen != units else { return }
        let epoch = startWorking()
        defer { stopWorking(epoch) }
        await load(asked: true) { userId in
            try await self.backend.setUnits(chosen, userId: userId)
            // Dropped after a sign-out, as in `loadBiometrics`.
            guard case .signedIn(userId) = self.phase else { return }
            self.biometricsChanges += 1
            self.units = chosen
            self.biometrics = self.biometrics?.with(units: chosen)
            self.haptics.play(.done)
        }
    }

    /// Saves changed body measures through the route onboarding uses, which
    /// replaces what is stored. Returns true when they were saved, so the form
    /// knows to close.
    public func updateBiometrics(_ draft: BiometricsDraft) async -> Bool {
        guard case .signedIn = phase, !isWorking else { return false }
        clearErrors()
        let changed: Biometrics
        do {
            changed = try draft.biometrics(today: CalendarDate(now(), calendar: CalendarDate.utc))
        } catch {
            refuse(error.fields)
            return false
        }
        let epoch = startWorking()
        defer { stopWorking(epoch) }
        var saved = false
        await load(asked: true) { userId in
            try await self.backend.saveBiometrics(changed, userId: userId)
            // Dropped after a sign-out, as in `loadBiometrics`.
            guard case .signedIn(userId) = self.phase else { return }
            self.biometricsChanges += 1
            self.biometrics = changed
            self.hasNoBiometrics = false
            self.units = changed.unitsPreference
            saved = true
            self.haptics.play(.done)
        }
        return saved
    }

    // MARK: Workouts

    public func loadNextLift() async {
        await load { userId, current in
            let next = try await self.backend.nextLift(userId: userId)
            guard current() else { return }
            self.nextLift = next
        }
    }

    public func loadPlans() async {
        await load { userId, current in
            let plans = try await self.backend.workoutPlans(userId: userId)
            guard current() else { return }
            self.plans = plans
        }
    }

    /// Switches the active plan, then reloads both screens that depend on it:
    /// the server deactivates the old plan and changes what comes next.
    public func activatePlan(_ planId: Int64) async {
        guard case .signedIn = phase else { return }
        let epoch = startWorking()
        defer { stopWorking(epoch) }
        let activated = await load(asked: true) { userId in _ = try await self.backend.activatePlan(planId, userId: userId) }
        // After a sign-out the reloads would be the next user's, and nobody asked for them.
        guard epoch == sessionEpoch, errorMessage == nil else { return }
        if activated { haptics.play(.done) }
        await loadPlans()
        await loadNextLift()
    }

    /// Replaces a saved plan with `draft`. Returns true when it was saved, so the
    /// form knows to close. Today is reloaded too: the edit can change the day
    /// that comes next.
    public func updatePlan(_ planId: Int64, with draft: PlanDraft) async -> Bool {
        guard case .signedIn = phase else { return false }
        clearErrors()
        let request: NewWorkoutPlan
        do {
            request = try draft.plan()
        } catch {
            refuse(error.fields)
            return false
        }

        let epoch = startWorking()
        defer { stopWorking(epoch) }
        var saved = false
        await load(asked: true) { userId in
            try await self.backend.updatePlan(request, planId: planId, userId: userId)
            saved = true
        }
        // After a sign-out the draft key would be the next user's.
        guard saved, epoch == sessionEpoch else { return false }
        haptics.play(.done)
        discardPlanDraft(editing: planId)
        await loadPlans()
        await loadNextLift()
        return true
    }

    /// Deletes a plan. Returns true when it is gone, so the detail screen knows
    /// to close. Deleting the active plan leaves no plan active.
    public func deletePlan(_ planId: Int64) async -> Bool {
        guard case .signedIn = phase else { return false }
        clearErrors()
        let epoch = startWorking()
        defer { stopWorking(epoch) }
        var deleted = false
        await load(asked: true) { userId in
            try await self.backend.deletePlan(planId, userId: userId)
            deleted = true
        }
        guard deleted, epoch == sessionEpoch else { return false }
        haptics.play(.removed)
        await loadPlans()
        await loadNextLift()
        return true
    }

    public func loadExercises() async {
        await load { userId, current in
            let exercises = try await self.backend.exercises(userId: userId)
            guard current() else { return }
            self.exercises = exercises
        }
    }

    /// Creates the custom exercise in `draft` and returns it, or nil when it was
    /// not saved. The server's answer is the stored exercise, so it is added to
    /// the loaded library as it is, with no second request. `quiet` is for an
    /// exercise that is saved to the workout next: that save is the one felt.
    public func createExercise(_ draft: ExerciseDraft, quiet: Bool = false) async -> Exercise? {
        guard case .signedIn = phase else { return nil }
        clearErrors()
        let request: NewExercise
        do {
            request = try draft.exercise()
        } catch {
            refuse(error.fields)
            return nil
        }

        let epoch = startWorking()
        defer { stopWorking(epoch) }
        var created: Exercise?
        await load(asked: true) { userId in
            created = try await self.backend.createExercise(request, userId: userId)
        }
        // An exercise that lands after sign-out is not added to the next user's library.
        guard let created, epoch == sessionEpoch else { return nil }
        exercises?.append(created)
        if !quiet { haptics.play(.done) }
        return created
    }

    /// Deletes a custom exercise and takes it out of the loaded library. The
    /// server refuses one that a plan or a logged workout uses, and its
    /// sentence saying so becomes the error message.
    public func deleteExercise(_ exerciseId: Int64) async {
        await load(asked: true) { userId, current in
            try await self.backend.deleteExercise(exerciseId, userId: userId)
            guard current() else { return }
            self.exercises?.removeAll { $0.id == exerciseId }
            self.haptics.play(.removed)
        }
    }

    /// Creates the plan in `draft`. Returns true when it was saved, so the form
    /// knows to close. A plan becomes the active one when no other plan is:
    /// a first plan should show up under Today without a second step.
    public func createPlan(_ draft: PlanDraft) async -> Bool {
        guard case .signedIn = phase else { return false }
        clearErrors()
        let request: NewWorkoutPlan
        do {
            request = try draft.plan()
        } catch {
            refuse(error.fields)
            return false
        }

        let epoch = startWorking()
        defer { stopWorking(epoch) }
        var created: WorkoutPlan?
        let finished = await load(asked: true) { userId, current in
            let plan = try await self.backend.createPlan(request, userId: userId)
            created = plan
            // After a sign-out nothing more is sent for the old user.
            guard current() else { return }
            let others = try await self.backend.workoutPlans(userId: userId)
            guard current() else { return }
            if !others.contains(where: \.active) {
                _ = try await self.backend.activatePlan(plan.id, userId: userId)
            }
        }
        // After a sign-out the draft key would be the next user's.
        guard created != nil, epoch == sessionEpoch else { return false }
        discardPlanDraft(editing: nil)
        // The plan exists even if activating it failed, so the lists are
        // reloaded either way and the form closes.
        let activationProblem = errorMessage
        // A plan that could not be made active was felt as a failure already.
        if finished { haptics.play(.done) }
        await loadPlans()
        await loadNextLift()
        if epoch == sessionEpoch { errorMessage = errorMessage ?? activationProblem }
        return true
    }

    // MARK: Goals after onboarding

    public func loadGoals() async {
        await load { userId, current in
            let goals = try await self.backend.goals(userId: userId)
            guard current() else { return }
            self.goals = goals
        }
    }

    /// Saves changed goals, then reads them back: in automatic mode the server
    /// recalculates the calorie goal, so the saved value is not the one sent.
    /// Returns true when the save went through, so the form knows to close.
    public func updateGoals(_ draft: GoalsDraft) async -> Bool {
        guard case .signedIn = phase else { return false }
        clearErrors()
        let changed: Goals
        do {
            changed = try draft.goals(units: units)
        } catch {
            refuse(error.fields)
            return false
        }
        let epoch = startWorking()
        defer { stopWorking(epoch) }
        var saved = false
        await load(asked: true) { userId in
            try await self.backend.saveGoals(changed, userId: userId)
            saved = true
        }
        guard saved, epoch == sessionEpoch else { return false }
        haptics.play(.done)
        await loadGoals()
        return true
    }

    // MARK: Body weight

    /// How far back the weight log reads.
    public static let weightLogDays = 90

    public func loadWeightLog() async {
        await load { userId, current in
            let entries = try await self.backend.bodyWeights(userId: userId, days: Self.weightLogDays)
            let average = try await self.backend.bodyWeightAverage(userId: userId)
            guard current() else { return }
            self.weightEntries = entries
            // The server answers zero, not null, when the last seven days are empty.
            self.weightAverage = average == 0 ? nil : average
        }
    }

    /// Logs the weight in `draft`. Returns true when it was saved, so the form knows to close.
    public func logWeight(_ draft: BodyWeightDraft) async -> Bool {
        guard case .signedIn = phase else { return false }
        clearErrors()
        let entry: NewBodyWeight
        do {
            entry = try draft.entry(today: CalendarDate(now()), units: units)
        } catch {
            refuse(error.fields)
            return false
        }
        let epoch = startWorking()
        defer { stopWorking(epoch) }
        var saved = false
        await load(asked: true) { userId in
            _ = try await self.backend.logBodyWeight(entry, userId: userId)
            saved = true
        }
        guard saved, epoch == sessionEpoch else { return false }
        haptics.play(.done)
        await loadWeightLog()
        return true
    }

    public func deleteWeight(_ entryId: Int64) async {
        let session = sessionEpoch
        var deleted = false
        await load(asked: true) { userId in
            try await self.backend.deleteBodyWeight(entryId, userId: userId)
            deleted = true
        }
        guard deleted, session == sessionEpoch else { return }
        haptics.play(.removed)
        await loadWeightLog()
    }

    // MARK: Coach

    public func loadCoach() async {
        let changes = coachChanges
        let result = await coachCall { try await self.backend.coachStatus(userId: $0) }
        // Dropped if a review or a change to the agreement landed while the read
        // was out: it may be older than what is shown, and would undo it here.
        guard changes == coachChanges else { return }
        switch result {
        case .success(let status)?:
            coachStatus = status
            coachRetryAt = status.retryAfterSeconds > 0 ? now().addingTimeInterval(TimeInterval(status.retryAfterSeconds)) : nil
            coachProblem = nil
        case .failure(let error)?:
            coachProblem = Self.coachProblem(error)
        case nil:
            break
        }
    }

    /// Reads the status again when the time shown for the next review comes, so
    /// the button works again on a screen that stayed open.
    public func waitForCoachRetry() async {
        guard let retryAt = coachRetryAt else { return }
        var wait = Duration.seconds(max(0, retryAt.timeIntervalSince(now())))
        repeat {
            await pause(wait)
            // Another read may have moved the time, or the session may have ended.
            guard !Task.isCancelled, coachRetryAt == retryAt else { return }
            await loadCoach()
            // The time stays when the read failed. It is tried again, but not faster.
            wait = .seconds(60)
        } while coachRetryAt == retryAt
        // The message told the user to wait for this moment. Any other stays.
        if coachReviewWasLimited, let status = coachStatus, status.reviewsLeft > 0 {
            coachReviewProblem = nil
        }
    }

    /// Reads the workouts again when none were finished the last time: one may
    /// have been finished on the watch since. A failure keeps the page as it is.
    public func reloadEmptyHistory() async {
        guard case .signedIn(let userId) = phase, history?.isEmpty == true else { return }
        let session = sessionEpoch
        guard let sessions = try? await backend.sessions(userId: userId),
              session == sessionEpoch, history?.isEmpty == true else { return }
        history = SessionHistory.finished(sessions)
    }

    /// Forgets why the last review failed, when its screen goes away. A review
    /// still out keeps its place: its message is not there yet.
    public func clearCoachReviewProblem() {
        if !isAskingCoach { coachReviewProblem = nil }
    }

    /// Stores the user's agreement on the server, or takes it back. Taking it
    /// back also removes the review on screen.
    public func setCoachConsent(_ granted: Bool) async {
        guard case .signedIn = phase, !isWorking else { return }
        let epoch = startWorking()
        defer { stopWorking(epoch) }
        coachProblem = nil
        let result = await coachCall(asked: true) { userId in
            if granted {
                try await self.backend.grantCoachConsent(version: CoachConsent.version, userId: userId)
            } else {
                try await self.backend.withdrawCoachConsent(userId: userId)
            }
        }
        switch result {
        case .success?:
            coachChanges += 1
            coachStatus?.consentGranted = granted
            coachReviewProblem = nil
            if !granted { coachReview = nil }
            // Taking it back is a switch, which has a tap of its own.
            if granted { haptics.play(.done) }
        case .failure(let error)?:
            coachProblem = Self.coachProblem(error)
            haptics.play(.failed)
            // The app has an older wording. The status then shows the update page.
            if Self.problemCode(error) == CoachConsent.versionCode { await loadCoach() }
        case nil:
            break
        }
    }

    /// Asks for one review. Each is a paid call and uses up one of the user's
    /// reviews, so only a tap sends it: a failure is shown and never retried here.
    public func askCoach() async {
        guard case .signedIn = phase, !isAskingCoach else { return }
        let session = sessionEpoch
        isAskingCoach = true
        coachReviewProblem = nil
        let wait = reviewWait?.begin()
        let result = await coachCall(asked: true) { try await self.backend.coachReview(userId: $0) }
        // Before any return below, so the screen can lock again whatever came back.
        if let wait { reviewWait?.end(wait) }
        // The end of a session resets the flag, and the next session may be asking.
        guard session == sessionEpoch else { return }
        isAskingCoach = false
        switch result {
        case .success(let review)?:
            coachChanges += 1
            coachStatus?.reviewsLeft = review.reviewsLeft
            // Not shown to a user who took the agreement back while it was out.
            if coachStatus?.consentGranted == true {
                coachReview = review
                haptics.play(.done)
            }
            // The answer does not say when the next review comes back.
            if review.reviewsLeft == 0 { await loadCoach() }
        case .failure(let error)?:
            haptics.play(.failed)
            if Self.problemCode(error) == CoachConsent.requiredCode {
                // Taken back on another device, or given to an older wording. The
                // status knows which, and the page it leads to is the message.
                coachChanges += 1
                coachStatus?.consentGranted = false
                coachReview = nil
                await loadCoach()
                return
            }
            coachReviewProblem = coachReviewMessage(error)
            coachReviewWasLimited = if case .rateLimited? = error as? BackendError { true } else { false }
            // A review that failed may still have been counted. The server knows.
            await loadCoach()
        case nil:
            break
        }
    }

    /// Runs one coach call for the signed-in user. Nil when nobody is waiting for
    /// the answer: the session ended while it was out, or its screen went away.
    /// With `asked`, a refusal that ends the session is felt: no failure comes back to say so.
    private func coachCall<Answer>(asked: Bool = false, _ call: (Int64) async throws -> Answer) async -> Result<Answer, any Error>? {
        guard case .signedIn(let userId) = phase else { return nil }
        let session = sessionEpoch
        do {
            let answer = try await call(userId)
            return session == sessionEpoch ? .success(answer) : nil
        } catch {
            guard session == sessionEpoch else { return nil }
            switch error as? BackendError {
            case .transport where Task.isCancelled:
                return nil
            case .unauthorized:
                show(.unauthorized, duringSignIn: false, session: session)
                if asked { haptics.play(.failed) }
                return nil
            default:
                return .failure(error)
            }
        }
    }

    private static func problemCode(_ error: any Error) -> String? {
        guard case .problem(_, let problem)? = error as? BackendError else { return nil }
        return problem.code
    }

    private static func coachProblem(_ error: any Error) -> CoachProblem {
        switch error as? BackendError {
        case .transport:
            CoachProblem(message: "Cannot reach the server. Check the connection.", isOffline: true)
        case .problem(_, let problem):
            CoachProblem(message: problem.detail ?? "The request was rejected.")
        default:
            CoachProblem(message: "Something went wrong. Try again.")
        }
    }

    private func coachReviewMessage(_ error: any Error) -> String {
        switch error as? BackendError {
        case .transport:
            "No answer came back. The review may still have been counted."
        case .notSent:
            "The coach could not be reached. No review was used. Check the connection, then try again."
        case .rateLimited(let seconds?):
            "The coach cannot give a review now. Try again after \(CoachStatus.timeText(now().addingTimeInterval(TimeInterval(seconds))))."
        case .rateLimited(nil):
            "The coach cannot give a review now. Try again later."
        case .problem(502, let problem) where problem.detail != nil:
            // The model failed. The server counts a review just before it asks the model.
            "\(Self.coachProblem(error).message). The review was counted."
        case .problem(503, let problem) where problem.detail != nil:
            // The coach is switched off, which the server answers before it counts.
            Self.coachProblem(error).message
        case .problem(500..., _), .unexpectedStatus(500...), .undecodableResponse:
            "The coach gave no usable answer. The review may still have been counted."
        default:
            Self.coachProblem(error).message
        }
    }

    // MARK: Workout in progress

    /// Field-error key for one entry's set form, so a message lands under the
    /// right exercise when several are on screen.
    public static func setFieldKey(entryId: Int64, field: String) -> String {
        "entry.\(entryId).\(field)"
    }

    /// Finds a session left unfinished, such as one the app was closed in the middle of.
    /// True when the server answered, so the caller knows the check was made.
    /// A read that failed or was cancelled with its screen answers false.
    @discardableResult
    public func loadActiveSession() async -> Bool {
        await loadSessions()
    }

    /// Reads every session once and splits it: the unfinished one is the workout
    /// in progress and the finished ones are the history. The API has one list
    /// route for both, so one request serves the Today tab and the History tab.
    @discardableResult
    public func loadSessions() async -> Bool {
        await load { userId, current in
            let sessions = try await self.backend.sessions(userId: userId)
            guard current() else { return }
            self.activeSession = sessions.first { !$0.isFinished }
            self.history = SessionHistory.finished(sessions)
        }
    }

    /// Reads the finished workouts for the workout screen, which fills sets and
    /// shows last time from them, and for the History row in Plans. Only when they are not loaded yet, and only
    /// one read at a time. History is help here, not a step of the workout: a
    /// failure leaves it unloaded with no message, nothing waits on it, and the
    /// workout in progress is left as it is so a set saved meanwhile is kept.
    public func loadHistoryForWorkout() async {
        guard case .signedIn(let userId) = phase, history == nil, !isLoadingHistory else { return }
        isLoadingHistory = true
        defer { isLoadingHistory = false }
        // A failure is not shown: the screen then has no last time, which is
        // what a user with no history sees too.
        guard let sessions = try? await backend.sessions(userId: userId) else { return }
        // The answer is dropped if the user signed out while it was on its way.
        guard case .signedIn(userId) = phase, history == nil else { return }
        history = SessionHistory.finished(sessions)
    }

    /// Deletes a finished workout. Returns true when it is gone, so the screen
    /// showing it knows to close. The plan's next day is read again because the
    /// server works it out from the finished sessions.
    public func deleteFromHistory(_ sessionId: Int64) async -> Bool {
        guard case .signedIn = phase, !isWorking else { return false }
        let epoch = startWorking()
        defer { stopWorking(epoch) }
        var deleted = false
        await load(asked: true) { userId in
            try await self.backend.deleteSession(sessionId, userId: userId)
            deleted = true
        }
        guard deleted, epoch == sessionEpoch else { return false }
        haptics.play(.removed)
        history?.removeAll { $0.id == sessionId }
        if summary?.id == sessionId { summary = nil }
        // Suggestions are worked out from the finished sessions.
        suggestions = [:]
        await loadNextLift()
        return true
    }

    // MARK: Editing a logged workout

    /// Saves new numbers for a logged set. The weight is typed in the user's
    /// unit and sent in kilograms. History, records and charts read the answer.
    public func editSet(_ draft: SetDraft, setId: Int64, entryId: Int64, sessionId: Int64) async -> Bool {
        guard case .signedIn = phase, !isWorking else { return false }
        clearErrors()
        let set: EditedSet
        do {
            set = EditedSet(try draft.loggedSet(units: units))
        } catch {
            refuse(error.fields)
            return false
        }
        let epoch = startWorking()
        defer { stopWorking(epoch) }
        var saved = false
        await load(asked: true) { userId, current in
            let updated = try await self.backend.updateSet(set, setId: setId, entryId: entryId, sessionId: sessionId, userId: userId)
            // An edit that lands after sign-out stays out of the next user's history.
            guard current() else { return }
            self.store(updated)
            saved = true
            self.haptics.play(.done)
        }
        // Suggestions are worked out from the finished sessions.
        if saved { suggestions = [:] }
        return saved
    }

    /// Changes a finished workout's start, finish and notes. The workout in
    /// progress is finished from its own screen, so it is not edited here.
    public func editSession(_ sessionId: Int64, startedAt: Date, finishedAt: Date, notes: String) async -> Bool {
        guard case .signedIn = phase, !isWorking, activeSession?.id != sessionId else { return false }
        clearErrors()
        let edit: SessionEdit
        do {
            edit = try SessionEdit(startedAt: startedAt, finishedAt: finishedAt, notes: notes)
        } catch {
            refuse(error.fields)
            return false
        }
        let epoch = startWorking()
        defer { stopWorking(epoch) }
        var saved = false
        await load(asked: true) { userId, current in
            let updated = try await self.backend.updateSession(edit, sessionId: sessionId, userId: userId)
            // As in `editSet`.
            guard current() else { return }
            self.store(updated)
            saved = true
            self.haptics.play(.done)
        }
        guard saved, epoch == sessionEpoch else { return false }
        suggestions = [:]
        // A moved finish can change the last day trained and whether today counts.
        await loadNextLift()
        return true
    }

    /// Puts a session the server answered with in its place: the workout in
    /// progress, or the history, which stays ordered by start.
    private func store(_ session: WorkoutSession) {
        if activeSession?.id == session.id { activeSession = session }
        // A corrected workout no longer adds up to its summary.
        if summary?.id == session.id { summary = nil }
        guard var list = history, session.isFinished else { return }
        list.removeAll { $0.id == session.id }
        list.append(session)
        history = SessionHistory.finished(list)
    }

    // MARK: Progression

    public func loadProgressionModel() async {
        await load { userId, current in
            let model = try await self.backend.progressionModel(userId: userId)
            guard current() else { return }
            self.progressionModel = model
        }
    }

    /// Changes the model, then reads it back so the screen shows what the
    /// server stored. Suggestions made by the old model are dropped.
    public func setProgressionModel(_ model: ProgressionModel) async {
        guard case .signedIn = phase, !isWorking else { return }
        let epoch = startWorking()
        defer { stopWorking(epoch) }
        await load(asked: true) { userId, current in
            try await self.backend.setProgressionModel(model, userId: userId)
            guard current() else { return }
            self.suggestions = [:]
            self.haptics.play(.done)
            let stored = try await self.backend.progressionModel(userId: userId)
            guard current() else { return }
            self.progressionModel = stored
        }
    }

    /// Loads a suggestion for every exercise of the workout in progress that
    /// does not have one yet. A suggestion is help, not a step of the workout,
    /// so a failure here is silent: the exercise is shown without one, and no
    /// error message replaces what the user is doing.
    public func loadSuggestions() async {
        guard case .signedIn(let userId) = phase, let session = activeSession else { return }
        for entry in session.orderedEntries where suggestions[entry.exercise.id] == nil {
            guard let suggestion = try? await backend.suggestion(exerciseId: entry.exercise.id, userId: userId) else { continue }
            // The answer is dropped if the user signed out while it was on its way.
            guard case .signedIn(userId) = phase else { return }
            suggestions[entry.exercise.id] = suggestion
        }
    }

    /// Starts a session for the day the server says is next, then adds that
    /// day's exercises to it. The session is stored after every step, so if an
    /// exercise fails to add, what was created is still shown.
    ///
    /// The server keeps one open workout per user. One already open, such as a
    /// workout started on the watch after this screen loaded, is resumed as it
    /// stands instead of starting another. The other device may still be adding
    /// its exercises then, so a resumed workout is read again until it settles.
    ///
    /// `dayIndex` is a day the user picked, from 0 in the plan's day order, in
    /// place of the day the rotation points at.
    public func startWorkout(dayIndex: Int? = nil) async {
        guard case .signedIn = phase, !isWorking, activeSession == nil,
              let next = nextLift, let rotationDay = next.day
        else { return }
        var day = rotationDay
        if let dayIndex {
            let days = activePlanDays
            guard days.indices.contains(dayIndex) else { return }
            day = days[dayIndex]
        }
        let startKey = "start:\(next.planId.map(String.init) ?? "-"):\(dayIndex.map(String.init) ?? "-")"
        let epoch = sessionEpoch
        await begin(NewWorkoutSession(startedAt: now(), planId: next.planId, planDayIndex: dayIndex, clientId: actionId(startKey)),
                    startKey: startKey, exercises: day.orderedExercises)
        // Only a pick that started a workout is kept: a resumed one trains its own day.
        // After a sign-out the open workout, if any, is the next user's.
        if dayIndex != nil, epoch == sessionEpoch, activeSession != nil, !resumedLastStart { pickedTrainingDay = day }
    }

    /// Starts a workout with no plan behind it. The user adds exercises from the
    /// workout screen. An open workout is resumed instead, as with a plan day.
    public func startEmptyWorkout() async {
        guard case .signedIn = phase, !isWorking, activeSession == nil else { return }
        await begin(NewWorkoutSession(startedAt: now(), planId: nil, clientId: actionId("start:empty")),
                    startKey: "start:empty", exercises: [])
    }

    /// The days of the active plan in rotation order, for the day picker. Empty
    /// until the plans are read.
    public var activePlanDays: [WorkoutPlanDay] {
        guard let planId = nextLift?.planId,
              let plan = plans?.first(where: { $0.id == planId })
        else { return [] }
        return plan.orderedDays
    }

    /// Reads the plans for the day picker on Today, when they are not read yet.
    /// The picker is help, not a step: a failure leaves it out with no message.
    public func loadPlansForPicker() async {
        guard case .signedIn(let userId) = phase, plans == nil else { return }
        guard let read = try? await backend.workoutPlans(userId: userId) else { return }
        // The answer is dropped if the user signed out or the plans were read meanwhile.
        guard case .signedIn(userId) = phase, plans == nil else { return }
        plans = read
    }

    /// The plan's target for an exercise in the open workout: the picked day's,
    /// else the rotation day's, else the first day of the plan that has it.
    /// A workout with no plan behind it has no targets.
    public func planTarget(forExercise id: Int64) -> PlanDayExercise? {
        if let session = activeSession, session.planId == nil { return nil }
        let days = [pickedTrainingDay, nextLift?.day].compactMap { $0 } + activePlanDays
        for day in days {
            if let target = day.exercises.first(where: { $0.exercise.id == id }) { return target }
        }
        return nil
    }

    /// True when the last start found a workout already open and resumed it.
    private(set) var resumedLastStart = false

    /// The id of each write the user asked for and the server has not answered
    /// yet, by what the write is. A retry of the same write after a failure,
    /// such as a lost connection after the server saved it, sends the same id,
    /// and the server takes it as the first. A write the server answers drops
    /// only its own key, so the next identical set is a new write with a new id
    /// while another write still waiting keeps its id.
    private var pendingActionIds: [String: UUID] = [:]
    /// The id each workout was started with on this device, sent again at finish.
    private var startClientIds: [Int64: UUID] = [:]

    private func actionId(_ key: String) -> UUID {
        if let id = pendingActionIds[key] { return id }
        let id = UUID()
        pendingActionIds[key] = id
        return id
    }

    /// Resumes an open workout, else starts `request` and adds `exercises` to it.
    private func begin(_ request: NewWorkoutSession, startKey: String, exercises: [PlanDayExercise]) async {
        resumedLastStart = false
        // A message under the day picker belongs to the last attempt.
        fieldErrors = [:]
        let epoch = startWorking()
        var resumed: WorkoutSession?
        await load(asked: true) { userId, current in
            let open: WorkoutSession?
            do {
                open = try await self.backend.openSession(userId: userId)
            } catch let error as BackendError where error != .unauthorized && error != .transport {
                // A server older than the open-session route answers it with an
                // error status. Start then works as it did before the route.
                open = nil
            }
            guard current() else { return }
            if let open {
                self.activeSession = open
                self.haptics.play(.started)
                resumed = open
                return
            }
            var session: WorkoutSession
            do {
                session = try await self.backend.startSession(request, userId: userId)
            } catch BackendError.openSessionExists(let openSessionId) {
                // Another device started one between the two calls above.
                let named = try await self.backend.session(openSessionId, userId: userId)
                guard current() else { return }
                self.activeSession = named
                self.haptics.play(.started)
                resumed = named
                return
            }
            guard current() else { return }
            self.activeSession = session
            self.haptics.play(.started)
            if let started = UUID(uuidString: request.clientId) { self.startClientIds[session.id] = started }
            self.pendingActionIds[startKey] = nil
            for item in exercises {
                let entryKey = "entry:\(session.id):\(item.exercise.id)"
                session = try await self.backend.addEntry(
                    exerciseId: item.exercise.id, sessionId: session.id, userId: userId,
                    clientId: self.actionId(entryKey))
                guard current() else { return }
                self.pendingActionIds[entryKey] = nil
                self.activeSession = session
            }
        }
        // A start from a session that has ended leaves the next one alone.
        guard epoch == sessionEpoch else { return }
        isWorking = false
        if let resumed {
            resumedLastStart = true
            await settle(resumed, expectedEntries: exercises.count)
        }
    }

    /// Reads a resumed workout again, about one and three seconds later, while
    /// the device that started it may still be adding its exercises. Stops once
    /// it has every exercise of the day or a read finds no new ones. The rereads
    /// stop if the user has left the workout, and a failed read only ends them:
    /// the workout on screen stays. A read is dropped if the workout on screen
    /// changed between the wait and its answer, since a set logged or deleted,
    /// or notes saved, in that time came back from the server after the read
    /// may have been made.
    private func settle(_ resumed: WorkoutSession, expectedEntries: Int) async {
        let epoch = sessionEpoch
        var seen = resumed.exerciseEntries.count
        for delay in [Duration.seconds(1), .seconds(2)] {
            guard seen < expectedEntries else { return }
            let before = activeSession
            await pause(delay)
            guard epoch == sessionEpoch, case .signedIn(let userId) = phase, activeSession?.id == resumed.id,
                  let fresh = try? await backend.session(resumed.id, userId: userId)
            else { return }
            guard epoch == sessionEpoch else { return }
            // A write still out returns the whole workout when it lands, and
            // that answer is at least as new as this read.
            guard activeSession == before else { continue }
            activeSession = fresh
            guard fresh.exerciseEntries.count > seen else { return }
            seen = fresh.exerciseEntries.count
        }
    }

    /// Adds an exercise to the workout in progress, after the ones already in
    /// it. The plan is not changed: this is for today only.
    public func addExercise(_ exercise: Exercise) async {
        guard let session = activeSession, !isWorking else { return }
        let epoch = startWorking()
        defer { stopWorking(epoch) }
        await load(asked: true) { userId, current in
            let entryKey = "entry:\(session.id):\(exercise.id)"
            let updated = try await self.backend.addEntry(
                exerciseId: exercise.id, sessionId: session.id, userId: userId,
                clientId: self.actionId(entryKey))
            guard current() else { return }
            self.activeSession = updated
            self.haptics.play(.done)
            self.pendingActionIds[entryKey] = nil
        }
    }

    /// Removes an exercise from the workout in progress. The server deletes the
    /// sets logged for it too.
    public func removeExercise(entryId: Int64) async {
        guard let session = activeSession, !isWorking else { return }
        let epoch = startWorking()
        defer { stopWorking(epoch) }
        await load(asked: true) { userId, current in
            let updated = try await self.backend.removeEntry(entryId, sessionId: session.id, userId: userId)
            guard current() else { return }
            self.activeSession = updated
            self.haptics.play(.removed)
        }
    }

    /// Logs one set. Returns true when it was saved.
    public func logSet(_ draft: SetDraft, entryId: Int64) async -> Bool {
        // A second tap while the first is on its way would log the set twice.
        guard let session = activeSession, !isWorking else { return false }
        let tappedAt = now()
        clearErrors()
        let set: LoggedSet
        do {
            set = try draft.loggedSet(units: units)
        } catch {
            refuse(Self.keyed(error.fields, entryId: entryId))
            return false
        }
        let epoch = startWorking()
        defer { stopWorking(epoch) }
        var saved = false
        // The same set tapped again after a failure is the same write.
        let setKey = "set:\(session.id):\(entryId):\(set.reps):\(set.weight.map { "\($0)" } ?? "-"):\(set.rpe.map { "\($0)" } ?? "-")"
        let stamped = set.stamped(clientId: actionId(setKey), performedAt: tappedAt)
        await load(asked: true) { userId, current in
            let updated = try await self.backend.logSet(stamped, entryId: entryId, sessionId: session.id, userId: userId)
            // Saved only for the session still on this device, so a set that
            // lands after sign-out starts no rest and no Live Activity.
            guard current() else { return }
            self.activeSession = updated
            self.pendingActionIds[setKey] = nil
            saved = true
            self.haptics.play(.done)
        }
        guard epoch == sessionEpoch else { return false }
        // A 400 from the server names the same fields; file them under this entry too.
        fieldErrors = Self.keyed(fieldErrors, entryId: entryId)
        // Each saved set starts a fresh rest, which replaces the one running.
        if saved { startRest(exercise: activeSession?.exerciseEntries.first { $0.id == entryId }?.exercise.name) }
        return saved
    }

    // MARK: Rest

    /// Starts rest at the length chosen in Settings, with the alert for its end
    /// and the countdown outside the app.
    func startRest(exercise: String? = nil) {
        let timer = RestTimer(length: restLength, now: now())
        restTimer = timer
        restExercise = exercise
        scheduleRestAlert()
        waitForRestEnd()
        restActivities?.show(timer, exercise: exercise)
    }

    /// Adds 30 seconds and moves the alert with it.
    public func addRestTime() {
        guard restTimer != nil else { return }
        restTimer?.addExtra(now: now())
        scheduleRestAlert()
        waitForRestEnd()
        if let timer = restTimer { restActivities?.show(timer, exercise: restExercise) }
    }

    /// Ends rest now and removes its alert.
    public func skipRest() {
        restAlertTask?.cancel()
        restAlertTask = nil
        restEndTask?.cancel()
        restEndTask = nil
        restTimer = nil
        restExercise = nil
        restAlerts?.cancel()
        restActivities?.end()
    }

    /// A new rest length for the next rest. The one running keeps its own.
    public func setRestLength(_ length: TimeInterval) {
        deviceSettings.restLength = length
        guard deviceSettings.restLength != restLength else { return }
        restLength = deviceSettings.restLength
        haptics.play(.step)
    }

    /// Plays the end of rest when it comes, also while the keyboard covers the
    /// rest bar or another tab is open. An app that iOS had paused wakes too late:
    /// the alert has said it, so nothing is felt.
    private func waitForRestEnd() {
        restEndTask?.cancel()
        guard let timer = restTimer else { return }
        restEndTask = Task { [weak self, pause, now] in
            await pause(.seconds(timer.remaining(at: now())))
            guard !Task.isCancelled, let self, self.restTimer == timer else { return }
            let late = now().timeIntervalSince(timer.endsAt)
            if (-0.5...2).contains(late) { self.haptics.play(.timeUp) }
        }
    }

    /// Asks for permission the first time, then schedules the alert. A no
    /// leaves the in-app timer running with no alert.
    private func scheduleRestAlert() {
        guard let restAlerts, let timer = restTimer else { return }
        restAlertTask?.cancel()
        restAlertTask = Task {
            guard await restAlerts.requestPermission(), !Task.isCancelled,
                  self.restTimer == timer else { return }
            restAlerts.schedule(at: timer.endsAt, now: self.now())
        }
    }

    public func deleteSet(_ setId: Int64, entryId: Int64) async {
        guard let session = activeSession else { return }
        await load(asked: true) { userId, current in
            let updated = try await self.backend.deleteSet(setId, entryId: entryId, sessionId: session.id, userId: userId)
            guard current() else { return }
            self.activeSession = updated
            self.haptics.play(.removed)
        }
    }

    /// Saves the notes of the workout in progress. Returns true when the server
    /// has them, or when the text is what is already stored, in which case
    /// nothing is sent. `asked` is true when a tap is waiting for the save: the
    /// save made on leaving the field fails on screen only.
    public func saveNotes(_ text: String, asked: Bool = false) async -> Bool {
        guard let session = activeSession else { return false }
        let notes: SessionNotes
        do {
            notes = try SessionNotes(text: text)
        } catch {
            if asked { refuse(error.fields) } else { fieldErrors = error.fields }
            return false
        }
        guard notes.notes != session.notes else { return true }
        var saved = false
        await load(asked: asked) { userId, current in
            let updated = try await self.backend.updateNotes(notes, sessionId: session.id, userId: userId)
            guard current() else { return }
            // The user may have discarded the workout while the request was out.
            if self.activeSession?.id == updated.id {
                self.activeSession = updated
            }
            saved = true
        }
        return saved
    }

    /// Finishes the workout. A finished session is what moves the plan to its next day.
    public func finishWorkout() async {
        guard let session = activeSession, !isWorking else { return }
        let finish = FinishSession(clientId: startClientIds[session.id], finishedAt: now())
        let epoch = startWorking()
        defer { stopWorking(epoch) }
        var finished: WorkoutSession?
        await load(asked: true) { userId in
            finished = try await self.backend.finishSession(session.id, finish: finish, userId: userId)
        }
        // A finish that lands after sign-out must not end the next user's
        // workout or join their history.
        guard let finished, epoch == sessionEpoch else { return }
        startClientIds[finished.id] = nil
        summary = WorkoutSummary(finished, history: history)
        activeSession = nil
        // With a record, the summary plays it when the plate lands. Records compare
        // with the history loaded on this phone.
        if summary?.records.isEmpty ?? true { haptics.play(.milestone) }
        // The next suggestion depends on the workout that was just finished.
        suggestions = [:]
        // The server's answer is the finished session, so it goes into a loaded
        // history as it is.
        if let history {
            self.history = SessionHistory.finished(history.filter { $0.id != finished.id } + [finished])
        }
        await loadNextLift()
    }

    /// The plate with the record has landed. Felt once for each workout.
    public func recordLanded() {
        guard let summary, !summary.records.isEmpty, feltRecord != summary.id else { return }
        feltRecord = summary.id
        haptics.play(.milestone)
    }

    /// Leaves the summary of the finished workout for Today.
    public func closeSummary() {
        summary = nil
    }

    /// Deletes the workout in progress and everything logged in it.
    public func discardWorkout() async {
        guard let session = activeSession, !isWorking else { return }
        let epoch = startWorking()
        defer { stopWorking(epoch) }
        await load(asked: true) { userId, current in
            try await self.backend.deleteSession(session.id, userId: userId)
            guard current() else { return }
            self.activeSession = nil
            self.haptics.play(.removed)
        }
    }

    private static func keyed(_ fields: [String: String], entryId: Int64) -> [String: String] {
        Dictionary(uniqueKeysWithValues: fields.map { (setFieldKey(entryId: entryId, field: $0.key), $0.value) })
    }

    /// Runs one read or write for the signed-in user and shows what went wrong,
    /// if anything. True when the work ran to its end in the session it began in.
    /// `current` turns false once that session ends, by sign-out or by another
    /// sign in, so work checks it after each wait before it changes anything:
    /// an answer for the old account never lands in the new one. `asked` marks
    /// what the user tapped for, so its failure is felt. A read a screen makes by
    /// itself fails on screen only.
    @discardableResult
    private func load(asked: Bool = false, _ work: (_ userId: Int64, _ current: @escaping @MainActor @Sendable () -> Bool) async throws -> Void) async -> Bool {
        guard case .signedIn(let userId) = phase else { return false }
        let session = sessionEpoch
        let current: @MainActor @Sendable () -> Bool = { self.sessionEpoch == session }
        errorMessage = nil
        isOffline = false
        do {
            try await work(userId, current)
            return current()
        } catch let error as BackendError {
            // A request that was cancelled because its screen went away fails
            // like a lost connection. The connection is fine and nobody is
            // waiting for the answer, so nothing is shown.
            if case .transport = error, Task.isCancelled { return false }
            // Asked first: showing the error can itself end the session.
            let isOurs = current()
            show(error, duringSignIn: false, session: session)
            if asked, isOurs { haptics.play(.failed) }
        } catch {
            // A failure for a session that has ended is nobody's to read.
            guard current() else { return false }
            errorMessage = "Something went wrong. Try again."
            if asked { haptics.play(.failed) }
        }
        return false
    }

    /// `load` for work that checks the phase itself, or changes nothing after it waits.
    @discardableResult
    private func load(asked: Bool = false, _ work: (Int64) async throws -> Void) async -> Bool {
        await load(asked: asked) { userId, _ in try await work(userId) }
    }

    /// Turns a form down before anything is sent, with a message per field.
    private func refuse(_ fields: [String: String]) {
        fieldErrors = fields
        haptics.play(.failed)
    }

    /// Writes only what is set: every write redraws each view that shows errors,
    /// and a ruler calls this for each mark that passes.
    public func clearErrors() {
        if errorMessage != nil { errorMessage = nil }
        if isOffline { isOffline = false }
        if !fieldErrors.isEmpty { fieldErrors = [:] }
    }

    private func authenticate(_ request: () async throws -> SessionTokens) async {
        clearErrors()
        var epoch = startWorking()
        defer { stopWorking(epoch) }
        do {
            let tokens = try await request()
            let claims = try TokenClaims(token: tokens.accessToken)
            try tokenStore.save(tokens)
            sessionEpoch += 1
            // The session this call began is the one its work belongs to now.
            epoch = sessionEpoch
            food.begin(userId: claims.userId)
            phase = .signedIn(userId: claims.userId)
            await loadOnboardingStatus(userId: claims.userId)
        } catch let error as BackendError {
            show(error, duringSignIn: true, session: sessionEpoch)
            haptics.play(.failed)
        } catch is KeychainError {
            // The server accepted the credentials but the token could not be stored,
            // so there is no session to continue with.
            errorMessage = "Signed in, but this device could not save the session."
            haptics.play(.failed)
        } catch {
            errorMessage = "Something went wrong. Try again."
            haptics.play(.failed)
        }
    }

    /// Runs one onboarding write, then reads the status back so the server
    /// decides which step comes next.
    private func save(userId: Int64, _ write: () async throws -> Void) async {
        let session = startWorking()
        defer { stopWorking(session) }
        do {
            try await write()
        } catch let error as BackendError {
            // Asked first: showing the error can itself end the session.
            let isOurs = session == sessionEpoch
            show(error, duringSignIn: false, session: session)
            if isOurs { haptics.play(.failed) }
            return
        } catch {
            if session == sessionEpoch {
                errorMessage = "Something went wrong. Try again."
                haptics.play(.failed)
            }
            return
        }
        // After a sign-out the status read would be for the old user and
        // would land in the next session.
        guard session == sessionEpoch else { return }
        haptics.play(.done)
        await loadOnboardingStatus(userId: userId)
    }

    private func loadOnboardingStatus(userId: Int64) async {
        let session = sessionEpoch
        do {
            let status = try await backend.onboardingStatus(userId: userId)
            // The answer is dropped if the session ended while it was on its way.
            guard session == sessionEpoch else { return }
            onboarding = status
            if let saved = status.unitsPreference {
                units = saved
            }
        } catch let error as BackendError {
            show(error, duringSignIn: false, session: session)
        } catch {
            if session == sessionEpoch { errorMessage = "Something went wrong. Try again." }
        }
    }

    /// `session` is the session epoch the failed request started in.
    private func show(_ error: BackendError, duringSignIn: Bool, session: Int) {
        // What failed for a session that has ended says nothing about this one.
        guard duringSignIn || session == sessionEpoch else { return }
        switch error {
        case .unauthorized:
            if duringSignIn {
                errorMessage = "Email or password is incorrect."
            } else {
                // A refusal for an earlier session, one the user signed out of
                // or replaced with a new sign in, says nothing about this one. It
                // must not clear what is stored now or tell them a session ended.
                guard session == sessionEpoch else { return }
                // The token was rejected and could not be renewed. The session is
                // over; send the user to sign in.
                endSession()
                errorMessage = "Your session ended. Sign in again."
            }
        case .rateLimited(let retryAfter):
            if let retryAfter {
                errorMessage = "Too many attempts. Try again in \(retryAfter) seconds."
            } else {
                errorMessage = "Too many attempts. Try again in a minute."
            }
        case .problem(_, let problem):
            fieldErrors = problem.fieldErrors
            errorMessage = problem.fieldErrors.isEmpty ? (problem.detail ?? "The request was rejected.") : nil
        case .transport, .notSent:
            errorMessage = "Cannot reach the server. Check the connection."
            isOffline = true
        case .unexpectedStatus, .undecodableResponse:
            errorMessage = "The server gave an unexpected answer. Try again."
        case .openSessionExists:
            errorMessage = "A workout is already in progress."
        }
    }
}
