import Combine
import FittCore
import SwiftUI
#if os(iOS)
import UIKit
#endif

/// The screens for a user who has finished onboarding.
struct HomeView: View {
    private enum Tab { case today, plans, food, weight, account }

    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @State private var tab = Tab.today

    var body: some View {
        TabView(selection: $tab) {
            TodayView(openFood: openFood)
                .tag(Tab.today)
                .tabItem { Label("Today", systemImage: "figure.strengthtraining.traditional") }
            PlansView()
                .tag(Tab.plans)
                .tabItem { Label("Plans", systemImage: "list.bullet.clipboard") }
            FoodView()
                .tag(Tab.food)
                .tabItem { Label("Food", systemImage: "fork.knife") }
            WeightView()
                .tag(Tab.weight)
                .tabItem { Label("Weight", systemImage: "scalemass") }
            AccountView()
                .tag(Tab.account)
                .tabItem { Label("Account", systemImage: "person.crop.circle") }
        }
        // Here and not on the Food tab, because Today shows the day's food too.
        // The app can have been left open over midnight, or on the way to this screen.
        .onAppear { model.food.refreshToday() }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: DispatchQueue.main)) { _ in
            model.food.refreshToday()
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active: model.food.refreshToday()
            case .background: finishDelete()
            default: break
            }
        }
    }

    /// Sends a delete that still waits for Undo, and asks iOS for the time it takes.
    private func finishDelete() {
        model.food.sendDelete()
        #if os(iOS)
        guard let sending = model.food.sending else { return }
        let time = BackgroundTime()
        time.begin()
        Task {
            await sending.value
            time.end()
        }
        #endif
    }

    private func openFood() {
        model.food.showToday(felt: false)
        tab = .food
    }
}

#if os(iOS)
/// A little more time to run once the user has left the app.
@MainActor
private final class BackgroundTime {
    private var id = UIBackgroundTaskIdentifier.invalid

    func begin() {
        // iOS closes an app that keeps its task past this point.
        id = UIApplication.shared.beginBackgroundTask(withName: "Delete food") { [weak self] in self?.end() }
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
#endif

/// One prescribed exercise: its name, muscle group, and sets by reps.
private struct ExerciseRow: View {
    let item: PlanDayExercise

    var body: some View {
        LabeledContent {
            Text("\(item.sets) × \(item.reps)")
                .monospacedDigit()
        } label: {
            Text(item.exercise.name)
            Text(item.exercise.muscleGroup.label)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(item.exercise.name), \(item.sets) sets of \(item.reps)")
    }
}

/// Marks the plan the user is training on.
private struct ActiveBadge: View {
    var body: some View {
        Text("Active")
            .font(.caption.weight(.semibold))
            .foregroundStyle(Theme.canvas)
            .padding(.horizontal, Theme.Space.s)
            .padding(.vertical, 3)
            .background(Theme.accent, in: Capsule())
    }
}

/// What to train next, as one card: the day, the plan it belongs to, and how far
/// through the rotation it is.
private struct NextLiftCard: View {
    let next: NextLift
    let day: WorkoutPlanDay
    /// One-based position of `day` in the rotation: the rotation's own, or the picked day's.
    let dayNumber: Int
    /// True when the user picked this day in place of the rotation's.
    var picked = false

    private var setCount: Int { day.exercises.reduce(0) { $0 + $1.sets } }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            VStack(alignment: .leading, spacing: Theme.Space.xs) {
                HStack {
                    Text(picked ? "Your pick" : "Next up").sectionLabel()
                    Spacer()
                    if next.deload {
                        Text("Deload")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Theme.accent)
                            .padding(.horizontal, Theme.Space.s)
                            .padding(.vertical, 3)
                            .background(Theme.sunken, in: Capsule())
                    }
                }
                Text(day.dayLabel)
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text(next.planName ?? "")
                    .font(.subheadline)
                    .foregroundStyle(Theme.textSecondary)
            }

            VStack(alignment: .leading, spacing: Theme.Space.s) {
                ProgressBar(fraction: next.daysInRotation > 0
                    ? Double(dayNumber) / Double(next.daysInRotation)
                    : 0)
                HStack {
                    Text("Day \(dayNumber) of \(next.daysInRotation)").ticking()
                    Spacer()
                    Text("Week \(next.weekInCycle)").ticking()
                }
                .font(.footnote.weight(.medium))
                .foregroundStyle(Theme.textSecondary)
            }

            Text("\(day.exercises.count) \(day.exercises.count == 1 ? "exercise" : "exercises") · \(setCount) \(setCount == 1 ? "set" : "sets")")
                .font(.footnote)
                .foregroundStyle(Theme.textSecondary)
        }
        .card()
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(picked ? "Your pick" : "Next up"): \(day.dayLabel), \(next.planName ?? ""). Day \(dayNumber) of \(next.daysInRotation), week \(next.weekInCycle)\(next.deload ? ", deload" : "")")
        .accessibilityIdentifier("nextLift")
    }
}

