import FittCore
import SwiftUI

/// What the coach screen shows once the server has answered.
enum CoachPage: Equatable {
    /// This server has no coach set up.
    case unavailable
    /// The server asks about a wording this version of the app does not have.
    case updateNeeded
    case consent
    case ready(CoachStatus)

    /// Empty is a user with no finished workout, so there is nothing to review.
    /// A status already loaded stays on screen when a later call fails.
    nonisolated static func state(status: CoachStatus?, history: [WorkoutSession]?, problem: CoachProblem?) -> ScreenState<CoachPage> {
        guard let status else {
            guard let problem else { return .loading }
            return problem.isOffline ? .offline : .failed(problem.message)
        }
        if !status.available { return .content(.unavailable) }
        if !status.consentGranted { return .content(status.canAskForConsent ? .consent : .updateNeeded) }
        return history?.isEmpty == true ? .empty : .content(.ready(status))
    }
}

/// The AI coach, reached from Today: the agreement first, then one review at a time.
struct CoachView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        CoachContent(
            state: CoachPage.state(status: model.coachStatus, history: model.history, problem: model.coachProblem),
            retryAt: model.coachRetryAt,
            review: model.coachReview,
            isAsking: model.isAskingCoach,
            isWorking: model.isWorking,
            problem: model.coachProblem?.message,
            reviewProblem: model.coachReviewProblem,
            agree: { Task { await model.setCoachConsent(true) } },
            // Not tied to the screen: the answer is paid for, so leaving does not cancel it.
            ask: { Task { await model.askCoach() } },
            backToToday: { dismiss() },
            retry: { await model.loadCoach() }
        )
        .navigationTitle("Coach")
        // Again on the way back to the app: a used review may have come back since.
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            await model.loadCoach()
            await model.reloadEmptyHistory()
        }
        .task(id: model.coachRetryAt) { await model.waitForCoachRetry() }
        .onDisappear { model.clearCoachReviewProblem() }
        // The wait is long, so its start and its end are spoken, not only shown.
        .onChange(of: model.isAskingCoach) { _, isAsking in
            let message = CoachContent.announcement(
                isAsking: isAsking, problem: model.coachReviewProblem, hasReview: model.coachReview != nil)
            if let message {
                AccessibilityNotification.Announcement(message).post()
            }
        }
    }
}

struct CoachContent: View {
    static let caution = "Reviews are written by an AI, so they can be wrong. They are not medical advice."

    nonisolated static let waiting = "The coach is reading your workouts. This can take up to a minute. Keep FITT open."

    let state: ScreenState<CoachPage>
    var retryAt: Date?
    let review: CoachReview?
    let isAsking: Bool
    let isWorking: Bool
    let problem: String?
    let reviewProblem: String?
    let agree: () -> Void
    let ask: () -> Void
    let backToToday: () -> Void
    let retry: () async -> Void

    /// What VoiceOver says when a review goes out and when the wait is over.
    nonisolated static func announcement(isAsking: Bool, problem: String?, hasReview: Bool) -> String? {
        if isAsking { return waiting }
        return problem ?? (hasReview ? "Your review is ready." : nil)
    }

    /// How many reviews are left, or when the next one comes back.
    nonisolated static func reviewsLeftText(_ status: CoachStatus, retryAt: Date?) -> String {
        if status.reviewsLeft > 0 { return "\(status.reviewsLeft) of \(status.dailyLimit) reviews left." }
        guard let retryAt else { return "No reviews left right now." }
        return "No reviews left. Try again after \(CoachStatus.timeText(retryAt))."
    }

    var body: some View {
        StatesView(
            state: state,
            empty: EmptyState(
                title: "No finished workout yet",
                systemImage: "figure.strengthtraining.traditional",
                message: "Finish a workout, then the coach has something to review.",
                actionTitle: "Back to Today",
                action: backToToday
            ),
            retry: retry
        ) { page in
            ZStack { shown(page) }
        }
        .motion(value: state)
        .motion(value: review)
        .motion(value: isAsking)
        .canvas()
    }

    @ViewBuilder
    private func shown(_ page: CoachPage) -> some View {
        switch page {
        case .unavailable:
            ContentUnavailableView(
                "Coach not available",
                systemImage: "moon.zzz",
                description: Text("The coach is not switched on right now. Everything else works as usual.")
            )
        case .updateNeeded:
            ContentUnavailableView(
                "Update FITT",
                systemImage: "arrow.down.circle",
                description: Text("What the coach asks you to agree to has changed. Update the app to read it.")
            )
        case .consent:
            consent
        case .ready(let status):
            ready(status)
        }
    }

    private var consent: some View {
        ThemedList {
            Section {
                Text(CoachConsent.text)
                    .accessibilityIdentifier("consentText")
                Text(CoachConsent.recipient)
                SiteLinkRow(title: "Privacy Policy", destination: SiteLinks.privacy)
            } header: {
                Text("Before you start").sectionLabel()
            } footer: {
                Text(Self.caution)
            }
            Section {
                Button("Agree", action: agree)
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(isWorking)
                    .accessibilityIdentifier("agree")
                    .bareRow()
            } footer: {
                errorText(problem)
            }
        }
    }

