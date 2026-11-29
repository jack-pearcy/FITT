import FittCore
import Foundation

/// The rest countdown on the Lock Screen and in the Dynamic Island. Behind a
/// protocol so the model can be tested without ActivityKit, which only runs in
/// an app bundle on iOS. The app target supplies the ActivityKit version.
/// Nothing here leaves the device: there is no push update and no server.
@MainActor
public protocol RestActivities: AnyObject {
    /// Shows `timer`, or moves the countdown already shown to it.
    func show(_ timer: RestTimer, exercise: String?)
    /// Takes the countdown away.
    func end()
}