/// A full-screen message with a retry, for a screen that could not load at all.
struct LoadFailedView: View {
    let message: String
    let retry: () async -> Void

    var body: some View {
        ContentUnavailableView {
            Label("Could not load", systemImage: "wifi.exclamationmark")
        } description: {
            Text(message)
        } actions: {
            Button("Try Again") {
                Task { await retry() }
            }
            .accessibilityIdentifier("retry")
        }
    }
}

/// Where Today can lead. Pushed by value, so the screen stays up when Today
/// redraws under it, as when a workout starts or a reload fails.
private enum TodayRoute: Hashable {
    case coach
}

/// The workout in progress when there is one, otherwise what to train next.
struct TodayView: View {
    @Environment(AppModel.self) private var model
    let openFood: () -> Void
    /// False until the first check for an unfinished session has come back, so
    /// the Start button is not offered over a workout that is already running.
    @State private var checkedForSession = false
    /// A day the user picked, from 0 in the plan's day order. Nil follows the rotation.
    @State private var pickedDay: Int?

    var body: some View {
        NavigationStack {
            ZStack {
                if model.activeSession != nil {
                    WorkoutView()
                        .entrance(.opacity.combined(with: .offset(y: 24)))
                } else if let summary = model.summary {
                    SummaryView(summary: summary, units: model.units, landed: model.recordLanded, done: model.closeSummary)
                        .entrance(.opacity)
                } else if let next = model.nextLift, checkedForSession {
                    content(next)
                        .entrance(.opacity)
                } else if let message = model.errorMessage {
                    LoadFailedView(message: message) { await load() }
                } else {
                    SkeletonList()
                }
            }
            .canvas()
            // The workout rises into place when it starts, and Today fades back
            // when it ends.
            .motion(value: model.activeSession?.id)
            .motion(value: model.summary?.id)
            // A finished workout moves the rotation on, so an earlier pick is spent.
            // Here and not on the list, which is not there while the summary is.
            .onChange(of: model.nextLift) { pickedDay = nil }
            .motion(value: checkedForSession && model.nextLift != nil)
            // The day picker arrives last and opens its space.
            .motion(value: model.activePlanDays.count)
            .movesMessages()
            .navigationTitle(model.activeSession != nil ? "Workout" : model.summary != nil ? "Workout Done" : "Today")
            .navigationDestination(for: TodayRoute.self) { route in
                switch route {
                case .coach: CoachView()
                }
            }
        }
        .task { await load() }
        // Apart from the workout's own reads, which do not wait for it, and read
        // again on the new day after midnight.
        .task(id: model.food.today) { await model.food.loadToday() }
    }

    private func load() async {
        // A read cancelled with the tab leaves no error and no answer, so the
        // answer itself is asked for, not the lack of an error.
        checkedForSession = await model.loadActiveSession()
        await model.loadNextLift()
        await model.loadPlansForPicker()
    }

