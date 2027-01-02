import CoreHaptics
import Observation
import SwiftUI

/// What the user can feel, named by what happened and not by how it feels. No
/// screen picks a vibration of its own, so the same event is the same everywhere.
public enum Haptic: CaseIterable, Sendable {
    /// The server has what was asked for: a set, a weight, a plan.
    case done
    /// A value moved one notch.
    case step
    /// A workout began.
    case started
    /// Something was deleted, and the server has confirmed it.
    case removed
    /// What the user just asked for did not happen.
    case failed
    /// Rest is over.
    case timeUp
    /// A workout was finished.
    case milestone

    /// The system pattern. `milestone` uses this one only on a device that
    /// cannot play its own.
    var feedback: SensoryFeedback {
        switch self {
        case .done, .milestone: .success
        case .step: .selection
        // SwiftUI can give every weight the same pattern, so the strength is
        // what tells this one from `timeUp`.
        case .started: .impact(weight: .medium, intensity: 0.7)
        case .removed: .impact(flexibility: .soft)
        case .failed: .error
        case .timeUp: .impact(weight: .heavy)
        }
    }
}

/// Carries each haptic from the place that knows something happened to the one
/// place that plays it. A save, a start, a delete or a failed request is played
/// after the server has answered, so none of them is felt before it is true.
@MainActor
@Observable
public final class HapticEvents {
    public struct Event: Equatable, Sendable {
        public let haptic: Haptic
        /// Goes up by one each time, so the same haptic twice is two events.
        public let number: Int
    }

    /// The newest event. Nil until there is one.
    public private(set) var latest: Event?
    /// The switch in Settings. Kept on this device only.
    public private(set) var isOn: Bool
    /// An event of an app that is not on screen is dropped, not kept for later.
    @ObservationIgnored var isInBackground = false

    private let deviceSettings: DeviceSettings

    public init(deviceSettings: DeviceSettings = DeviceSettings()) {
        self.deviceSettings = deviceSettings
        isOn = deviceSettings.hapticsOn
    }

    public func play(_ haptic: Haptic) {
        guard isOn, !isInBackground else { return }
        latest = Event(haptic: haptic, number: (latest?.number ?? 0) + 1)
    }

    public func setOn(_ on: Bool) {
        deviceSettings.hapticsOn = on
        isOn = on
    }
}

extension Binding where Value: Equatable & Sendable {
    /// For a stepper: each notch the user moves it is felt. Not for a picker, a
    /// switch or a slider, which have a tap of their own.
    @MainActor
    func stepped(_ haptics: HapticEvents) -> Binding<Value> {
        Binding(
            get: { wrappedValue },
            set: { new in
                if new != wrappedValue { haptics.play(.step) }
                wrappedValue = new
            })
    }
}

extension View {
    /// Plays what `events` sends. Used once, at the root of the app.
    func playsHaptics(_ events: HapticEvents) -> some View {
        modifier(HapticPlayer(events: events))
    }
}

/// Reads the events in a body of its own, so a haptic does not redraw the app.
private struct HapticPlayer: ViewModifier {
    let events: HapticEvents
    @Environment(\.scenePhase) private var scenePhase
    @State private var milestone = MilestonePattern()
    /// Goes up when the milestone pattern could not be played.
    @State private var missedMilestones = 0

    func body(content: Content) -> some View {
        content
            .onChange(of: scenePhase, initial: true) { _, phase in events.isInBackground = phase == .background }
            .sensoryFeedback(trigger: events.latest) { _, new in
                new?.haptic == .milestone ? nil : new?.haptic.feedback
            }
            .onChange(of: events.latest) { _, new in
                if new?.haptic == .milestone, !milestone.play() { missedMilestones += 1 }
            }
            .sensoryFeedback(Haptic.milestone.feedback, trigger: missedMilestones)
    }
}

/// Three rising taps, which no system pattern has.
@MainActor
final class MilestonePattern {
    private var engine: CHHapticEngine?

    /// Seconds from the start, strength and sharpness of each tap.
    nonisolated static let taps: [(time: TimeInterval, intensity: Float, sharpness: Float)] = [
        (0, 0.5, 0.3), (0.12, 0.7, 0.45), (0.26, 1, 0.6),
    ]

    /// False when this device cannot play it, so the caller can play the
    /// system pattern in its place.
    func play() -> Bool {
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else { return false }
        do {
            let engine = try self.engine ?? CHHapticEngine()
            // Music in another app plays on, and the engine stops by itself.
            engine.playsHapticsOnly = true
            engine.isAutoShutdownEnabled = true
            self.engine = engine
            try engine.start()
            try engine.makePlayer(with: Self.pattern()).start(atTime: CHHapticTimeImmediate)
            return true
        } catch {
            // The system can end an engine. The next milestone gets a new one.
            engine = nil
            return false
        }
    }

    nonisolated static func pattern() throws -> CHHapticPattern {
        try CHHapticPattern(
            events: taps.map { tap in
                CHHapticEvent(
                    eventType: .hapticTransient,
                    parameters: [
                        CHHapticEventParameter(parameterID: .hapticIntensity, value: tap.intensity),
                        CHHapticEventParameter(parameterID: .hapticSharpness, value: tap.sharpness),
                    ],
                    relativeTime: tap.time)
            },
            parameters: [])
    }
}
