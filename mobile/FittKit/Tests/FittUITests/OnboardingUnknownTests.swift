import Testing
@testable import FittUI

@Suite("Unknown onboarding status screen")
struct OnboardingUnknownTests {
    private let offline = "Cannot reach the server. Check the connection."

    private func state(error: String? = nil, retryOffered: Bool = false, held: String? = nil) -> OnboardingUnknownContent {
        .state(errorMessage: error, retryOffered: retryOffered, heldProblem: held)
    }

    @Test("no message and no visit to the delete screen is loading")
    func loading() {
        #expect(state() == .loading)
        // A message held for the delete screen changes nothing until that screen is left.
        #expect(state(held: offline) == .loading)
    }

    @Test("a message from the model is shown with Try Again")
    func failed() {
        #expect(state(error: offline) == .failed(offline))
        #expect(state(error: offline, retryOffered: true, held: "An older message") == .failed(offline))
    }

    @Test("back from the delete screen, which cleared the message, Try Again is still offered with what was said")
    func backFromDeleteKeepsTheProblem() {
        #expect(state(retryOffered: true, held: offline) == .failed(offline))
    }

    @Test("with nothing held there is nothing to retry, so the screen stays loading")
    func nothingHeldStaysLoading() {
        #expect(state(retryOffered: true) == .loading)
    }

    @Test("back from the delete screen, Try Again is offered only when a read is known to have failed")
    func retryNeedsAKnownFailure() {
        #expect(SignedInContent.offersRetry(statusKnown: false, heldProblem: offline))
        // The first read is still out: no failure happened, so no retry beside it.
        #expect(!SignedInContent.offersRetry(statusKnown: false, heldProblem: nil))
        #expect(!SignedInContent.offersRetry(statusKnown: true, heldProblem: offline))
    }

    @Test("a message that appears under the delete screen is kept for the way back")
    func failureUnderTheDeleteScreenIsHeld() {
        #expect(SignedInContent.problemToHold(isDeletingAccount: true, statusKnown: false, errorMessage: offline) == offline)
        #expect(SignedInContent.problemToHold(isDeletingAccount: false, statusKnown: false, errorMessage: offline) == nil)
        #expect(SignedInContent.problemToHold(isDeletingAccount: true, statusKnown: true, errorMessage: offline) == nil)
        // A cleared message does not wipe what was held.
        #expect(SignedInContent.problemToHold(isDeletingAccount: true, statusKnown: false, errorMessage: nil) == nil)
    }

    @Test("the tabs do not replace onboarding while the delete screen is up")
    func tabsWaitForTheDeleteScreen() {
        #expect(SignedInContent.showsHome(onboardingComplete: true, isDeletingAccount: false))
        #expect(!SignedInContent.showsHome(onboardingComplete: true, isDeletingAccount: true))
        #expect(!SignedInContent.showsHome(onboardingComplete: false, isDeletingAccount: false))
    }
}
