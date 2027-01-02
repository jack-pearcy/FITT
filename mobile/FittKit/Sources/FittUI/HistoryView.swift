import FittCore
import SwiftUI

extension WorkoutSession {
    /// "45 min" or "1 hr, 5 min". Nil for a session with no usable length.
    var durationText: String? { duration.map(Self.durationText) }

    static func durationText(_ duration: TimeInterval) -> String {
        Duration.seconds(duration.rounded()).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
    }
}

private extension WorkoutSession {
    /// "3 exercises, 9 sets"
    var contentText: String {
        let exercises = exerciseEntries.count
        return "\(exercises) \(exercises == 1 ? "exercise" : "exercises"), \(loggedSetCount) \(loggedSetCount == 1 ? "set" : "sets")"
    }
}

/// Finished workouts, newest first. Opened from Plans.
struct HistoryView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ZStack {
            if let history = model.history {
                if history.isEmpty {
                    ContentUnavailableView(
                        "No workouts yet",
                        systemImage: "clock.arrow.circlepath",
                        description: Text("A workout shows up here once you finish it.")
                    )
                } else {
                    List {
                        Section {
                            NavigationLink {
                                MuscleVolumeView()
                            } label: {
                                Label("Weekly volume by muscle", systemImage: "chart.bar")
                                    .foregroundStyle(Theme.textPrimary)
                                    .frame(minHeight: 44)
                            }
                            .accessibilityHint("Sets for each muscle group, week by week")
                            .accessibilityIdentifier("muscleVolume")
                            .listRowBackground(Theme.card)
                        }
                        RecordsSection(records: ExerciseStats.records(history, limit: 3), units: model.units)
                        ForEach(history) { session in
                            NavigationLink {
                                SessionDetailView(session: session, planName: planName(for: session))
                            } label: {
                                HStack(spacing: Theme.Space.m) {
                                    VStack(alignment: .leading, spacing: Theme.Space.xs) {
                                        Text(session.startedAt.formatted(date: .abbreviated, time: .shortened))
                                            .font(.headline)
                                            .foregroundStyle(Theme.textPrimary)
                                        Text([planName(for: session), session.contentText]
                                            .compactMap { $0 }
                                            .joined(separator: " · "))
                                            .font(.footnote)
                                            .foregroundStyle(Theme.textSecondary)
                                    }
                                    Spacer(minLength: 0)
                                    if let durationText = session.durationText {
                                        Text(durationText)
                                            .font(.footnote.weight(.medium))
                                            .metric()
                                            .foregroundStyle(Theme.textSecondary)
                                            .padding(.horizontal, Theme.Space.s)
                                            .padding(.vertical, 3)
                                            .background(Theme.well, in: Capsule())
                                    }
                                }
                                .padding(.vertical, Theme.Space.xs)
                            }
                            .accessibilityIdentifier("session.\(session.id)")
                            .listRowBackground(Theme.card)
                        }
                    }
                    .themedScroll()
                    // A finished workout slides in at the top, and a deleted one slides out.
                    .motion(value: history)
                    .refreshable { await load() }
                }
            } else if model.isOffline {
                OfflineView { await load() }
            } else if let message = model.errorMessage {
                LoadFailedView(message: message) { await load() }
            } else {
                SkeletonList()
            }
        }
        .motion(value: model.history == nil)
        .movesMessages()
        .canvas()
        .navigationTitle("History")
        .task { await load() }
        // A message from here must not show under a plan. Only while signed in:
        // the one that says a session ended is for the sign-in screen.
        .onDisappear {
            if case .signedIn = model.phase { model.clearErrors() }
        }
    }

    /// Plans are read too, for their names. A session only stores the plan's id.
    private func load() async {
        await model.loadSessions()
        if model.plans == nil {
            await model.loadPlans()
        }
    }

    /// Nil for a session with no plan, a plan that was deleted, or plans not loaded.
    private func planName(for session: WorkoutSession) -> String? {
        guard let planId = session.planId else { return nil }
        return model.plans?.first { $0.id == planId }?.name
    }
}

