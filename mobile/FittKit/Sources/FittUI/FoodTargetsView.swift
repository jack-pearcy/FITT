import FittCore
import SwiftUI

/// How much protein, carbs and fat to aim for in a day: what the server suggests,
/// or the user's own numbers.
struct FoodTargetsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var model: FoodTargetsModel
    @FocusState private var focus: Nutrient?

    init(food: FoodModel) {
        _model = State(initialValue: FoodTargetsModel(food: food))
    }

    var body: some View {
        ZStack {
            if let targets = model.targets, model.draft != nil {
                form(targets)
                    .entrance(.opacity)
            } else if let problem = model.problem {
                Group {
                    if problem.isOffline {
                        OfflineView { await model.load() }
                    } else {
                        LoadFailedView(message: problem.message) { await model.load() }
                    }
                }
                .entrance(.opacity)
            } else {
                SkeletonList()
                    .entrance(.opacity)
            }
        }
        .motion(value: model.targets == nil)
        .motion(value: model.problem)
        .canvas()
        .navigationTitle("Daily Targets")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task { if model.targets == nil { await model.load() } }
        .onChange(of: model.problem) { _, problem in
            if let problem { AccessibilityNotification.Announcement(problem.lines.joined(separator: ". ")).post() }
        }
    }

    private func form(_ targets: FoodTargets) -> some View {
        ThemedForm {
            Section {
                number(.proteinG, \.proteinG)
                number(.carbsG, \.carbsG)
                number(.fatG, \.fatG)
            } footer: {
                if let sum = model.draft?.sumText(goal: model.calorieGoal) {
                    Text(sum).accessibilityIdentifier("targetSum")
                }
            }
            .disabled(model.isSending)
            Section {
                Button {
                    focus = nil
                    Task {
                        guard await model.save() else { return }
                        AccessibilityNotification.Announcement("Targets saved").post()
                        dismiss()
                    }
                } label: {
                    HStack(spacing: Theme.Space.s) {
                        Text("Save")
                        if model.isSending { ProgressView().tint(Theme.canvas) }
                    }
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(model.isSending)
                .accessibilityIdentifier("submit")
                .bareRow()
            } footer: {
                FoodFormError(problem: model.problem)
            }
            LabeledSection("Suggested") {
                if let suggestion = targets.suggestionText {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(suggestion)
                            .foregroundStyle(Theme.textPrimary)
                        Text(targets.custom ? "From your calorie goal and body weight." : "From your calorie goal and body weight. You use these now.")
                            .font(.footnote)
                            .foregroundStyle(Theme.textSecondary)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("suggestion")
                    if targets.custom {
                        Button("Use Suggested") {
                            focus = nil
                            Task { await useSuggested() }
                        }
                        .frame(minHeight: 44)
                        .disabled(model.isSending)
                        .accessibilityIdentifier("useSuggested")
                    }
                } else {
                    Text("For a suggestion, set a calorie goal and log your weight.")
                        .foregroundStyle(Theme.textSecondary)
                        .accessibilityIdentifier("noSuggestion")
                    if targets.custom {
                        Button("Remove My Targets", role: .destructive) {
                            focus = nil
                            Task { await useSuggested() }
                        }
                        .frame(minHeight: 44)
                        .disabled(model.isSending)
                        .accessibilityIdentifier("removeTargets")
                    }
                }
            }
        }
        .motion(value: targets)
        .keyboardDoneBar(isShown: focus != nil) { focus = nil }
        // No way back while it is out, so its answer is shown here.
        .navigationBarBackButtonHidden(model.isSending)
    }

    /// The fields change by themselves, so VoiceOver is told.
    private func useSuggested() async {
        await model.useSuggested()
        guard model.problem == nil, let targets = model.targets else { return }
        AccessibilityNotification.Announcement(targets.suggestionText.map { "You now use the suggested targets. \($0)" } ?? "Targets removed").post()
    }

    @ViewBuilder
    private func number(_ nutrient: Nutrient, _ field: WritableKeyPath<FoodTargetsDraft, String>) -> some View {
        LabeledContent(nutrient.name) {
            TextField("grams", text: Binding {
                model.draft?[keyPath: field] ?? ""
            } set: {
                model.draft?[keyPath: field] = $0
            })
            .numberEntry(decimal: false)
            .focused($focus, equals: nutrient)
            .accessibilityLabel("\(nutrient.name) in grams")
            .accessibilityIdentifier("target.\(nutrient.rawValue)")
        }
        // The label too: at the largest text the field is a small part of the row.
        .contentShape(Rectangle())
        .onTapGesture { focus = nutrient }
        FoodFieldError(problem: model.problem, field: nutrient.rawValue)
    }
}
