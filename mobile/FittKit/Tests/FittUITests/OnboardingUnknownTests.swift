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

    @Test("back from the delete screen with nothing said before, Try Again is offered with a plain line")
    func backFromDeleteWithNoMessage() {
        #expect(state(retryOffered: true) == .failed("Could not load your account. Try again."))
    }
}
