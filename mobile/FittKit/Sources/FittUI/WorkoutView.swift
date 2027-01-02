import FittCore
import SwiftUI

extension SetEntry {
    /// "100 kg × 8" with a weight, "8 reps" without one.
    func summary(units: UnitsPreference) -> String {
        let repsText = reps.map(String.init) ?? "0"
        guard let weight else { return "\(repsText) reps" }
        return "\(units.shown(kilograms: weight).formatted()) \(units.weightLabel) × \(repsText)"
    }
}

extension ProgressionSuggestion {
    /// "102.5 kg × 8, 3 sets". Nil when the server had no weight to suggest.
    func targetText(units: UnitsPreference) -> String? {
        guard hasTarget else { return nil }
        var text = "\(units.shown(kilograms: suggestedWeight).formatted()) \(units.weightLabel)"
        if let suggestedReps {
            text += " × \(suggestedReps)"
        }
        if let suggestedSets {
            text += ", \(suggestedSets) \(suggestedSets == 1 ? "set" : "sets")"
        }
        return text
    }
}

/// The workout in progress: each exercise with its logged sets and a row to log the next one.
struct WorkoutView: View {
    @Environment(AppModel.self) private var model
    /// What is typed for the next set of each entry, in the unit it was typed in.
    @State private var drafts = TypedSetRows()
    @State private var confirmingDiscard = false
    @State private var addingExercise = false
    /// What is typed in the notes field. Saved when the field loses focus and
    /// again before the workout is finished.
    @State private var notes = ""
    /// The exercise waiting for a yes before it is removed.
    @State private var removing: ExerciseEntry?
    /// The set that was just saved. Its tile is lit for a moment, then settles.
    @State private var justLogged: Int64?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focus: WorkoutField?

    /// Entry ids from the server are positive, so zero cannot clash with one.
    private static let notesField = WorkoutField(entryId: 0, name: "notes")

