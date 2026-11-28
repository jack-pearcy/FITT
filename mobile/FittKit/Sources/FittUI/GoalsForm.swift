import FittCore
import SwiftUI

/// The goals form, shared by onboarding and by the change goals screen.
/// The caller owns the draft and decides what submitting does.
struct GoalsForm: View {
    @Environment(AppModel.self) private var model
    @Binding var draft: GoalsDraft
    let submitTitle: String
    let submit: () -> Void
    @FocusState private var focus: Field?

    private enum Field { case targetWeight, timelineWeeks, calories, maintenance, adjustment }

    var body: some View {
        ThemedForm {
            Section {
                Picker("Goal", selection: $draft.direction) {
                    ForEach(GoalDirection.allCases, id: \.self) { direction in
                        Text(direction.label).tag(Optional(direction))
                    }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("direction")
                FieldError(field: "goalDirection")
            }

            Section {
                LabeledContent("Target weight") {
                    TextField(model.units == .metric ? "kg" : "lb", text: $draft.targetWeight)
                        .numberEntry(decimal: true)
                        .focused($focus, equals: .targetWeight)
                        .accessibilityIdentifier("targetWeight")
                }
                FieldError(field: "targetWeightKg")

                LabeledContent("Timeline") {
                    TextField("weeks", text: $draft.timelineWeeks)
                        .numberEntry(decimal: false)
                        .focused($focus, equals: .timelineWeeks)
                        .accessibilityIdentifier("timelineWeeks")
                }
                FieldError(field: "timelineWeeks")
            } header: {
                Text("Optional").sectionLabel()
            } footer: {
                Text(model.units == .metric ? "Target weight is in kilograms." : "Target weight is in pounds.")
            }

            Section {
                Picker("Calories", selection: $draft.mode) {
                    Text("Automatic").tag(CalorieGoalMode.auto)
                    Text("Manual").tag(CalorieGoalMode.manual)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("calorieMode")

                if draft.mode == .manual {
                    LabeledContent("Daily calories") {
                        TextField("kcal", text: $draft.calories)
                            .numberEntry(decimal: false)
                            .focused($focus, equals: .calories)
                            .accessibilityIdentifier("calories")
                    }
                    FieldError(field: "calorieGoal")
                } else {
                    // Both optional: empty keeps the estimate and the built-in amount.
                    LabeledContent("My maintenance") {
                        TextField(model.maintenanceCalories.map(String.init) ?? "kcal", text: $draft.maintenance)
                            .numberEntry(decimal: false)
                            .focused($focus, equals: .maintenance)
                            .accessibilityLabel("My maintenance, calories a day")
                            .accessibilityIdentifier("maintenanceOverride")
                    }
                    FieldError(field: "maintenanceOverrideKcal")

                    LabeledContent("Adjust by") {
                        TextField(builtInAdjustment, text: $draft.adjustment)
                            .signedNumberEntry()
                            .focused($focus, equals: .adjustment)
                            .accessibilityLabel("Adjust by, calories a day, plus or minus")
                            .accessibilityIdentifier("adjustment")
                    }
                    FieldError(field: "adjustmentKcal")
                }
            } header: {
                Text("Daily calorie goal").sectionLabel()
            } footer: {
                if draft.mode == .auto {
                    Text(autoFooter)
                        .accessibilityIdentifier("maintenance")
                }
            }

            ErrorSection()
            SubmitSection(title: submitTitle) {
                focus = nil
                submit()
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .keyboardDoneBar(isShown: focus != nil) { focus = nil }
        // A message about the last attempt is stale once the user edits the form.
        .onChange(of: draft) { model.clearErrors() }
        .task { await model.loadMaintenanceCalories() }
    }

    /// What Automatic adds when the user sets no amount of their own.
    private var builtInAdjustment: String {
        switch draft.direction {
        case .bulk: "+15%"
        case .cut: "-20%"
        case .maintain, nil: "0"
        }
    }

    private var autoFooter: String {
        let estimate = model.maintenanceCalories.map { "Your estimated maintenance is about \($0.formatted()) calories a day. " } ?? ""
        return estimate + "Leave My maintenance empty to use the estimate. Adjust by is a daily surplus (+) or deficit (-) in place of the built-in amount."
    }
}