/// One finished workout: when it was, and every set of every exercise. A set
/// can be tapped to fix its numbers, and the times and notes can be changed.
private struct SessionDetailView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var confirmingDelete = false
    @State private var editingSet: SetEditTarget?
    @State private var editingTimes = false

    let session: WorkoutSession
    let planName: String?

    /// The session as History holds it now, so an edit shows at once.
    private var current: WorkoutSession {
        model.history?.first { $0.id == session.id } ?? session
    }

    var body: some View {
        let session = current
        ThemedList {
            Section {
                VStack(alignment: .leading, spacing: Theme.Space.m) {
                    VStack(alignment: .leading, spacing: Theme.Space.xs) {
                        Text(planName ?? "Workout").sectionLabel()
                        HStack(alignment: .firstTextBaseline, spacing: Theme.Space.xs) {
                            Text("\(session.loggedSetCount)").heroMetric()
                            Text(session.loggedSetCount == 1 ? "set" : "sets")
                                .font(.title3.weight(.medium))
                                .foregroundStyle(Theme.textSecondary)
                        }
                    }
                    Text([session.startedAt.formatted(date: .abbreviated, time: .shortened), session.durationText]
                        .compactMap { $0 }
                        .joined(separator: " · "))
                        .font(.footnote)
                        .foregroundStyle(Theme.textSecondary)
                }
                .card()
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("sessionSummary")
                .bareRow()
            }

            if let notes = session.notes {
                LabeledSection("Notes") {
                    Text(notes)
                        .accessibilityIdentifier("sessionNotes")
                }
            }

            ForEach(session.orderedEntries) { entry in
                LabeledSection(entry.exercise.name) {
                    NavigationLink {
                        ExerciseStatsView(exercise: entry.exercise)
                    } label: {
                        Label("Records and progress", systemImage: "chart.line.uptrend.xyaxis")
                    }
                    .accessibilityLabel("\(entry.exercise.name), records and progress")
                    .accessibilityIdentifier("exerciseStats.\(entry.exercise.id)")
                    if entry.sets.isEmpty {
                        Text("No sets logged")
                            .foregroundStyle(Theme.textSecondary)
                    }
                    ForEach(entry.orderedSets) { set in
                        Button {
                            model.clearErrors()
                            editingSet = SetEditTarget(loggedSet: set, entryId: entry.id, sessionId: session.id, exerciseName: entry.exercise.name)
                        } label: {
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
                            .foregroundStyle(Theme.textPrimary)
                        }
                        .disabled(model.isWorking)
                        .accessibilityHint("Edit this set")
                        .accessibilityIdentifier("set.\(set.id)")
                        .setTile()
                    }
                }
            }

            Section {
                Button("Edit Times and Notes") {
                    model.clearErrors()
                    editingTimes = true
                }
                .disabled(model.isWorking)
                .accessibilityIdentifier("editWorkout")
            } footer: {
                Text("Tap a set to fix its numbers.")
            }

            Section {
                Button("Delete Workout", role: .destructive) { confirmingDelete = true }
                    .disabled(model.isWorking)
                    .accessibilityIdentifier("deleteWorkout")
            } footer: {
                if let message = model.errorMessage, editingSet == nil, !editingTimes {
                    Text(message)
                        .foregroundStyle(Theme.negative)
                        .accessibilityIdentifier("error")
                }
            }
        }
        .canvas()
        .navigationTitle(session.startedAt.formatted(date: .abbreviated, time: .omitted))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .confirmationDialog("Delete this workout?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete Workout", role: .destructive) {
                Task {
                    if await model.deleteFromHistory(session.id) {
                        dismiss()
                    }
                }
            }
        } message: {
            Text("Its sets are deleted with it. If it counted toward your plan, the plan goes back a day.")
        }
        .sheet(item: $editingSet, onDismiss: { model.clearErrors() }) { target in
            SetEditSheet(target: target, units: model.units)
        }
        .sheet(isPresented: $editingTimes, onDismiss: { model.clearErrors() }) {
            SessionEditSheet(session: session)
        }
        .onAppear { model.clearErrors() }
    }
}