    var body: some View {
        if let session = model.activeSession {
            let current = session.currentEntryId { target(for: $0)?.sets }
            ThemedList {
                Section {
                    WorkoutProgressCard(session: session, plannedSets: plannedSets(in: session))
                        .bareRow()
                }

                ForEach(session.orderedEntries) { entry in
                    Section {
                        ForEach(entry.orderedSets) { set in
                            LabeledContent("Set \(set.setNumber)") {
                                VStack(alignment: .trailing) {
                                    Text(set.summary(units: model.units))
                                        .monospacedDigit()
                                    if let rpe = set.rpe {
                                        Text("RPE \(rpe.formatted())")
                                            .font(.footnote)
                                    }
                                }
                            }
                            .setTile()
                            .overlay {
                                RoundedRectangle(cornerRadius: Theme.rowRadius, style: .continuous)
                                    .strokeBorder(Theme.accent, lineWidth: 1.5)
                                    .opacity(justLogged == set.id ? 1 : 0)
                            }
                            .scaleEffect(justLogged == set.id && !reduceMotion ? 1.03 : 1)
                            .swipeActions {
                                Button("Delete", role: .destructive) {
                                    Task { await model.deleteSet(set.id, entryId: entry.id) }
                                }
                            }
                        }
                        NextSetRow(
                            entry: entry, drafts: drafts, isCurrent: entry.id == current,
                            justLogged: entry.sets.contains { $0.id == justLogged }, focus: $focus
                        ) { celebrate(entryId: entry.id) }
                    } header: {
                        VStack(alignment: .leading, spacing: Theme.Space.xs) {
                            HStack {
                                Text(entry.exercise.name).sectionLabel()
                                Spacer()
                                Menu {
                                    Button("Remove Exercise", role: .destructive) { remove(entry) }
                                } label: {
                                    Image(systemName: "ellipsis.circle")
                                }
                                .disabled(model.isWorking)
                                .accessibilityLabel("Options for \(entry.exercise.name)")
                                .accessibilityIdentifier("entryMenu.\(entry.id)")
                            }
                            if let last = LastTime.find(exerciseId: entry.exercise.id, in: model.history ?? []) {
                                LastTimeLine(lastTime: last, units: model.units)
                                    .accessibilityIdentifier("lastTime.\(entry.exercise.id)")
                            }
                        }
                    } footer: {
                        VStack(alignment: .leading, spacing: 4) {
                            if let target = target(for: entry) {
                                Text("Plan: \(target.sets) × \(target.reps)")
                            }
                            if let suggestion = model.suggestions[entry.exercise.id] {
                                if let targetText = suggestion.targetText(units: model.units) {
                                    Text("Suggested: \(targetText)")
                                        .accessibilityIdentifier("suggestion.\(entry.exercise.id)")
                                }
                                if let reason = suggestion.shownReason(units: model.units) {
                                    Text(reason)
                                        .accessibilityIdentifier("reason.\(entry.exercise.id)")
                                }
                            }
                        }
                    }
                }

                if session.exerciseEntries.isEmpty {
                    Section {
                        Text("This workout has no exercises.")
                            .foregroundStyle(Theme.textSecondary)
                    }
                }

                Section {
                    Button("Add Exercise") {
                        focus = nil
                        addingExercise = true
                    }
                    .disabled(model.isWorking)
                    .accessibilityIdentifier("addExercise")
                } footer: {
                    // A workout with no plan has no plan to leave alone.
                    Text(session.planId == nil
                         ? "Add the exercises you train as you go."
                         : "Added for this workout only. Your plan stays as it is.")
                }

                LabeledSection("Notes") {
                    TextField("How it went, what to change next time", text: $notes, axis: .vertical)
                        .lineLimit(2...6)
                        .focused($focus, equals: Self.notesField)
                        .accessibilityIdentifier("notes")
                    FieldError(field: "notes")
                }

                ErrorSection()

                Section {
                    Button {
                        focus = nil
                        Task {
                            // Notes that cannot be saved keep the workout open, so
                            // they are not lost with the screen.
                            if await model.saveNotes(notes, asked: true) {
                                await model.finishWorkout()
                            }
                        }
                    } label: {
                        HStack(spacing: Theme.Space.s) {
                            Text("Finish Workout")
                            if model.isWorking {
                                ProgressView().tint(Theme.canvas)
                            }
                        }
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(model.isWorking)
                    .accessibilityIdentifier("finishWorkout")
                    .bareRow()
                } footer: {
                    Text(session.planId == nil
                         ? "Finishing saves it to History. Your plan stays on the same day."
                         : "Finishing moves your plan on to its next day.")
                }

                Section {
                    Button("Discard Workout", role: .destructive) {
                        confirmingDiscard = true
                    }
                    .disabled(model.isWorking)
                    .accessibilityIdentifier("discardWorkout")
                }
            }
            // Sets and exercises slide in and out as the session changes, and a
            // suggestion fades in when it arrives.
            .motion(value: session)
            .motion(value: model.suggestions)
            .motion(Theme.quick, value: justLogged)
            .scrollDismissesKeyboard(.interactively)
            // Rest after a set. Out of the way while the keyboard is up, where
            // the Done bar takes the bottom.
            .safeAreaInset(edge: .bottom) {
                if let timer = model.restTimer, focus == nil {
                    RestBar(timer: timer, addTime: { model.addRestTime() }, skip: { model.skipRest() })
                        .entrance(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .motion(value: model.restTimer == nil)
            .keyboardDoneBar(isShown: focus != nil) { focus = nil }
            // A message about the last attempt is stale once the user edits the notes.
            .onChange(of: notes) { model.clearErrors() }
            .onChange(of: focus) { old, new in
                if old == Self.notesField, new != Self.notesField {
                    Task { _ = await model.saveNotes(notes) }
                }
            }
            // A workout picked up after a relaunch brings its notes with it.
            .task(id: session.id) { notes = session.notes ?? "" }
            .confirmationDialog(
                "Discard this workout?",
                isPresented: $confirmingDiscard,
                titleVisibility: .visible
            ) {
                Button("Discard Workout", role: .destructive) {
                    Task { await model.discardWorkout() }
                }
            } message: {
                Text(session.loggedSetCount == 0
                    ? "Nothing has been logged yet."
                    : session.loggedSetCount == 1
                        ? "The set you logged will be deleted."
                        : "The \(session.loggedSetCount) sets you logged will be deleted.")
            }
            .confirmationDialog(
                "Remove \(removing?.exercise.name ?? "exercise")?",
                isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                titleVisibility: .visible,
                presenting: removing
            ) { entry in
                Button("Remove Exercise", role: .destructive) {
                    Task { await model.removeExercise(entryId: entry.id) }
                }
            } message: { entry in
                Text(entry.sets.isEmpty
                    ? "Nothing has been logged for it yet."
                    : "The \(entry.sets.count) \(entry.sets.count == 1 ? "set" : "sets") you logged for it will be deleted.")
            }
            .sheet(isPresented: $addingExercise) {
                NavigationStack {
                    ExercisePickerView(savesChoice: true) { exercise in
                        addingExercise = false
                        Task { await model.addExercise(exercise) }
                    }
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Cancel") { addingExercise = false }
                                .secondaryAction()
                        }
                    }
                }
            }
            // Runs again when an exercise is added, which happens one by one as a
            // workout starts and again each time the user adds one.
            .task(id: session.exerciseEntries.map(\.id)) { await model.loadSuggestions() }
            // Last time and the fill from history come from the finished
            // workouts. Nothing waits on them.
            .task { await model.loadHistoryForWorkout() }
        }
    }

    /// Marks the newest set of an entry as just logged, and lets go of it a
    /// moment later so the tile settles back.
    private func celebrate(entryId: Int64) {
        guard let newest = model.activeSession?.exerciseEntries
            .first(where: { $0.id == entryId })?.sets.map(\.id).max()
        else { return }
        justLogged = newest
        Task {
            try? await Task.sleep(for: .milliseconds(650))
            if justLogged == newest { justLogged = nil }
        }
    }

    /// The sets the plan asks for across the exercises of this workout. Zero
    /// when none of them is in the plan's day.
    private func plannedSets(in session: WorkoutSession) -> Int {
        session.exerciseEntries.reduce(0) { $0 + (target(for: $1)?.sets ?? 0) }
    }

    /// Always asks first. When an exercise is done the list moves, and a second
    /// tap on Log could land on the menu of the next one.
    private func remove(_ entry: ExerciseEntry) {
        focus = nil
        removing = entry
    }

    /// The sets and reps the plan prescribes for this exercise, when the
    /// session came from the day the server still reports as next.
    private func target(for entry: ExerciseEntry) -> PlanDayExercise? {
        model.planTarget(forExercise: entry.exercise.id)
    }
}

/// The row that logs the next set of one exercise. Until the user edits it, the
/// row shows the prefill, which follows the suggestion and the history as they
/// arrive. It alone reads what is typed, so one exercise redraws for a new weight.
private struct NextSetRow: View {
    @Environment(AppModel.self) private var model
    let entry: ExerciseEntry
    let drafts: TypedSetRows
    let isCurrent: Bool
    let justLogged: Bool
    let focus: FocusState<WorkoutField?>.Binding
    /// Called once the set is saved.
    let onLogged: () -> Void

    var body: some View {
        let draft = Binding(
            // A row typed in another unit is not given back, so after a change
            // of units the row shows its prefill, rebuilt in the new unit.
            get: { drafts.row(entryId: entry.id, units: model.units) ?? prefill },
            set: { drafts.set($0, entryId: entry.id, units: model.units) }
        )
        SetForm(
            draft: draft, entry: entry, units: model.units, isWorking: model.isWorking,
            isCurrent: isCurrent, justLogged: justLogged, focus: focus
        ) {
            // Read at the tap, so the set is the one the button named: the ruler
            // may still be running.
            let tapped = draft.wrappedValue
            Task {
                // The values stay in the row after a save: the next set is
                // usually the same weight and reps.
                if await model.logSet(tapped, entryId: entry.id) { onLogged() }
            }
        }
        // A message about the last attempt is stale once the user edits a set.
        .onChange(of: drafts.typed(entryId: entry.id).draft) { model.clearErrors() }
        ForEach(["weight", "reps", "rpe"], id: \.self) { field in
            FieldError(field: AppModel.setFieldKey(entryId: entry.id, field: field))
        }
    }

    private var prefill: SetDraft {
        SetPrefill.draft(
            exerciseId: entry.exercise.id,
            loggedToday: entry.sets,
            suggestion: model.suggestions[entry.exercise.id],
            history: model.history ?? [],
            units: model.units)
    }
}

/// The top of a workout: how long it has run and how many sets are in.
private struct WorkoutProgressCard: View {
    let session: WorkoutSession
    /// Zero when the plan has no target for this workout.
    let plannedSets: Int

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: Theme.Space.xs) {
                    Text("Sets").sectionLabel()
                    HStack(alignment: .firstTextBaseline, spacing: Theme.Space.xs) {
                        Text("\(session.loggedSetCount)")
                            .heroMetric()
                            .ticking()
                        if plannedSets > 0 {
                            Text("of \(plannedSets)")
                                .font(.title3.weight(.medium))
                                .foregroundStyle(Theme.textSecondary)
                                .ticking()
                        }
                    }
                }
                Spacer()
                VStack(alignment: .trailing, spacing: Theme.Space.xs) {
                    Text("Time").sectionLabel()
                    Text(session.startedAt, style: .timer)
                        .font(.title3.weight(.medium))
                        .metric()
                        .foregroundStyle(Theme.textPrimary)
                }
            }
            if plannedSets > 0 {
                ProgressBar(fraction: Double(session.loggedSetCount) / Double(plannedSets))
            }
        }
        .card()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(plannedSets > 0
            ? "\(session.loggedSetCount) of \(plannedSets) sets logged"
            : "\(session.loggedSetCount) \(session.loggedSetCount == 1 ? "set" : "sets") logged")
        .accessibilityIdentifier("workoutProgress")
    }
}
