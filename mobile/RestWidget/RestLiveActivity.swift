import ActivityKit
import SwiftUI
import WidgetKit

/// The widget extension holds only the rest countdown: there are no home
/// screen widgets.
@main
struct FittWidgets: WidgetBundle {
    var body: some Widget {
        RestLiveActivity()
    }
}

private extension Color {
    init(rest hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255)
    }

    static let restAccent = Color(rest: RestActivityStyle.accentHex)
    static let restText = Color(rest: RestActivityStyle.textPrimaryHex)
    static let restSecondary = Color(rest: RestActivityStyle.textSecondaryHex)
    static let restCanvas = Color(rest: RestActivityStyle.canvasHex)
}

/// The time left, counted by the system, so it ticks with no update from the
/// app. "Rest over" once the rest has run out.
private struct RestCountdown: View {
    let state: RestActivityAttributes.ContentState
    let isStale: Bool

    var body: some View {
        if isStale || state.endsAt <= .now {
            Text("Rest over")
                .foregroundStyle(Color.restAccent)
        } else {
            Text(timerInterval: state.startedAt...state.endsAt, countsDown: true)
                .monospacedDigit()
                .foregroundStyle(Color.restText)
        }
    }
}

struct RestLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RestActivityAttributes.self) { context in
            // Lock Screen and banner.
            HStack(spacing: 12) {
                Image(systemName: "timer")
                    .font(.title2)
                    .foregroundStyle(Color.restAccent)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Rest")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.restSecondary)
                    if let exercise = context.state.exercise {
                        Text(exercise)
                            .font(.subheadline)
                            .foregroundStyle(Color.restText)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                RestCountdown(state: context.state, isStale: context.isStale)
                    .font(.title.weight(.semibold))
                    .multilineTextAlignment(.trailing)
            }
            .padding()
            .activityBackgroundTint(Color.restCanvas)
            .activitySystemActionForegroundColor(Color.restAccent)
            .accessibilityElement(children: .combine)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label("Rest", systemImage: "timer")
                        .foregroundStyle(Color.restAccent)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    RestCountdown(state: context.state, isStale: context.isStale)
                        .font(.title2.weight(.semibold))
                        .multilineTextAlignment(.trailing)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    if let exercise = context.state.exercise {
                        Text(exercise)
                            .font(.subheadline)
                            .foregroundStyle(Color.restSecondary)
                            .lineLimit(1)
                    }
                }
            } compactLeading: {
                Image(systemName: "timer")
                    .foregroundStyle(Color.restAccent)
                    .accessibilityLabel("Rest")
            } compactTrailing: {
                RestCountdown(state: context.state, isStale: context.isStale)
                    .frame(maxWidth: 52)
                    .font(.caption.weight(.semibold))
            } minimal: {
                Image(systemName: "timer")
                    .foregroundStyle(Color.restAccent)
                    .accessibilityLabel("Rest")
            }
            .keylineTint(Color.restAccent)
        }
    }
}
