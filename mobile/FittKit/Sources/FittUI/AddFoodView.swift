import FittCore
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// The meal and the day an Add Food sheet was opened for.
struct AddFoodTarget: Identifiable, Hashable {
    let meal: Meal
    let date: CalendarDate

    var id: Self { self }
}

/// Adds food to one meal: one tap for what is usual there, or by search. It stays
/// open after a tap, so that a whole meal goes in at once.
struct AddFoodView: View {
    private enum Route: Hashable {
        case quickAdd
        /// With the words that were searched, for its name.
        case createFood(String)
    }

    @Environment(\.dismiss) private var dismiss
    @State private var picker: FoodPicker
    @State private var text = ""
    @State private var path: [Route] = []
    /// A form left unsaved here earlier.
    @State private var kept: MealDraft?

    private let food: FoodModel
    private let target: AddFoodTarget

    init(food: FoodModel, target: AddFoodTarget) {
        self.food = food
        self.target = target
        _picker = State(initialValue: FoodPicker(food: food, meal: target.meal, date: target.date))
    }

    var body: some View {
        NavigationStack(path: $path) {
            ThemedList {
                switch picker.results {
                case .none: offers
                case .searching: searching
                case .found(let foods, let words): found(foods, for: words)
                case .failed(let problem): failed(problem.message) { await picker.search(text) }
                }
            }
            .motion(value: picker.results)
            .motion(value: picker.suggestions)
            .motion(value: kept)
            .canvas()
            .navigationTitle("Add to \(target.meal.name)")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search foods")
            .textInputAutocapitalization(.never)
            #else
            .searchable(text: $text, prompt: "Search foods")
            #endif
            .autocorrectionDisabled()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                        .accessibilityIdentifier("closeAddFood")
                }
            }
            .safeAreaInset(edge: .bottom) {
                ZStack {
                    if let problem = food.taps.problem {
                        MessageBar(text: problem.message, action: "OK", identifier: "closeAddProblem") { food.closeAddProblem() }
                            .entrance(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .motion(value: food.taps.problem)
            }
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .quickAdd: QuickAddView(form: quickAddForm()) { dismiss() }
                case .createFood(let name): OwnFoodView(food: food, named: name, done: show)
                }
            }
            .task(id: text) { await picker.search(text) }
            .task { await picker.loadSuggestions() }
            // Again on the way back from a form, which may have left something.
            .onAppear { kept = food.savedDraft(for: target.meal, on: target.date) }
            #if os(iOS)
            // At the largest text the keyboard leaves no room for the whole message.
            .onChange(of: food.taps.problem) { _, problem in
                if problem != nil {
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                }
            }
            #endif
            // Here and not on the row, since one food can be in several lists.
            .onChange(of: food.taps.lastAdded) { _, added in
                if let added { AccessibilityNotification.Announcement("\(added.name) added to \(added.meal.name.lowercased())").post() }
            }
        }
    }

    /// The form that was left, or an empty one.
    private func quickAddForm() -> MealForm {
        var draft = MealDraft(.quickAdd(.init()), meal: target.meal, date: target.date)
        if let kept, case .quickAdd = kept.content { draft = kept }
        return MealForm(food: food, draft: draft, meal: target.meal, date: target.date)
    }

    /// Searches for a food that was just created, so it is there to be added.
    private func show(_ own: OwnFood) {
        AccessibilityNotification.Announcement("\(own.name) saved").post()
        path = []
        text = own.name
        // The text can be the same as before, and then it starts no search.
        Task { await picker.search(own.name) }
    }

    // MARK: Before anything is typed

    @ViewBuilder
    private var offers: some View {
        if let kept, case .quickAdd(let typed) = kept.content {
            Section {
                Button("Continue") { path = [.quickAdd] }
                    .accessibilityIdentifier("continueDraft")
                Button("Discard", role: .destructive) {
                    food.keepDraft(nil, for: target.meal, on: target.date)
                    self.kept = nil
                }
                .accessibilityIdentifier("discardDraft")
            } header: {
                Text("Not added yet").sectionLabel()
            } footer: {
                Text(["Quick add", typed.name, typed.kcal.isEmpty ? "" : "\(typed.kcal) kcal"].filter { !$0.isEmpty }.joined(separator: ", "))
            }
            Section { createFoodLink(named: "") }
        } else {
            Section {
                quickAddLink
                createFoodLink(named: "")
            }
        }
        if let suggestions = picker.suggestions {
            let lists = [
                ("Usual at \(target.meal.name.lowercased())", "usual", ready(suggestions.usual)),
                ("Recent", "recent", ready(suggestions.recent)), ("Favorites", "favorites", ready(suggestions.favorites)),
            ].filter { !$0.2.isEmpty }
            ForEach(lists, id: \.1) { title, place, foods in
                LabeledSection(title) {
                    ForEach(foods, id: \.item.ref) { item, amount in
                        row(item.ref, item.name, item.detailText, amount, in: place)
                    }
                }
            }
            if lists.contains(where: { $0.2.contains(where: \.item.needsOpenFoodFactsCredit) }) { OpenFoodFactsCredit() }
            if lists.isEmpty {
                Section {
                    Text("Search for a food. What you add shows up here next time.")
                        .foregroundStyle(Theme.textSecondary)
                        .accessibilityIdentifier("noSuggestions")
                }
            }
        } else if let problem = picker.suggestionsProblem {
            failed(problem.message) { await picker.loadSuggestions() }
        } else {
            searching
        }
    }

    private var quickAddLink: some View {
        NavigationLink(value: Route.quickAdd) {
            ActionLabel(title: "Quick Add", icon: "bolt")
        }
        .accessibilityHint("Calories without a food")
        .accessibilityIdentifier("quickAdd")
    }

    private func createFoodLink(named name: String) -> some View {
        NavigationLink(value: Route.createFood(name)) {
            ActionLabel(title: "Create a Food", icon: "square.and.pencil")
        }
        .accessibilityIdentifier("createFood")
    }

    /// A food without an amount has no number to add with one tap, so it is left out.
    private func ready(_ foods: [FoodSuggestion]) -> [(item: FoodSuggestion, amount: FoodQuantity)] {
        foods.compactMap { item in item.amount.map { (item, $0) } }
    }

    private func row(_ ref: String, _ name: String, _ detail: String, _ amount: FoodQuantity, in place: String) -> some View {
        let tap = FoodTap(ref: ref, meal: target.meal, date: target.date)
        return FoodRow(name: name, detail: detail, row: food.taps.rows[tap], identifier: "add.\(place).\(ref)") {
            // Runs on by itself, so closing the sheet does not cancel it.
            Task { await food.tap(tap, name: name, amount: amount) }
        }
    }

    // MARK: Search

    private var searching: some View {
        Section {
            ProgressView()
                .frame(maxWidth: .infinity, minHeight: 44)
                .accessibilityLabel("Loading")
        }
    }

    @ViewBuilder
    private func found(_ foods: [FoodSummary], for words: String) -> some View {
        if foods.isEmpty {
            Section {
                Text("Nothing found for \(words).")
                    .foregroundStyle(Theme.textSecondary)
                    .accessibilityIdentifier("nothingFound")
                createFoodLink(named: words)
                quickAddLink
            }
        }
        ForEach(FoodSummary.Group.allCases, id: \.self) { group in
            let own = foods.filter { $0.group == group }
            if !own.isEmpty {
                LabeledSection(group.rawValue) {
                    ForEach(own) { item in
                        row(item.ref, item.name, item.detailText, item.defaultAmount, in: "search")
                    }
                }
            }
        }
        if !foods.isEmpty {
            Section { createFoodLink(named: words) } footer: { Text("Not here? Type it in from the label.") }
        }
        if foods.contains(where: \.needsOpenFoodFactsCredit) { OpenFoodFactsCredit() }
    }

    private func failed(_ message: String, retry: @escaping () async -> Void) -> some View {
        Section {
            Text(message)
                .foregroundStyle(Theme.textSecondary)
                .accessibilityIdentifier("error")
            Button("Try Again") { Task { await retry() } }
                .accessibilityIdentifier("retry")
        }
    }
}