    /// Starts a workout with no plan, for a session the plan does not cover.
    private var emptyStartButton: some View {
        Button("Start Empty Workout") {
            Task { await model.startEmptyWorkout() }
        }
        .secondaryAction()
        .disabled(model.isWorking)
        .accessibilityHint("Starts a workout with no exercises. Add them as you go.")
        .accessibilityIdentifier("startEmptyWorkout")
    }

    /// The way to the coach from the states of Today that have no list.
    private var coachLink: some View {
        NavigationLink("Coach", value: TodayRoute.coach)
            .secondaryAction()
            .accessibilityIdentifier("coach")
    }

    /// The day the Start button trains: the picked day, else the rotation's.
    private func shownDay(_ next: NextLift, rotationDay: WorkoutPlanDay) -> (day: WorkoutPlanDay, number: Int) {
        let days = model.activePlanDays
        if let pickedDay, days.indices.contains(pickedDay) {
            return (days[pickedDay], pickedDay + 1)
        }
        return (rotationDay, next.dayNumber)
    }

    @ViewBuilder
    private func content(_ next: NextLift) -> some View {
        if !next.hasActivePlan {
            ContentUnavailableView {
                Label("No active plan", systemImage: "list.bullet.clipboard")
            } description: {
                Text("Choose a plan in the Plans tab to see what to train, or start an empty workout.")
            } actions: {
                emptyStartButton
                coachLink
            }
        } else if let rotationDay = next.day {
            let shown = shownDay(next, rotationDay: rotationDay)
            let day = shown.day
            ThemedList {
                Section {
                    NextLiftCard(next: next, day: day, dayNumber: shown.number, picked: pickedDay != nil)
                        .bareRow()
                } footer: {
                    if next.alreadyTrainedToday {
                        Text("You have already trained today. This is the next session.")
                            .accessibilityIdentifier("trainedToday")
                    }
                }

                // It opens its space once it has loaded. Without it, nothing is missed here.
                if let food = model.food.todaysDay {
                    Section {
                        FoodTodayCard(day: food, open: openFood)
                            .bareRow()
                    }
                    .closeToNext()
                }

                Section {
                    NavigationLink(value: TodayRoute.coach) {
                        VStack(alignment: .leading, spacing: Theme.Space.xs) {
                            Text("Coach")
                            Text("An AI review of your recent training")
                                .font(.footnote)
                                .foregroundStyle(Theme.textSecondary)
                        }
                    }
                    .accessibilityIdentifier("coach")
                }

                LabeledSection("Exercises") {
                    if day.exercises.isEmpty {
                        Text("This day has no exercises yet.")
                            .foregroundStyle(Theme.textSecondary)
                    }
                    ForEach(day.orderedExercises) { item in
                        ExerciseRow(item: item)
                    }
                }

                if model.activePlanDays.count > 1 {
                    Section {
                        Picker("Day to train", selection: $pickedDay) {
                            Text("Next in rotation").tag(nil as Int?)
                            ForEach(Array(model.activePlanDays.enumerated()), id: \.element.id) { index, planDay in
                                Text(planDay.dayLabel).tag(Optional(index))
                            }
                        }
                        .pickerStyle(.menu)
                        .quietValue()
                        .disabled(model.isWorking)
                        .accessibilityIdentifier("dayPicker")
                        FieldError(field: "planDayIndex")
                    } footer: {
                        Text("Train another day of the plan today. The rotation moves on from the day you train.")
                    }
                }

                Section {
                    Button {
                        Task { await model.startWorkout(dayIndex: pickedDay) }
                    } label: {
                        HStack(spacing: Theme.Space.s) {
                            Text("Start Workout")
                            if model.isWorking {
                                ProgressView().tint(Theme.canvas)
                            }
                        }
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(model.isWorking || day.exercises.isEmpty)
                    .accessibilityIdentifier("startWorkout")
                    .bareRow()
                    emptyStartButton
                        .frame(maxWidth: .infinity)
                        .bareRow(shadow: false)
                } footer: {
                    if let message = model.errorMessage {
                        Text(message)
                            .foregroundStyle(Theme.negative)
                            .accessibilityIdentifier("error")
                    }
                }
            }
            // The next day slides its numbers over when a workout is finished.
            .motion(value: next)
            .motion(value: pickedDay)
            .motion(value: model.food.todaysDay)
            .refreshable {
                await load()
                await model.food.loadToday()
            }
        } else {
            ContentUnavailableView {
                Label("Nothing to train", systemImage: "calendar.badge.exclamationmark")
            } description: {
                Text("\(next.planName ?? "The active plan") has no days yet.")
            } actions: {
                coachLink
            }
        }
    }
}

/// Where Plans can lead besides a plan, which is pushed by its id.
private enum PlansRoute: Hashable {
    case history
}

private struct PlanRow: View {
    let plan: WorkoutPlan

