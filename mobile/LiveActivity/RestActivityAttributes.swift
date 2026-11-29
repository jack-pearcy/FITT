import ActivityKit
import Foundation

/// What the rest countdown on the Lock Screen and in the Dynamic Island shows.
/// Built into both the app, which starts it, and the widget extension, which
/// draws it. It holds the rest times and the exercise name and nothing else
/// about the user, and it never leaves the phone: there is no push update.
struct RestActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var startedAt: Date
        var endsAt: Date
        var exercise: String?
    }
}

/// The colours of the countdown. The widget extension cannot use FittUI's
/// Theme, so these repeat its tokens: keep them equal to Theme.accent,
/// Theme.textPrimary, Theme.textSecondary and Theme.canvas.
enum RestActivityStyle {
    static let accentHex: UInt32 = 0xC8FF00
    static let textPrimaryHex: UInt32 = 0xF4F6F9
    static let textSecondaryHex: UInt32 = 0x8A94A6
    static let canvasHex: UInt32 = 0x0B0D10
}