/// Everything that is wrong with a form, under its button. The fields say it too,
/// but the one that is wrong can be off the screen.
struct FoodFormError: View {
    let problem: FoodProblem?

    var body: some View {
        if let problem {
            Text(problem.lines.joined(separator: "\n"))
                .foregroundStyle(Theme.negative)
                .accessibilityIdentifier("error")
        }
    }
}

/// A way on to a form. In the largest text the words need the room of the icon.
private struct ActionLabel: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let title: String
    let icon: String

    var body: some View {
        ZStack {
            if typeSize.isAccessibilitySize { Text(title) } else { Label(title, systemImage: icon) }
        }
        .foregroundStyle(Theme.textPrimary)
        .frame(minHeight: 44)
    }
}

/// A food with a plus that adds it at once. The plus turns into a check when the
/// server has it.
private struct FoodRow: View {
    let name: String
    let detail: String
    let row: FoodTaps.Row?
    let identifier: String
    let add: () -> Void

    var body: some View {
        HStack(spacing: Theme.Space.m) {
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .foregroundStyle(Theme.textPrimary)
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(Theme.textSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityHidden(true)
            Button(action: add) {
                ZStack {
                    if row == .added {
                        Image(systemName: "checkmark").entrance()
                    } else {
                        Image(systemName: "plus").entrance()
                    }
                }
                .foregroundStyle(Theme.accent)
            }
            .buttonStyle(StepButtonStyle())
            .disabled(row == .sending)
            .motion(Theme.quick, value: row)
            .accessibilityLabel("Add \(name), \(detail)")
            .accessibilityIdentifier(identifier)
        }
    }
}

/// Calories without a food, for a meal nobody has the label of.
private struct QuickAddView: View {
    private enum Field: Hashable { case name, number(Nutrient) }

