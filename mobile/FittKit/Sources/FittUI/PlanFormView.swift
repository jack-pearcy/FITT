import FittCore
import SwiftUI

/// The form for a plan, shown as a sheet: empty for a new plan, or filled in
/// with a saved plan that is being changed.
///
/// Building a plan takes a while, so changes are kept on the device as they are
/// made. A swipe cannot close the sheet while it holds changes, Cancel asks
/// first, and a form left unsaved (for example when iOS closes the app in the
/// background) opens again with those changes.
struct PlanFormView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    /// The id of the plan being changed. Nil for a new plan.
    private let editingPlanId: Int64?
    @State private var draft: PlanDraft
    /// The form as it opened. The draft has changes once it differs from this.
    @State private var original: PlanDraft
    /// True when the form opened with changes kept from an earlier visit.
    @State private var restored = false
    @State private var checkedForKeptDraft = false
    @State private var confirmingDiscard = false

    init(editing plan: WorkoutPlan? = nil) {
        editingPlanId = plan?.id
        let start = plan.map(PlanDraft.init(plan:)) ?? PlanDraft()
        _draft = State(initialValue: start)
        _original = State(initialValue: start)
    }

    private var hasChanges: Bool { draft != original }
    /// The day an exercise is being picked for, while the picker is open.
    @State private var pickingForDay: UUID?
    @FocusState private var focus: Field?

    private enum Field: Hashable {
        case name
        case label(UUID)
    }

    private var splitType: Binding<SplitType> {
        Binding(get: { draft.splitType }, set: { draft.setSplitType($0) })
    }

    var body: some View {
        NavigationStack {
            ThemedForm {
                if restored {
                    Section {
                        Label("Your unsaved changes are back.", systemImage: "clock.arrow.circlepath")
                            .font(.subheadline)
                        Button("Start Over", role: .destructive) { startOver() }
                            .accessibilityIdentifier("startOverPlan")
                    }
                }

                Section {
                    TextField("Name", text: $draft.name)
                        .focused($focus, equals: .name)
                        .submitLabel(.done)
                        .accessibilityIdentifier("planName")
                    FieldError(field: "name")

                    Picker("Split", selection: splitType) {
                        ForEach(SplitType.allCases, id: \.self) { split in
                            Text(split.label).tag(split)
                        }
                    }
                    .accessibilityIdentifier("split")
                    .quietValue()

                    Stepper("Days a week: \(draft.daysPerWeek)", value: $draft.daysPerWeek.stepped(model.haptics), in: PlanDraft.daysPerWeek)
                        .accessibilityIdentifier("daysPerWeek")
                }

                ForEach($draft.days) { $day in
                    let index = draft.days.firstIndex { $0.id == day.id } ?? 0
                    Section {
                        TextField("Day name", text: $day.label)
                            .focused($focus, equals: .label(day.id))
                            .submitLabel(.done)
                            .accessibilityIdentifier("dayLabel.\(index)")
                        FieldError(field: "days[\(index)].dayLabel")

                        ForEach($day.slots) { $slot in
                            SlotRow(slot: $slot)
                        }
                        .onDelete { day.slots.remove(atOffsets: $0) }
                        .onMove { draft.moveSlots(inDay: day.id, from: $0, to: $1) }
                        FieldError(field: "days[\(index)].exercises")

                        Button("Add Exercise") {
                            focus = nil
                            pickingForDay = day.id
                        }
                        .disabled(day.slots.count >= PlanDraft.maxExercisesPerDay)
                        .accessibilityIdentifier("addExercise.\(index)")

                        if draft.canRemoveDay {
                            Button("Remove Day", role: .destructive) {
                                draft.removeDay(day.id)
                            }
                            .accessibilityIdentifier("removeDay.\(index)")
                        }
                    } header: {
                        HStack {
                            Text("Day \(index + 1)").sectionLabel()
                            Spacer()
                            // A section cannot be dragged, so a day moves one place at a time.
                            Button("Move Day Earlier", systemImage: "chevron.up") {
                                withAnimation(Theme.spring) { draft.moveDay(day.id, by: -1) }
                            }
                            .disabled(!draft.canMoveDay(day.id, by: -1))
                            .accessibilityIdentifier("moveDayEarlier.\(index)")
                            Button("Move Day Later", systemImage: "chevron.down") {
                                withAnimation(Theme.spring) { draft.moveDay(day.id, by: 1) }
                            }
                            .disabled(!draft.canMoveDay(day.id, by: 1))
                            .accessibilityIdentifier("moveDayLater.\(index)")
                        }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                    }
                }

                Section {
                    Button("Add Day") { draft.addDay() }
                        .disabled(!draft.canAddDay)
                        .accessibilityIdentifier("addDay")
                    FieldError(field: "days")
                }

                ErrorSection()
            }
            .scrollDismissesKeyboard(.interactively)
            .canvas()
            .navigationTitle(editingPlanId == nil ? "New Plan" : "Edit Plan")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { cancel() }
                        .secondaryAction()
                        .accessibilityIdentifier("cancelPlan")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(model.isWorking)
                        .accessibilityIdentifier("savePlan")
                }
            }
            .navigationDestination(item: $pickingForDay) { dayId in
                ExercisePickerView { exercise in
                    draft.add(exercise, toDay: dayId)
                    pickingForDay = nil
                }
            }
            // A message about the last attempt is stale once the user edits the form.
            .onChange(of: draft) {
                model.clearErrors()
                keepOrDropDraft()
            }
            .confirmationDialog("Discard your changes?", isPresented: $confirmingDiscard, titleVisibility: .visible) {
                Button("Discard Changes", role: .destructive) {
                    model.discardPlanDraft(editing: editingPlanId)
                    dismiss()
                }
                .accessibilityIdentifier("discardPlanChanges")
                Button("Keep Editing", role: .cancel) {}
            }
        }
        .onAppear {
            model.clearErrors()
            restoreKeptDraft()
        }
        .interactiveDismissDisabled(model.isWorking || hasChanges)
    }

    /// Opens the form with the changes left unsaved last time, once per opening.
    /// The exercise picker brings this view back on screen, so it must not run again.
    private func restoreKeptDraft() {
        guard !checkedForKeptDraft else { return }
        checkedForKeptDraft = true
        if let kept = model.savedPlanDraft(editing: editingPlanId), kept != original {
            draft = kept
            restored = true
        }
    }

    private func keepOrDropDraft() {
        if hasChanges {
            model.keepPlanDraft(draft, editing: editingPlanId)
        } else {
            model.discardPlanDraft(editing: editingPlanId)
        }
    }

    private func startOver() {
        restored = false
        draft = original
    }

    private func cancel() {
        if hasChanges {
            confirmingDiscard = true
        } else {
            dismiss()
        }
    }

    private func save() {
        focus = nil
        Task {
            let saved = if let editingPlanId {
                await model.updatePlan(editingPlanId, with: draft)
            } else {
                await model.createPlan(draft)
            }
            if saved {
                dismiss()
            }
        }
    }
}