    var body: some View {
        NavigationLink(value: plan.id) {
            HStack(spacing: Theme.Space.m) {
                VStack(alignment: .leading, spacing: Theme.Space.xs) {
                    Text(plan.name)
                        .font(.headline)
                        .foregroundStyle(Theme.textPrimary)
                    Text("\(plan.splitType.label), \(plan.daysPerWeek) days a week")
                        .font(.footnote)
                        .foregroundStyle(Theme.textSecondary)
                }
                Spacer(minLength: 0)
                if plan.active {
                    ActiveBadge()
                        .entrance()
                }
            }
            .padding(.vertical, Theme.Space.xs)
        }
        .accessibilityIdentifier("plan.\(plan.id)")
        .listRowBackground(Theme.card)
    }
}

/// The user's plans, with the finished workouts above them. The active plan is
/// marked; any plan opens to its days.
struct PlansView: View {
    @Environment(AppModel.self) private var model
    @State private var isCreating = false

    var body: some View {
        NavigationStack {
            ZStack {
                if let plans = model.plans {
                    List {
                        historySection
                        if plans.isEmpty {
                            Section {
                                ContentUnavailableView {
                                    Label("No plans yet", systemImage: "list.bullet.clipboard")
                                } description: {
                                    Text("A plan is the list of training days you rotate through.")
                                } actions: {
                                    Button("Create a Plan") { isCreating = true }
                                        .accessibilityIdentifier("createFirstPlan")
                                }
                                .bareRow(shadow: false)
                            }
                        } else {
                            LabeledSection("My plans") {
                                ForEach(plans) { plan in
                                    PlanRow(plan: plan)
                                }
                            }
                        }
                    }
                    .themedScroll()
                    // A new plan slides in, a deleted one slides out, and the
                    // Active badge settles on the plan that now has it.
                    .motion(value: plans)
                    .refreshable { await load() }
                } else if let message = model.errorMessage {
                    LoadFailedView(message: message) { await load() }
                } else {
                    SkeletonList()
                }
            }
            .motion(value: model.plans == nil)
            .movesMessages()
            .canvas()
            .navigationTitle("Plans")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("New Plan", systemImage: "plus") { isCreating = true }
                        .accessibilityIdentifier("newPlan")
                }
                ToolbarItem(placement: Self.libraryPlacement) {
                    NavigationLink {
                        ExerciseLibraryView()
                    } label: {
                        Label("Exercises", systemImage: "dumbbell")
                    }
                    .accessibilityIdentifier("exerciseLibrary")
                }
            }
            .sheet(isPresented: $isCreating) {
                PlanFormView(kept: model.savedPlanDraft(editing: nil))
            }
            // The detail screen looks the plan up by id each time it draws, so it
            // shows the reloaded plan after an activation instead of a stale copy.
            .navigationDestination(for: Int64.self) { planId in
                PlanDetailView(planId: planId)
            }
            .navigationDestination(for: PlansRoute.self) { route in
                switch route {
                case .history: HistoryView()
                }
            }
        }
        .task { await load() }
    }

    /// The workouts are read for the History row, beside the plans and without a
    /// message, since the plans are what this screen cannot do without.
    private func load() async {
        async let history: Void = model.loadHistoryForWorkout()
        await model.loadPlans()
        await history
    }

    private var historySection: some View {
        Section {
            NavigationLink(value: PlansRoute.history) {
                HStack(spacing: Theme.Space.m) {
                    Image(systemName: "clock.arrow.circlepath")
                        .foregroundStyle(Theme.textPrimary)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: Theme.Space.xs) {
                        Text("History")
                            .font(.headline)
                            .foregroundStyle(Theme.textPrimary)
                        Text(lastWorkout)
                            .font(.footnote)
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
                .padding(.vertical, Theme.Space.xs)
            }
            .accessibilityIdentifier("history")
            .listRowBackground(Theme.card)
        }
    }

    private var lastWorkout: String {
        guard let history = model.history else { return "Your finished workouts" }
        return SessionHistory.lastText(history, plans: model.plans, today: model.food.today) ?? "No workouts yet"
    }

    private static var libraryPlacement: ToolbarItemPlacement {
        #if os(iOS)
        .topBarLeading
        #else
        .automatic
        #endif
    }
}

