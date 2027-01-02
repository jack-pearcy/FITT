import FittAPI
import SwiftUI

/// The one token store and the one backend client of the phone app.
///
/// The app target makes this once and hands it to everything that talks to the
/// server: the screens, and the part that answers the watch. They must share
/// it, because only one of them may renew the session at a time.
public struct AppServices: Sendable {
    public let tokenStore: any TokenStore
    public let backend: Backend

    public init(config: BackendConfig) {
        let tokenStore = KeychainTokenStore()
        self.tokenStore = tokenStore
        self.backend = Backend(config: config, tokenStore: tokenStore)
    }
}

/// The single view the app target shows. It owns the app model and chooses
/// between loading, sign in, and the signed-in screens.
public struct RootView: View {
    @State private var model: AppModel

    /// `restActivities` shows rest on the Lock Screen. The app target passes the
    /// ActivityKit version, which needs the app's widget extension.
    public init(services: AppServices, restActivities: (any RestActivities)? = nil) {
        _model = State(initialValue: AppModel(
            backend: services.backend,
            tokenStore: services.tokenStore,
            drafts: DraftStore(),
            restAlerts: SystemRestAlerts(),
            restActivities: restActivities,
            reviewWait: SystemReviewWait()
        ))
    }

    public var body: some View {
        ZStack {
            switch model.phase {
            case .loading:
                // A Keychain that could not be read at launch leaves a message
                // here, with Try Again to read it once the phone is unlocked.
                OnboardingUnknownView(
                    content: OnboardingUnknownContent.state(
                        errorMessage: model.errorMessage, retryOffered: false, heldProblem: nil),
                    retry: { await model.start() }
                )
                .transition(.opacity)
            case .signedOut:
                SignInView()
                    .transition(.opacity)
            case .signedIn:
                SignedInView()
                    .transition(.opacity)
            }
        }
        // One screen fades into the next, so signing in or out is not a hard cut.
        .motion(value: model.phase)
        .motion(value: model.onboardingComplete)
        .playsHaptics(model.haptics)
        .environment(model)
        .environment(model.haptics)
        .fittTheme()
        .task { await model.start() }
    }
}

/// Chooses the screen for a signed-in user from what the server says is done.
private struct SignedInView: View {
    @Environment(AppModel.self) private var model
    /// Whether the delete screen is pushed over onboarding. It lives with this
    /// view, so it is gone with the rest of onboarding once the account is.
    @State private var isDeletingAccount = false
    /// What a failed status read said, before the delete screen was opened or
    /// while it was up. That screen clears the shared message, so it is kept
    /// here for the way back.
    @State private var heldProblem: String?
    /// True once the delete screen was left after a status read had failed.
    @State private var retryOffered = false