    @State private var form: MealForm
    @FocusState private var focus: Field?
    private let done: () -> Void

    init(form: @autoclosure () -> MealForm, done: @escaping () -> Void) {
        _form = State(initialValue: form())
        self.done = done
    }

    /// The form holds nothing else on this screen.
    private var typed: Binding<MealDraft.QuickAdd> {
        Binding {
            if case .quickAdd(let typed) = form.draft.content { typed } else { MealDraft.QuickAdd() }
        } set: {
            form.draft.content = .quickAdd($0)
        }
    }

    var body: some View {
        ThemedForm {
            Section {
                number(.kcal, typed.kcal, prompt: "needed")
                number(.proteinG, typed.proteinG, prompt: "grams")
                number(.carbsG, typed.carbsG, prompt: "grams")
                number(.fatG, typed.fatG, prompt: "grams")
            } footer: {
                Text("Leave a number empty when you do not know it. Empty is not counted as zero.")
            }
            .disabled(form.isSending)
            LabeledSection("Name") {
                TextField("Quick add", text: typed.name)
                    .focused($focus, equals: .name)
                    .submitLabel(.done)
                    .onSubmit { focus = nil }
                    .accessibilityLabel("Name")
                    .accessibilityIdentifier("quickAddName")
                FoodFieldError(problem: form.problem, field: "name")
            }
            .disabled(form.isSending)
            Section {
                Button {
                    focus = nil
                    Task { if await form.submit() { done() } }
                } label: {
                    HStack(spacing: Theme.Space.s) {
                        Text("Add to \(form.draft.meal.name)")
                        if form.isSending { ProgressView().tint(Theme.canvas) }
                    }
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(form.isSending)
                .accessibilityIdentifier("submit")
                .bareRow()
            } footer: {
                FoodFormError(problem: form.problem)
            }
        }
        .motion(value: form.problem)
        .keyboardDoneBar(isShown: focus != nil) { focus = nil }
        .canvas()
        .navigationTitle("Quick Add")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        // No way back while it is out, so its answer is shown here.
        .navigationBarBackButtonHidden(form.isSending)
        .interactiveDismissDisabled(form.isSending)
        .onAppear { focus = .number(.kcal) }
        .onChange(of: form.problem) { _, problem in
            if let problem { AccessibilityNotification.Announcement(problem.lines.joined(separator: ". ")).post() }
        }
    }

    @ViewBuilder
    private func number(_ nutrient: Nutrient, _ text: Binding<String>, prompt: String) -> some View {
        LabeledContent(nutrient.name) {
            TextField(prompt, text: text)
                .numberEntry(decimal: true)
                .focused($focus, equals: .number(nutrient))
                .accessibilityLabel(nutrient == .kcal ? "Calories" : "\(nutrient.name) in grams")
                .accessibilityIdentifier("quickAdd.\(nutrient.rawValue)")
        }
        FoodFieldError(problem: form.problem, field: "nutrients.\(nutrient.rawValue)")
    }
}
