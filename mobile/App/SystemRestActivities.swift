import ActivityKit
import FittCore
import FittUI
import Foundation

/// The rest countdown through ActivityKit. The model decides when rest starts,
/// moves and ends; this only mirrors it on the Lock Screen and in the Dynamic
/// Island. Nothing is sent anywhere: the activity is local, with no push token.
@MainActor
final class SystemRestActivities: RestActivities {
    private enum Command: Sendable {
        case show(RestActivityAttributes.ContentState)
        case end
    }

    /// Commands go to one task that owns the activity, so they run in the
    /// order the model sent them and the activity never crosses threads.
    private let commands: AsyncStream<Command>.Continuation

    init() {
        let (stream, commands) = AsyncStream<Command>.makeStream()
        self.commands = commands
        // Lives as long as the app: the one instance is made at launch. Ending
        // the stream in deinit lets the task finish.
        Task.detached { await Self.run(stream) }
    }

    deinit {
        commands.finish()
    }

    func show(_ timer: RestTimer, exercise: String?) {
        commands.yield(.show(.init(startedAt: timer.startedAt, endsAt: timer.endsAt, exercise: exercise)))
    }

    func end() {
        commands.yield(.end)
    }

    private nonisolated static func run(_ commands: AsyncStream<Command>) async {
        // A countdown left from a run of the app that was closed has no rest
        // behind it any more, so it goes as soon as the app starts again.
        for leftover in Activity<RestActivityAttributes>.activities {
            await leftover.end(nil, dismissalPolicy: .immediate)
        }
        var activity: Activity<RestActivityAttributes>?
        for await command in commands {
            switch command {
            case .show(let state):
                // Stale at the end of rest: the countdown then reads "Rest over".
                let content = ActivityContent(state: state, staleDate: state.endsAt)
                if let activity {
                    await activity.update(content)
                } else if ActivityAuthorizationInfo().areActivitiesEnabled {
                    // Off when the user turned Live Activities off for the app.
                    // A refusal, for one when too many run, is not shown either:
                    // the in-app timer and the alert carry on, so nothing is lost.
                    activity = try? Activity.request(attributes: RestActivityAttributes(), content: content)
                }
            case .end:
                // Rest that is skipped, done or replaced has nothing left to show.
                await activity?.end(nil, dismissalPolicy: .immediate)
                activity = nil
            }
        }
    }
}