private struct PlanDetailView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var isEditing = false
    @State private var isConfirmingDelete = false
    let planId: Int64

    var body: some View {
        if let plan = model.plans?.first(where: { $0.id == planId }) {
            ThemedList {
                Section {
                    LabeledContent("Split", value: plan.splitType.label)
                    LabeledContent("Days a week", value: "\(plan.daysPerWeek)")
                    if plan.active {
                        LabeledContent("Status") { ActiveBadge() }
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("Status")
                            .accessibilityValue("Active")
                    } else {
                        Button {
                            Task { await model.activatePlan(plan.id) }
                        } label: {
                            HStack {
                                Text("Make Active")
                                if model.isWorking {
                                    Spacer()
                                    ProgressView()
                                }
                            }
                        }
                        .disabled(model.isWorking)
                        .accessibilityIdentifier("activate")
                    }
                } footer: {
                    if let message = model.errorMessage {
                        Text(message)
                            .foregroundStyle(Theme.negative)
                            .accessibilityIdentifier("error")
                    }
                }

                ForEach(plan.orderedDays) { day in
                    LabeledSection(day.dayLabel) {
                        if day.exercises.isEmpty {
                            Text("No exercises yet.")
                                .foregroundStyle(Theme.textSecondary)
                        }
                        ForEach(day.orderedExercises) { item in
                            ExerciseRow(item: item)
                        }
                    }
                }

                Section {
                    Button("Delete Plan", role: .destructive) { isConfirmingDelete = true }
                        .disabled(model.isWorking)
                        .accessibilityIdentifier("deletePlan")
                }
            }
            // Make Active gives way to the status row, and edited days move to
            // their new places.
            .motion(value: plan)
            .canvas()
            .navigationTitle(plan.name)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("Edit") { isEditing = true }
                        .disabled(model.isWorking)
                        .accessibilityIdentifier("editPlan")
                }
            }
            .sheet(isPresented: $isEditing) {
                PlanFormView(editing: plan, kept: model.savedPlanDraft(editing: plan.id))
            }
            .confirmationDialog("Delete \(plan.name)?", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
                Button("Delete Plan", role: .destructive) {
                    Task {
                        if await model.deletePlan(plan.id) {
                            dismiss()
                        }
                    }
                }
            } message: {
                Text(plan.active
                    ? "This is your active plan, so Today will have nothing to train until you make another plan active. Workouts you logged with it are kept."
                    : "Workouts you logged with it are kept.")
            }
        } else {
            ContentUnavailableView("Plan not found", systemImage: "questionmark.folder")
        }
    }
}

