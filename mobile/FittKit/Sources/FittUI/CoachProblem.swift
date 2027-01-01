/// Why the coach's status or agreement call failed.
public struct CoachProblem: Equatable, Sendable {
    let message: String
    var isOffline = false
}
