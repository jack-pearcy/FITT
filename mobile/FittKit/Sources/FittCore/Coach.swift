import Foundation

/// What the user agrees to before any training leaves the server for the coach.
/// The text and its version sit together: when the meaning of the text changes,
/// raise the version here and on the server, and everyone is asked again.
public enum CoachConsent {
    public static let version = 1
    public static let text = "To review your training, FITT sends your recent workouts and your goal to an AI service. Nothing else about you is sent. Turn this off any time in Settings."
    /// Who receives it, shown wherever the text is. The user agrees to this too:
    /// a change here also raises the version.
    public static let recipient = "The AI service is run by Anthropic."

    /// The server's code for a review asked for without a stored agreement.
    public static let requiredCode = "COACH_CONSENT_REQUIRED"
    /// The server's code for another wording than it asks for: the app needs an update.
    public static let versionCode = "COACH_CONSENT_VERSION"
}

/// Mirrors the backend `CoachStatusResponse`: what the coach screen needs before
/// a review is asked for. Reading it uses no review.
public struct CoachStatus: Decodable, Equatable, Sendable {
    /// False when this server has no coach set up.
    public let available: Bool
    public var consentGranted: Bool
    /// The wording the server wants an agreement to.
    public let consentVersion: Int
    public var reviewsLeft: Int
    public let dailyLimit: Int
    /// Seconds until a review comes back. Zero while there are reviews left.
    public let retryAfterSeconds: Int

    public init(available: Bool, consentGranted: Bool, consentVersion: Int, reviewsLeft: Int, dailyLimit: Int, retryAfterSeconds: Int) {
        self.available = available
        self.consentGranted = consentGranted
        self.consentVersion = consentVersion
        self.reviewsLeft = reviewsLeft
        self.dailyLimit = dailyLimit
        self.retryAfterSeconds = retryAfterSeconds
    }

    /// False when the server asks about a wording this version of the app does not have.
    public var canAskForConsent: Bool { consentVersion == CoachConsent.version }

    /// When a review comes back, rounded up to the next minute: at the minute
    /// shown, it is there.
    public static func timeText(_ date: Date) -> String {
        Date(timeIntervalSinceReferenceDate: (date.timeIntervalSinceReferenceDate / 60).rounded(.up) * 60)
            .formatted(date: .abbreviated, time: .shortened)
    }
}

/// Mirrors the backend `CoachReviewResponse`. The text comes from a language
/// model, so it is shown as plain text only, never as Markdown or links.
public struct CoachReview: Decodable, Equatable, Sendable {
    public let review: String
    public let sessionsReviewed: Int
    public let reviewsLeft: Int

    public init(review: String, sessionsReviewed: Int, reviewsLeft: Int) {
        self.review = review
        self.sessionsReviewed = sessionsReviewed
        self.reviewsLeft = reviewsLeft
    }

    /// The answer split at its blank lines, so the screen can space the parts
    /// without reading any formatting out of a text a model wrote.
    public var paragraphs: [String] {
        review.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            .split { $0.allSatisfy(\.isWhitespace) }
            .map { $0.joined(separator: "\n") }
    }

    public var basisText: String {
        sessionsReviewed == 1 ? "Based on your last session." : "Based on your last \(sessionsReviewed) sessions."
    }
}