private struct AccountView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        NavigationStack {
            ThemedList {
                Section {
                    if let goals = model.goals {
                        LabeledContent("Goal", value: goals.goalDirection.label)
                        if let target = goals.targetWeightKg {
                            LabeledContent("Target weight", value: targetText(target))
                        }
                        if let weeks = goals.timelineWeeks {
                            LabeledContent("Timeline", value: "\(weeks) weeks")
                        }
                        if let calories = goals.calorieGoal {
                            LabeledContent("Daily calories") {
                                Text("\(calories)")
                                    .ticking()
                                    .accessibilityIdentifier("calorieGoal")
                            }
                            LabeledContent("Calorie goal", value: goals.calorieGoalMode == .auto ? "Automatic" : "Manual")
                        }
                        if let maintenance = goals.maintenanceKcal {
                            LabeledContent("Maintenance", value: "\(maintenance.formatted()) \(goals.maintenanceIsUserSet == true ? "(yours)" : "(estimate)")")
                                .accessibilityIdentifier("maintenanceSummary")
                        }
                        if goals.calorieGoalMode == .auto, let adjustment = goals.adjustmentKcal {
                            LabeledContent("Adjust by", value: "\(adjustment > 0 ? "+" : "")\(adjustment.formatted()) a day")
                                .accessibilityIdentifier("adjustmentSummary")
                        }
                        if let rate = goals.weeklyRateKg {
                            Text(WeeklyRate.text(kilograms: rate, percent: goals.weeklyRatePercent, units: model.units))
                                .foregroundStyle(Theme.textSecondary)
                                .accessibilityIdentifier("weeklyRate")
                        }
                        if let warning = goals.warning {
                            Label(warning.message, systemImage: "exclamationmark.triangle")
                                .foregroundStyle(Theme.negative)
                                .accessibilityLabel("Warning: \(warning.message)")
                                .accessibilityIdentifier("rateWarning")
                        }
                        NavigationLink("Change Goals") {
                            EditGoalsView(goals: goals)
                        }
                        .accessibilityIdentifier("changeGoals")
                    } else if let message = model.errorMessage {
                        Text(message)
                            .foregroundStyle(Theme.negative)
                        Button("Try Again") {
                            Task { await model.loadGoals() }
                        }
                    } else {
                        ProgressView()
                    }
                } header: {
                    Text("Goals").sectionLabel()
                }

                if let progressionModel = model.progressionModel {
                    Section {
                        Picker("Model", selection: Binding(
                            get: { progressionModel },
                            set: { chosen in Task { await model.setProgressionModel(chosen) } }
                        )) {
                            ForEach(ProgressionModel.allCases, id: \.self) { option in
                                Text(option.label).tag(option)
                            }
                        }
                        .disabled(model.isWorking)
                        .accessibilityIdentifier("progressionModel")
                        .quietValue()
                    } header: {
                        Text("Progression").sectionLabel()
                    } footer: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(progressionModel.summary)
                            if model.goals != nil, let message = model.errorMessage {
                                Text(message)
                                    .foregroundStyle(Theme.negative)
                                    .accessibilityIdentifier("error")
                            }
                        }
                    }
                }

                Section {
                    NavigationLink("Settings") {
                        SettingsView()
                    }
                    .accessibilityIdentifier("settings")
                } footer: {
                    Text("Units, rest timer, coach and body measures.")
                }

                Section {
                    NavigationLink("Change Password") {
                        ChangePasswordView()
                    }
                    .accessibilityIdentifier("changePassword")
                    Button("Sign Out", role: .destructive) {
                        Task { await model.signOut() }
                    }
                    .accessibilityIdentifier("signOut")
                }

                Section {
                    SiteLinkRow(title: "Privacy Policy", destination: SiteLinks.privacy)
                        .accessibilityIdentifier("privacyPolicy")
                    SiteLinkRow(title: "Support", destination: SiteLinks.support)
                        .accessibilityIdentifier("support")
                } header: {
                    Text("About").sectionLabel()
                }

                Section {
                    NavigationLink("Delete Account") {
                        DeleteAccountView()
                    }
                    .foregroundStyle(Theme.negative)
                    .accessibilityIdentifier("deleteAccount")
                }
            }
            // Saved goals roll and fade to their new values, and the summary
            // under the progression picker fades to the chosen model's.
            .motion(value: model.goals)
            .motion(value: model.progressionModel)
            .canvas()
            .navigationTitle("Account")
        }
        .task {
            await model.loadGoals()
            // A later load clears the message of an earlier one, so the model is
            // only read once the goals are in and their error has nowhere to hide.
            if model.goals != nil {
                await model.loadProgressionModel()
            }
        }
    }

    /// The target in the units the user works in, with the unit named.
    private func targetText(_ kilograms: Decimal) -> String {
        switch model.units {
        case .metric: "\(kilograms.formatted()) kg"
        case .imperial: "\(UnitConversion.pounds(kilograms: kilograms).formatted()) lb"
        }
    }
}

