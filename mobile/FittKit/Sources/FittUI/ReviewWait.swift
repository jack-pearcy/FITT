import Foundation
#if os(iOS)
import UIKit
#endif

/// Keeps the app running while a coach review is out. The answer is paid for,
/// and a phone that locks itself stops the app before the answer arrives.
/// Behind a protocol so the tests can see that every wait is ended.
@MainActor
public protocol ReviewWait: AnyObject {
    /// Starts one wait. The id ends that wait only: after a sign-out, the next
    /// user's review can be out together with the old one.
    func begin() -> UUID
    func end(_ id: UUID)
}

/// Keeps the screen on, and asks iOS for more time when the user leaves the app.
/// That time is about half a minute, less than a slow review takes, so a review
/// can still be lost behind a locked screen. The waiting text asks to stay.
@MainActor
final class SystemReviewWait: ReviewWait {
    #if os(iOS)
    private var tasks: [UUID: UIBackgroundTaskIdentifier] = [:]

    func begin() -> UUID {
        let id = UUID()
        tasks[id] = UIApplication.shared.beginBackgroundTask(withName: "Coach review") { [weak self] in
            // iOS closes an app that keeps its task past this point. The wait
            // itself goes on, for a user who comes back before the answer.
            self?.endBackgroundTask(id)
        }
        UIApplication.shared.isIdleTimerDisabled = true
        return id
    }

    func end(_ id: UUID) {
        endBackgroundTask(id)
        tasks[id] = nil
        UIApplication.shared.isIdleTimerDisabled = !tasks.isEmpty
    }

    private func endBackgroundTask(_ id: UUID) {
        guard let task = tasks[id], task != .invalid else { return }
        tasks[id] = .invalid
        UIApplication.shared.endBackgroundTask(task)
    }
    #else
    func begin() -> UUID { UUID() }
    func end(_ id: UUID) {}
    #endif
}