/// One exercise in a day, with its sets and reps.
private struct SlotRow: View {
    @Environment(AppModel.self) private var model
    @Binding var slot: PlanDraft.Slot

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(slot.exercise.name)
            Stepper("Sets: \(slot.sets)", value: $slot.sets.stepped(model.haptics), in: PlanDraft.sets)
                .font(.subheadline)
            Stepper("Reps: \(slot.reps)", value: $slot.reps.stepped(model.haptics), in: PlanDraft.reps)
                .font(.subheadline)
        }
    }
}

/// The exercise library, searchable and grouped by muscle group. Used by the
/// plan form and by the workout screen.
struct ExercisePickerView: View {
    @Environment(AppModel.self) private var model
    @State private var query = ""
    @State private var creating = false
    /// True when `choose` saves the exercise to the server at once.
    var savesChoice = false
    let choose: (Exercise) -> Void

    var body: some View {
        Group {
            if let exercises = model.exercises {
                let groups = ExerciseCatalog.groups(exercises, matching: query)
                if groups.isEmpty {
                    ContentUnavailableView.search(text: query)
                } else {
                    ThemedList {
                        ForEach(groups) { group in
                            LabeledSection(group.muscleGroup.label) {
                                ForEach(group.exercises) { exercise in
                                    Button(exercise.name) { choose(exercise) }
                                        .foregroundStyle(Theme.textPrimary)
                                        .accessibilityIdentifier("exercise.\(exercise.id)")
                                }
                            }
                        }
                    }
                }
            } else if let message = model.errorMessage {
                ContentUnavailableView {
                    Label("Could not load", systemImage: "wifi.exclamationmark")
                } description: {
                    Text(message)
                } actions: {
                    Button("Try Again") {
                        Task { await model.loadExercises() }
                    }
                }
            } else {
                ProgressView()
            }
        }
        .canvas()
        .navigationTitle("Add Exercise")
        .searchable(text: $query, prompt: "Search exercises")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("New") { creating = true }
                    // Until the library has loaded, an error on this screen means the
                    // load failed, so the form is kept away from that state.
                    .disabled(model.exercises == nil)
                    .accessibilityIdentifier("newExercise")
            }
        }
        .sheet(isPresented: $creating) {
            // A new exercise is made to be used, so it is chosen straight away.
            NewExerciseView(quiet: savesChoice) { exercise in choose(exercise) }
        }
        .task {
            if model.exercises == nil {
                await model.loadExercises()
            }
        }
    }
}
