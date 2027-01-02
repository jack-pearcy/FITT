import FittCore
import SwiftUI

/// What the workout that was just finished adds up to. It stays until Done.
struct SummaryView: View {
    let summary: WorkoutSummary
    let units: UnitsPreference
    /// Called when the plate with the record lands, or at once where there is no plate.
    let landed: () -> Void
    let done: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollView {
            VStack(spacing: Theme.Space.l) {
                if let best = summary.records.first {
                    // At accessibility sizes the cards below need the room.
                    if !typeSize.isAccessibilitySize {
                        RecordPlate(weight: units.weightText(kilograms: best.estimate), date: summary.startedAt)
                            .accessibilityHidden(true)
                    }
                    records.rises(0)
                }
                if let text = MuscleVolumeContent.volumeText(kilograms: summary.totalWeight, units: units) {
                    VStack(alignment: .leading, spacing: Theme.Space.xs) {
                        Text("Total weight").sectionLabel()
                        CountUp(to: NSDecimalNumber(decimal: summary.totalWeight).doubleValue) { kilograms in
                            Text(MuscleVolumeContent.volumeText(kilograms: Decimal(kilograms), units: units) ?? "0 \(units.weightLabel)")
                        }
                        .heroMetric()
                    }
                    .card()
                    .accessibilityElement()
                    .accessibilityLabel("Total weight, \(text)")
                    .rises(1)
                }
                let layout = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(spacing: Theme.Space.l)) : AnyLayout(HStackLayout(spacing: Theme.Space.m))
                layout {
                    if let time = summary.durationText { figure("Time", time) }
                    figure("Sets", "\(summary.sets)")
                }
                .rises(2)
            }
            .padding(Theme.Space.l)
        }
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaInset(edge: .bottom) {
            Button("Done", action: done)
                .buttonStyle(PrimaryButtonStyle())
                .padding(Theme.Space.l)
                .accessibilityIdentifier("closeSummary")
        }
        .canvas()
        .task {
            if !typeSize.isAccessibilitySize, !reduceMotion {
                try? await Task.sleep(for: RecordPlate.leadIn)
            }
            if !Task.isCancelled { landed() }
        }
        #if os(iOS)
        // With a large title the last cards would be under the button.
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    private var records: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            Text(summary.records.count == 1 ? "New record" : "\(summary.records.count) new records").sectionLabel()
            ForEach(summary.records) { record in
                VStack(alignment: .leading, spacing: 2) {
                    Text(record.exercise.name).font(.headline)
                    Text(Self.recordText(record, units: units))
                        .font(.subheadline)
                        .monospacedDigit()
                        .foregroundStyle(Theme.textSecondary)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .card()
        .accessibilityIdentifier("records")
    }

    private func figure(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: Theme.Space.xs) {
            Text(title).sectionLabel()
            Text(value)
                .font(.title2.weight(.bold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .card()
        .accessibilityElement(children: .combine)
    }

    /// "Estimated max 104 kg, up 2 kg"
    nonisolated static func recordText(_ record: WorkoutSummary.Record, units: UnitsPreference) -> String {
        let now = "Estimated max \(units.weightText(kilograms: record.estimate))"
        // A gain below a tenth would read "up 0 kg".
        guard units.shown(kilograms: record.gain) >= Decimal(1) / 10 else { return now }
        return "\(now), up \(units.weightText(kilograms: record.gain))"
    }
}

extension WorkoutSummary {
    var durationText: String? { duration.map(WorkoutSession.durationText) }
}

/// Counts from zero to a number once, when it appears. Under Reduce Motion the
/// number is simply there.
private struct CountUp<Label: View>: View {
    let to: Double
    @ViewBuilder let label: (Double) -> Label
    @State private var value = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Counting(value: reduceMotion ? to : value, label: label)
            .onAppear { withAnimation(.easeOut(duration: 0.7).delay(0.15)) { value = to } }
    }

    private struct Counting: View, Animatable {
        var value: Double
        let label: (Double) -> Label

        nonisolated var animatableData: Double {
            get { value }
            set { value = newValue }
        }

        var body: some View { label(value) }
    }
}

private extension View {
    /// One card after the other rises into place. Under Reduce Motion they fade in.
    func rises(_ place: Int) -> some View { modifier(Rise(place: place)) }
}

private struct Rise: ViewModifier {
    let place: Int
    @State private var isUp = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(isUp ? 1 : 0)
            .offset(y: isUp || reduceMotion ? 0 : 24)
            .onAppear {
                withAnimation(Theme.animation(reduceMotion: reduceMotion).delay(Double(place) * 0.06)) { isUp = true }
            }
    }
}

#if DEBUG
#Preview("Record") {
    let bench = Exercise(id: 1, name: "Barbell Bench Press", muscleGroup: .chest, custom: false)
    let workout = { (id: Int64, weight: Decimal) in
        WorkoutSession(
            id: id, planId: nil, startedAt: Date(timeIntervalSince1970: 1_790_000_000), finishedAt: Date(timeIntervalSince1970: 1_790_003_120),
            exerciseEntries: [ExerciseEntry(id: id, orderIndex: 0, exercise: bench, sets: (1...12).map {
                SetEntry(id: id * 100 + Int64($0), setNumber: $0, reps: 8, weight: weight, rpe: nil, completed: true)
            })])
    }
    if let summary = WorkoutSummary(workout(2, 82), history: [workout(1, 80)]) {
        SummaryView(summary: summary, units: .metric, landed: {}, done: {}).fittTheme()
    }
}
#endif