/// The set a sheet edits, and where it sits.
private struct SetEditTarget: Identifiable {
    let loggedSet: SetEntry
    let entryId: Int64
    let sessionId: Int64
    let exerciseName: String

    var id: Int64 { loggedSet.id }
}

/// New numbers for one logged set. The weight is in the user's unit.
private struct SetEditSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var draft: SetDraft
    @FocusState private var focus: Field?

    let target: SetEditTarget

    private enum Field { case weight, reps, rpe }

    init(target: SetEditTarget, units: UnitsPreference) {
        self.target = target
        _draft = State(initialValue: SetDraft(editing: target.loggedSet, units: units))
    }

    var body: some View {
        NavigationStack {
            ThemedForm {
                Section {
                    LabeledContent("Weight (\(model.units.weightLabel))") {
                        TextField(model.units.weightLabel, text: $draft.weight)
                            .numberEntry(decimal: true)
                            .focused($focus, equals: .weight)
                            .accessibilityIdentifier("editWeight")
                    }
                    FieldError(field: "weight")
                    LabeledContent("Reps") {
                        TextField("reps", text: $draft.reps)
                            .numberEntry(decimal: false)
                            .focused($focus, equals: .reps)
                            .accessibilityIdentifier("editReps")
                    }
                    FieldError(field: "reps")
                    LabeledContent("RPE") {
                        TextField("none", text: $draft.rpe)
                            .numberEntry(decimal: true)
                            .focused($focus, equals: .rpe)
                            .accessibilityIdentifier("editRpe")
                    }
                    FieldError(field: "rpe")
                } header: {
                    Text("\(target.exerciseName), set \(target.loggedSet.setNumber)").sectionLabel()
                } footer: {
                    Text("Leave the weight empty for a bodyweight set, and RPE empty for none.")
                }
                ErrorSection()
                SubmitSection(title: "Save Set") {
                    focus = nil
                    Task {
                        if await model.editSet(draft, setId: target.loggedSet.id, entryId: target.entryId, sessionId: target.sessionId) {
                            dismiss()
                        }
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .keyboardDoneBar(isShown: focus != nil) { focus = nil }
            .canvas()
            .navigationTitle("Edit Set")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            // A message about the last attempt is stale once the user edits the form.
            .onChange(of: draft) { model.clearErrors() }
        }
    }
}

/// A finished workout's start, finish and notes.
private struct SessionEditSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var startedAt: Date
    @State private var finishedAt: Date
    @State private var notes: String

    let sessionId: Int64

    init(session: WorkoutSession) {
        sessionId = session.id
        _startedAt = State(initialValue: session.startedAt)
        _finishedAt = State(initialValue: session.finishedAt ?? session.startedAt)
        _notes = State(initialValue: session.notes ?? "")
    }

    var body: some View {
        NavigationStack {
            ThemedForm {
                Section {
                    DatePicker("Started", selection: $startedAt, in: ...Date.now)
                        .accessibilityIdentifier("editStartedAt")
                    FieldError(field: "startedAt")
                    DatePicker("Finished", selection: $finishedAt, in: ...Date.now)
                        .accessibilityIdentifier("editFinishedAt")
                    FieldError(field: "finishedAt")
                } footer: {
                    Text("The finish must be after the start.")
                }
                LabeledSection("Notes") {
                    TextField("How it went, what to change next time", text: $notes, axis: .vertical)
                        .lineLimit(3...8)
                        .accessibilityIdentifier("editNotes")
                    FieldError(field: "notes")
                }
                ErrorSection()
                SubmitSection(title: "Save Changes") {
                    Task {
                        if await model.editSession(sessionId, startedAt: startedAt, finishedAt: finishedAt, notes: notes) {
                            dismiss()
                        }
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .canvas()
            .navigationTitle("Edit Workout")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .onChange(of: startedAt) { model.clearErrors() }
            .onChange(of: finishedAt) { model.clearErrors() }
            .onChange(of: notes) { model.clearErrors() }
        }
    }
}