    var body: some View {
        // Not while the delete screen is up. A status read can finish under it,
        // and swapping to the tabs then would throw the screen and the typed
        // password away with no reason given.
        if SignedInContent.showsHome(
            onboardingComplete: model.onboarding?.onboardingComplete == true,
            isDeletingAccount: isDeletingAccount
        ) {
            HomeView()
        } else {
            // Onboarding has no tabs, so it carries its own way out.
            NavigationStack {
                ZStack {
                    if let onboarding = model.onboarding {
                        if onboarding.biometricsComplete {
                            GoalsStepView().entrance(.forward)
                        } else {
                            BiometricsStepView().entrance(.firstStep)
                        }
                    } else {
                        OnboardingUnknownView(
                            content: .state(
                                errorMessage: model.errorMessage,
                                retryOffered: retryOffered,
                                heldProblem: heldProblem
                            ),
                            retry: {
                                retryOffered = false
                                heldProblem = nil
                                await model.refreshOnboarding()
                            }
                        )
                    }
                }
                // Step two comes in from the side, as a pushed screen does.
                .motion(value: model.onboarding?.biometricsComplete)
                // The loading and failed states have no title of their own to hang this on.
                .canvas()
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        // An account can be deleted from here, before any body data
                        // is given. The label is text, so the bar's large content
                        // viewer shows it at the largest text sizes.
                        Menu {
                            Button("Sign Out") {
                                Task { await model.signOut() }
                            }
                            .accessibilityLabel("Sign Out")
                            .accessibilityIdentifier("signOut")
                            Button("Delete Account", role: .destructive) {
                                heldProblem = model.onboarding == nil ? model.errorMessage : nil
                                isDeletingAccount = true
                            }
                            .accessibilityLabel("Delete Account")
                            .accessibilityIdentifier("deleteAccount")
                        } label: {
                            Text("Account")
                        }
                        .accessibilityLabel("Account")
                        .accessibilityHint("Sign out or delete your account")
                        .accessibilityIdentifier("accountMenu")
                        .secondaryAction()
                    }
                }
                .navigationDestination(isPresented: $isDeletingAccount) {
                    DeleteAccountView()
                }
                // The delete screen clears the message a failed status load left.
                // Coming back with the status still unknown, offer Try Again when
                // a read is known to have failed, so the user is not left on a
                // spinner with no way on. Nothing is sent here: this only sets
                // what the screen shows. A read that is still out is not a
                // failure: the spinner stays and its answer moves the screen on.
                .onChange(of: isDeletingAccount) {
                    if !isDeletingAccount {
                        retryOffered = SignedInContent.offersRetry(
                            statusKnown: model.onboarding != nil,
                            heldProblem: heldProblem
                        )
                    }
                }
                // A status read that fails while the delete screen is up would be
                // wiped by that screen on the way back, so it is kept here.
                .onChange(of: model.errorMessage) {
                    if let problem = SignedInContent.problemToHold(
                        isDeletingAccount: isDeletingAccount,
                        statusKnown: model.onboarding != nil,
                        errorMessage: model.errorMessage
                    ) {
                        heldProblem = problem
                    }
                }
            }
        }
    }
}

/// The small decisions SignedInView makes, kept apart from the view so tests reach them.
enum SignedInContent {
    /// The tabs show once onboarding is complete, but not while the delete
    /// screen is up over onboarding.
    nonisolated static func showsHome(onboardingComplete: Bool, isDeletingAccount: Bool) -> Bool {
        onboardingComplete && !isDeletingAccount
    }

    /// Try Again is offered on the way back from the delete screen only when
    /// the status is still unknown and a read is known to have failed.
    nonisolated static func offersRetry(statusKnown: Bool, heldProblem: String?) -> Bool {
        !statusKnown && heldProblem != nil
    }

    /// The message to keep when one appears under the delete screen, only with
    /// the status unknown. It may be the answer to a failed delete and not to
    /// the status read: the two cannot be told apart from here. Either way a
    /// request has just failed and the status is still unknown, so the message
    /// with Try Again is a true thing to show on the way back.
    nonisolated static func problemToHold(isDeletingAccount: Bool, statusKnown: Bool, errorMessage: String?) -> String? {
        guard isDeletingAccount, !statusKnown else { return nil }
        return errorMessage
    }
}

/// What the screen for an unknown onboarding status shows.
enum OnboardingUnknownContent: Equatable {
    case loading
    /// The status could not be loaded. The message comes with Try Again.
    case failed(String)

    /// A message from the model always shows. With none, the screen is loading,
    /// unless the delete screen was opened and left after a read had failed:
    /// that screen clears the model's message, so what it said is shown again.
    nonisolated static func state(errorMessage: String?, retryOffered: Bool, heldProblem: String?) -> Self {
        if let errorMessage {
            .failed(errorMessage)
        } else if retryOffered, let heldProblem {
            .failed(heldProblem)
        } else {
            .loading
        }
    }
}

/// Shown while the onboarding status is loading, or when it could not be loaded.
private struct OnboardingUnknownView: View {
    @Environment(AppModel.self) private var model
    let content: OnboardingUnknownContent
    let retry: () async -> Void

    var body: some View {
        switch content {
        case .failed(let message):
            VStack(spacing: 16) {
                Text(message)
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("error")
                Button("Try Again") {
                    Task { await retry() }
                }
                .disabled(model.isWorking)
                .accessibilityIdentifier("retry")
            }
            .padding()
        case .loading:
            ProgressView()
        }
    }
}