/// Changing the password. The current one is asked for again, and the new one is
/// typed twice, since nothing on screen shows what was typed.
private struct ChangePasswordView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    private enum Field { case current, new, confirmation }

    @State private var current = ""
    @State private var new = ""
    @State private var confirmation = ""
    @State private var isDone = false
    @FocusState private var focus: Field?

    private var passwordsMatch: Bool { new == confirmation }

    private var showsMismatch: Bool { !confirmation.isEmpty && !passwordsMatch }

    private var canSubmit: Bool {
        !current.isEmpty && !new.isEmpty && passwordsMatch && !model.isWorking
    }

    var body: some View {
        ThemedForm {
            Section {
                SecureField("Current password", text: $current)
                    .textContentType(.password)
                    .focused($focus, equals: .current)
                    .submitLabel(.next)
                    .onSubmit { focus = .new }
                    .accessibilityIdentifier("currentPassword")
                FieldError(field: "currentPassword")
            }

            Section {
                SecureField("New password", text: $new)
                    .textContentType(.newPassword)
                    .focused($focus, equals: .new)
                    .submitLabel(.next)
                    .onSubmit { focus = .confirmation }
                    .accessibilityIdentifier("newPassword")
                FieldError(field: "newPassword")

                SecureField("Confirm new password", text: $confirmation)
                    .textContentType(.newPassword)
                    .focused($focus, equals: .confirmation)
                    .submitLabel(.go)
                    .onSubmit(submit)
                    .accessibilityIdentifier("confirmation")
                if showsMismatch {
                    Text("Passwords do not match")
                        .font(.footnote)
                        .foregroundStyle(Theme.negative)
                }
            } footer: {
                Text("At least 12 characters. Your other devices will be signed out.")
            }

            ErrorSection()

            Section {
                Button(action: submit) {
                    HStack {
                        Text("Change Password")
                        if model.isWorking {
                            Spacer()
                            ProgressView()
                        }
                    }
                }
                .disabled(!canSubmit)
                .accessibilityIdentifier("submit")
            }
        }
        .motion(value: showsMismatch)
        .canvas()
        .navigationTitle("Change Password")
        .alert("Password changed", isPresented: $isDone) {
            Button("OK") { dismiss() }
        } message: {
            Text("Your other devices have been signed out.")
        }
        .onAppear { model.clearErrors() }
        // Only while signed in. When the session has ended this view disappears
        // too, and the message for the sign-in screen has to survive that.
        .onDisappear {
            if case .signedIn = model.phase { model.clearErrors() }
        }
        .onChange(of: current) { model.clearErrors() }
        .onChange(of: new) { model.clearErrors() }
    }

    private func submit() {
        guard canSubmit else { return }
        // The keyboard goes away first, so the answer is not hidden behind it.
        focus = nil
        Task {
            if await model.changePassword(current: current, new: new) {
                isDone = true
            }
        }
    }
}