    private func ready(_ status: CoachStatus) -> some View {
        ThemedList {
            Section {
                if let review {
                    VStack(alignment: .leading, spacing: Theme.Space.m) {
                        ForEach(Array(review.paragraphs.enumerated()), id: \.offset) { _, paragraph in
                            // Verbatim: a model wrote this, so nothing in it becomes a link or formatting.
                            Text(verbatim: paragraph)
                        }
                    }
                    .accessibilityIdentifier("review")
                } else {
                    Text("The coach reads your recent workouts and tells you what is going well, what to watch, and what to try next.")
                        .accessibilityIdentifier("coachIntro")
                }
            } header: {
                Text(review == nil ? "What it does" : "Your review").sectionLabel()
            } footer: {
                VStack(alignment: .leading, spacing: Theme.Space.xs) {
                    if let review {
                        Text(review.basisText)
                    }
                    Text(Self.caution)
                    if review != nil {
                        Text("This review is not saved. It is gone when you close the app.")
                    }
                }
            }
            Section {
                if isAsking {
                    HStack(spacing: Theme.Space.m) {
                        ProgressView()
                        Text(Self.waiting)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("waiting")
                } else {
                    Button("Ask for a Review", action: ask)
                        .buttonStyle(PrimaryButtonStyle())
                        .disabled(status.reviewsLeft == 0)
                        .accessibilityIdentifier("askCoach")
                        .bareRow()
                }
            } footer: {
                VStack(alignment: .leading, spacing: Theme.Space.xs) {
                    Text(Self.reviewsLeftText(status, retryAt: retryAt))
                        .accessibilityIdentifier("reviewsLeft")
                    errorText(reviewProblem ?? problem)
                }
            }
        }
        .refreshable { await retry() }
    }

    @ViewBuilder
    private func errorText(_ message: String?) -> some View {
        if let message {
            Text(message)
                .foregroundStyle(Theme.negative)
                .accessibilityIdentifier("error")
        }
    }
}

/// The switch in Settings that takes the agreement back, over the text agreed to.
/// It cannot give one: that is asked on the Coach page only.
struct CoachConsentSection: View {
    let status: CoachStatus?
    let isWorking: Bool
    let problem: String?
    let withdraw: () -> Void
    let retry: () async -> Void

    /// Shown while there is an agreement to take back, even with the coach
    /// switched off. After a failed call the server may hold one the app does
    /// not know of, so that shows the reason and a retry.
    nonisolated static func isShown(status: CoachStatus?, problem: String?) -> Bool {
        canWithdraw(status) || problem != nil
    }

    nonisolated static func canWithdraw(_ status: CoachStatus?) -> Bool {
        status?.consentGranted == true
    }

    var isShown: Bool { Self.isShown(status: status, problem: problem) }

    var body: some View {
        if isShown {
            Section {
                if Self.canWithdraw(status) {
                    Toggle("Share workouts with the coach", isOn: Binding(get: { true }, set: { if !$0 { withdraw() } }))
                        .disabled(isWorking)
                        .accessibilityIdentifier("coachConsent")
                } else {
                    Button("Try Again") { Task { await retry() } }
                        .accessibilityIdentifier("retryCoach")
                }
            } header: {
                Text("Coach").sectionLabel()
            } footer: {
                VStack(alignment: .leading, spacing: Theme.Space.xs) {
                    if Self.canWithdraw(status) {
                        Text("\(CoachConsent.text) \(CoachConsent.recipient)")
                    }
                    if let problem {
                        Text(problem)
                            .foregroundStyle(Theme.negative)
                            .accessibilityIdentifier("coachError")
                    }
                }
            }
        }
    }
}

#if DEBUG
/// Local data for previews. Nothing here reaches the network.
@MainActor
private func coachPreview(
    _ state: ScreenState<CoachPage>, review: CoachReview? = nil, isAsking: Bool = false
) -> some View {
    NavigationStack {
        CoachContent(
            state: state, review: review, isAsking: isAsking, isWorking: false, problem: nil,
            reviewProblem: nil, agree: {}, ask: {}, backToToday: {}, retry: {})
            .navigationTitle("Coach")
    }
    .fittTheme()
}

private func previewStatus(left: Int) -> ScreenState<CoachPage> {
    .content(.ready(CoachStatus(available: true, consentGranted: true, consentVersion: 1, reviewsLeft: left, dailyLimit: 5, retryAfterSeconds: 0)))
}

#Preview("Coach, consent") { coachPreview(.content(.consent)) }
#Preview("Coach, ask") { coachPreview(previewStatus(left: 5)) }
#Preview("Coach, waiting") { coachPreview(previewStatus(left: 5), isAsking: true) }
#Preview("Coach, answer") {
    coachPreview(previewStatus(left: 4), review: CoachReview(
        review: "Your bench press went from 80 to 85 kg in two weeks.", sessionsReviewed: 8, reviewsLeft: 4))
}
#endif
