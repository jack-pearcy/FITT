import FittCore
import SwiftUI

/// A food as it stands on the label, for what the search does not know. It is the
/// user's own, and shows up in their search from then on.
struct OwnFoodView: View {
    private enum Field: Hashable { case name, brand, serving, weight, number(Nutrient) }

    private static let main: [Nutrient] = [.kcal, .proteinG, .carbsG, .fatG]
    private static let more: [Nutrient] = [.fiberG, .sugarG, .saturatedFatG, .sodiumMg]

    @State private var form: OwnFoodForm
    @State private var showsMore: Bool
    @FocusState private var focus: Field?
    private let food: FoodModel
    private let name: String
    private let done: (OwnFood) -> Void

    /// `name` is what was searched for.
    init(food: FoodModel, named name: String, done: @escaping (OwnFood) -> Void) {
        let form = OwnFoodForm(food: food, named: name)
        _form = State(initialValue: form)
        _showsMore = State(initialValue: Self.more.contains { !form.draft[$0].isEmpty })
        self.food = food
        self.name = name
        self.done = done
    }

    var body: some View {
        ThemedForm {
            if form.wasKept {
                Section {
                    Button("Start Over", role: .destructive) {
                        form.discard()
                        form = OwnFoodForm(food: food, named: name)
                    }
                    .accessibilityIdentifier("startOver")
                } footer: {
                    Text(form.mayBeStored
                        ? "No answer came when this food was saved, so it may be there already. Saving again changes that food. Start Over makes a new one."
                        : "This food was typed in earlier and not saved yet.")
                }
                .disabled(form.isSending)
            }
            Section {
                text("Name", prompt: "needed", $form.draft.name, .name, field: "name")
                text("Brand", prompt: "optional", $form.draft.brand, .brand, field: "brand")
            }
            .disabled(form.isSending)
            LabeledSection("One serving") {
                text("Serving", prompt: "2 slices", $form.draft.servingLabel, .serving, field: "servingLabel")
                number("Weight", prompt: "optional", $form.draft.servingAmount, .weight, field: "servingAmount")
                Picker("Weight in", selection: $form.draft.servingUnit) {
                    Text("Grams").tag(FoodUnit.g)
                    Text("Milliliters").tag(FoodUnit.ml)
                }
                .accessibilityIdentifier("servingUnit")
            }
            .disabled(form.isSending)
            Section {
                ForEach(Self.main, id: \.self) { nutrient($0) }
                DisclosureGroup("More from the label", isExpanded: $showsMore) {
                    ForEach(Self.more, id: \.self) { nutrient($0) }
                }
                .accessibilityIdentifier("moreNutrients")
            } header: {
                Text("In one serving").sectionLabel()
            } footer: {
                Text("Leave a number empty when the label does not say. Empty is not counted as zero.")
            }
            .disabled(form.isSending)
            Section {
                Button {
                    focus = nil
                    Task {
                        if let stored = await form.submit() { return done(stored) }
                        // A message on a closed row would not be seen.
                        if Self.more.contains(where: { form.problem?.fields["nutrients.\($0.rawValue)"] != nil }) { showsMore = true }
                    }
                } label: {
                    HStack(spacing: Theme.Space.s) {
                        Text("Save Food")
                        if form.isSending { ProgressView().tint(Theme.canvas) }
                    }
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(form.isSending)
                .accessibilityIdentifier("submit")
                .bareRow()
            } footer: {
                VStack(alignment: .leading, spacing: Theme.Space.xs) {
                    FoodFormError(problem: form.problem)
                    if form.problem != nil, form.mayBeStored {
                        Text("It may be saved already. Save again: it is not made twice.")
                            .accessibilityIdentifier("mayBeStored")
                    }
                }
            }
        }
        .motion(value: form.problem)
        .keyboardDoneBar(isShown: focus != nil) { focus = nil }
        .canvas()
        .navigationTitle("Create a Food")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        // No way back while it is out, so its answer is shown here.
        .navigationBarBackButtonHidden(form.isSending)
        .interactiveDismissDisabled(form.isSending)
        .onChange(of: form.problem) { _, problem in
            if let problem { AccessibilityNotification.Announcement(problem.lines.joined(separator: ". ")).post() }
        }
    }

    @ViewBuilder
    private func text(_ title: String, prompt: String, _ value: Binding<String>, _ focused: Field, field: String) -> some View {
        LabeledContent(title) {
            TextField(prompt, text: value)
                .multilineTextAlignment(.trailing)
                .focused($focus, equals: focused)
                .submitLabel(.done)
                .onSubmit { focus = nil }
                .accessibilityLabel(title)
                .accessibilityIdentifier("ownFood.\(field)")
        }
        // The label too: at the largest text the field is a small part of the row.
        .contentShape(Rectangle())
        .onTapGesture { focus = focused }
        FoodFieldError(problem: form.problem, field: field)
    }

    @ViewBuilder
    private func number(_ title: String, prompt: String, _ value: Binding<String>, _ focused: Field, field: String) -> some View {
        LabeledContent(title) {
            TextField(prompt, text: value)
                .numberEntry(decimal: true)
                .focused($focus, equals: focused)
                .accessibilityLabel(title)
                .accessibilityIdentifier("ownFood.\(field)")
        }
        // The label too: at the largest text the field is a small part of the row.
        .contentShape(Rectangle())
        .onTapGesture { focus = focused }
        FoodFieldError(problem: form.problem, field: field)
    }

    private func nutrient(_ nutrient: Nutrient) -> some View {
        number(
            nutrient.name, prompt: nutrient == .kcal ? "needed" : nutrient == .sodiumMg ? "milligrams" : "grams",
            $form.draft[nutrient], .number(nutrient), field: "nutrients.\(nutrient.rawValue)")
    }
}

/// What the server or the form has against one field of a food form.
struct FoodFieldError: View {
    let problem: FoodProblem?
    let field: String

    var body: some View {
        if let message = problem?.fields[field] {
            Text(message)
                .font(.footnote)
                .foregroundStyle(Theme.negative)
                .accessibilityIdentifier("error.\(field)")
        }
    }
}