/// Deleting the account. The password is asked for again, and a second
/// confirmation stands between the button and the request, because nothing
/// brings the data back. The Account tab shows it, and so does the menu on the
/// onboarding screens, so an account can be deleted before any body data is given.
struct DeleteAccountView: View {
    @Environment(AppModel.self) private var model
    @State private var password = ""
    @State private var isConfirming = false
    /// True once a delete was sent for the password as typed.
    @State private var hasTried = false
    @FocusState private var passwordFocused: Bool

    var body: some View {
        ThemedForm {
            Section {
                Text("This deletes your account and everything stored for it: workouts, plans, custom exercises, body weight entries, goals and measurements.")
                Text("It happens at once and cannot be undone.")
                    .foregroundStyle(Theme.negative)
            }

            Section {
                SecureField("Password", text: $password)
                    .textContentType(.password)
                    .focused($passwordFocused)
                    .submitLabel(.done)
                    .onSubmit { passwordFocused = false }
                    .accessibilityIdentifier("password")
                FieldError(field: "password")
            } footer: {
                Text("Enter your password to confirm it is you.")
            }

            // Only the answer to a delete attempt belongs here. A read that fails
            // behind this screen, such as the onboarding status, sets the same
            // message, and it would read as a failed delete nobody asked for.
            if hasTried {
                ErrorSection()
            }

            Section {
                Button(role: .destructive) {
                    // The keyboard goes away first, so the answer to this attempt
                    // is not hidden behind it.
                    passwordFocused = false
                    isConfirming = true
                } label: {
                    HStack {
                        Text("Delete Account")
                        if model.isWorking {
                            Spacer()
                            ProgressView()
                        }
                    }
                }
                .disabled(password.isEmpty || model.isWorking)
                .accessibilityIdentifier("submit")
                // On the button, not on the form: the system shows this as a
                // popover pointing at the view it is attached to, and attached to
                // the form it lands on top of the title.
                .confirmationDialog("Delete your account?", isPresented: $isConfirming, titleVisibility: .visible) {
                    Button("Delete Account", role: .destructive) {
                        // On success the model signs out and what is behind this screen,
                        // the tab view or onboarding, goes away with it, so there is
                        // nothing to dismiss here.
                        hasTried = true
                        Task { _ = await model.deleteAccount(password: password) }
                    }
                    .accessibilityIdentifier("confirmDelete")
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("This cannot be undone.")
                }
            }
        }
        .canvas()
        .navigationTitle("Delete Account")
        // No way back while the delete is out, so its answer is shown here and
        // the screen before cannot start a request beside it.
        .navigationBarBackButtonHidden(model.isWorking)
        .onAppear { model.clearErrors() }
        // A message about a failed attempt must not follow the user back to the screen before.
        // Only while signed in. When the session has ended this view disappears
        // too, and the message for the sign-in screen has to survive that.
        .onDisappear {
            if case .signedIn = model.phase { model.clearErrors() }
        }
        .onChange(of: password) {
            model.clearErrors()
            hasTried = false
        }
    }
}

/// Changing goals after onboarding. The form is the one onboarding uses, filled in from the saved goals.
struct EditGoalsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var draft: GoalsDraft

    init(goals: Goals) {
        // The units are not known here yet; the draft is rebuilt with them when the view appears.
        _draft = State(initialValue: GoalsDraft(goals: goals, units: .metric))
        self.goals = goals
    }

    private let goals: Goals

    var body: some View {
        GoalsForm(draft: $draft, submitTitle: "Save") {
            Task {
                if await model.updateGoals(draft) {
                    dismiss()
                }
            }
        }
        .canvas()
        .navigationTitle("Change Goals")
        .onAppear {
            draft = GoalsDraft(goals: goals, units: model.units)
            model.clearErrors()
        }
    }
}
