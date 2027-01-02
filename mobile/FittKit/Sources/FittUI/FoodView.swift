import FittCore
import SwiftUI

/// Where the Food tab can lead. Pushed by value, so the screen stays up when the
/// day redraws under it.
enum FoodRoute: Hashable {
    case goals, week, targets
}

/// One day of the food diary: what is left, and what was eaten at each meal.
struct FoodView: View {
    @Environment(AppModel.self) private var model
    @State private var adding: AddFoodTarget?
    @State private var path: [FoodRoute] = []
    private var food: FoodModel { model.food }

    var body: some View {
        NavigationStack(path: $path) {
            ZStack {
                // One view for each day, so a new day slides in over the old one.
                ZStack {
                    if let day = food.day {
                        FoodDayView(day: day) { adding = AddFoodTarget(meal: $0, date: day.date) }
                            .entrance(.opacity)
                    } else if let problem = food.problem {
                        Group {
                            if problem.isOffline {
                                OfflineView { await food.load() }
                            } else {
                                LoadFailedView(message: problem.message) { await food.load() }
                            }
                        }
                        .entrance(.opacity)
                    } else {
                        SkeletonList()
                            .entrance(.opacity)
                    }
                }
                .motion(value: food.day == nil)
                .motion(value: food.problem)
                // What arrives during the slide moves along with it.
                .geometryGroup()
                .id(food.date)
                // The day before leaves with a fade: a view on its way out keeps the
                // side it came with, which can be the wrong one by now.
                .entrance(.asymmetric(
                    insertion: .offset(x: food.movedForward ? 80 : -80).combined(with: .opacity), removal: .opacity))
            }
            .motion(value: food.date)
            .canvas()
            .navigationTitle("Food")
            #if os(iOS)
            // The large title on one line with the day.
            .toolbarTitleDisplayMode(.inlineLarge)
            #endif
            .toolbar {
                ToolbarItem(placement: .primaryAction) { DaySwitcher(food: food) }
            }
            // Over every state of the day, since a delete can fail on a day that is
            // still loading.
            .safeAreaInset(edge: .bottom) {
                ZStack {
                    if let entry = food.undoable {
                        MessageBar(text: "\(entry.shortName) deleted", action: "Undo", identifier: "undoDelete") {
                            food.undoDelete()
                            say("\(entry.shortName) is back.")
                        }
                        .entrance(.move(edge: .bottom).combined(with: .opacity))
                    } else if let problem = food.deleteProblem {
                        MessageBar(text: problem, action: "OK", identifier: "closeDeleteProblem") { food.closeDeleteProblem() }
                            .entrance(.move(edge: .bottom).combined(with: .opacity))
                    } else if let problem = food.taps.problem {
                        // From an Add Food sheet that was closed before the answer came.
                        MessageBar(text: problem.message, action: "OK", identifier: "closeAddProblem") { food.closeAddProblem() }
                            .entrance(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .motion(value: food.undoable?.id)
                .motion(value: food.deleteProblem)
                .motion(value: food.taps.problem)
            }
            .onChange(of: food.undoable) { _, entry in
                if let entry { say("\(entry.shortName) deleted. Undo is at the bottom of the screen.") }
            }
            .onChange(of: food.deleteProblem) { _, problem in
                if let problem { say(problem) }
            }
            // Also while the sheet is open over this screen, which shows the same message.
            .onChange(of: food.taps.problem) { _, problem in
                if let problem { say(problem.message) }
            }
            .navigationDestination(for: FoodRoute.self) { route in
                switch route {
                case .goals: GoalsFromFoodView()
                case .targets: FoodTargetsView(food: food)
                case .week:
                    FoodWeekView(food: food) {
                        food.show($0, felt: false)
                        path = []
                    }
                }
            }
            // Here and not on the day, which can be drawn again while it is open.
            .sheet(item: $adding) { AddFoodView(food: food, target: $0) }
            .onChange(of: food.openings) { path = [] }
            .onChange(of: adding) { _, target in food.isAdding = target != nil }
            .task(id: food.date) { await food.load() }
            .onDisappear { food.sendDelete() }
        }
    }

    private func say(_ text: String) { AccessibilityNotification.Announcement(text).post() }
}

/// The day on screen, with a step back and forward. The name of any other day
/// goes back to today.
private struct DaySwitcher: View {
    let food: FoodModel

    var body: some View {
        HStack(spacing: Theme.Space.xs) {
            Button("Day before", systemImage: "chevron.left") { food.step(forward: false) }
                .disabled(!food.canGoBack)
                .accessibilityIdentifier("dayBefore")
            Button(food.date.relativeText(to: food.today)) { food.showToday() }
                .font(.headline)
                .disabled(food.date == food.today)
                .accessibilityHint(food.date == food.today ? "" : "Goes back to today")
                .accessibilityIdentifier("foodDay")
            Button("Day after", systemImage: "chevron.right") { food.step(forward: true) }
                .disabled(!food.canGoForward)
                .accessibilityIdentifier("dayAfter")
        }
        .labelStyle(.iconOnly)
        // A toolbar does not grow with the text, so a long press shows it large.
        .accessibilityShowsLargeContentViewer()
        // The system dims a button that is off, and the day is not less true on today.
        .buttonStyle(DayButtonStyle())
    }
}

private struct DayButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(Theme.textPrimary)
            .frame(minWidth: 32, minHeight: 44)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.5 : 1)
    }
}

private struct FoodDayView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    let day: DiaryDay
    let add: (Meal) -> Void

    private var food: FoodModel { model.food }

    var body: some View {
        ThemedList {
            Section {
                CaloriesCard(day: day)
                    .simultaneousGesture(daySwipe)
                    .bareRow()
            } footer: {
                if let message = food.problem?.message {
                    Text(message)
                        .foregroundStyle(Theme.negative)
                        .accessibilityIdentifier("error")
                }
            }

            Section {
                NavigationLink("See Week", value: FoodRoute.week)
                    .accessibilityIdentifier("foodWeekLink")
            }

            if day.goal.kcal == nil {
                Section {
                    NavigationLink("Set a Calorie Goal", value: FoodRoute.goals)
                        .accessibilityIdentifier("setCalorieGoal")
                } footer: {
                    Text("With a goal, this shows how much is left.")
                }
            }

            ForEach(day.meals) { meal in
                Section {
                    ForEach(meal.entries) { entry in
                        EntryRow(entry: entry)
                            .swipeActions {
                                // The app's accent would color it otherwise.
                                Button("Delete", role: .destructive) { food.delete(entry, voiceOver: voiceOver) }
                                    .tint(Theme.negative)
                            }
                    }
                    Button("Add Food") { add(meal.meal) }
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .accessibilityLabel("Add food to \(meal.meal.name.lowercased())")
                        .accessibilityIdentifier("addFood.\(meal.meal.rawValue)")
                } header: {
                    HStack {
                        Text(meal.meal.name)
                        Spacer()
                        if !meal.entries.isEmpty {
                            Text("\(Nutrient.kcal.text(meal.totals.nutrients.kcal)) kcal").ticking()
                        }
                    }
                    .sectionLabel()
                    .accessibilityElement(children: .ignore)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityLabel("\(meal.meal.name), \(Nutrient.kcal.text(meal.totals.nutrients.kcal)) calories")
                }
            }

            if day.needsOpenFoodFactsCredit { OpenFoodFactsCredit() }
        }
        // A deleted row closes, Undo opens it again, and the numbers roll.
        .motion(value: day)
        .refreshable { await food.load() }
    }

    /// A sideways swipe on the card. The rows keep theirs for Delete.
    private var daySwipe: some Gesture {
        DragGesture(minimumDistance: 30).onEnded { drag in
            let across = drag.translation.width
            guard abs(across) > 60, abs(across) > abs(drag.translation.height) * 2 else { return }
            food.step(forward: across < 0)
        }
    }
}

/// Calories left as the one number of the day, with protein, carbs and fat under it.
private struct CaloriesCard: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let day: DiaryDay

    var body: some View {
        let calories = day.calories
        let macros = day.macros
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            VStack(alignment: .leading, spacing: Theme.Space.s) {
                Text(calories.title).sectionLabel()
                Text(calories.number)
                    .heroMetric()
                    // A list row that is short of height would shrink it.
                    .fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(Theme.textPrimary)
                    .ticking()
                if let fraction = calories.fraction, let eaten = calories.eaten, let goal = calories.goal {
                    ProgressBar(fraction: fraction)
                    HStack {
                        Text(eaten).ticking()
                        Spacer()
                        Text(goal).ticking()
                    }
                    .font(.footnote)
                    .foregroundStyle(Theme.textSecondary)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(calories.spoken)
            .accessibilityIdentifier("caloriesLeft")

            // Three columns are too narrow at the accessibility sizes.
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.Space.m))
                : AnyLayout(HStackLayout(alignment: .top, spacing: Theme.Space.l))
            layout {
                ForEach(macros) { MacroColumn(macro: $0) }
            }

            // Too long for a column, so it is said under all three.
            let missing = macros.compactMap { macro in macro.missing.map { "\(macro.nutrient.name): \($0)" } }
            if !missing.isEmpty {
                Text(missing.joined(separator: "\n"))
                    .font(.footnote)
                    .foregroundStyle(Theme.textSecondary)
                    .accessibilityIdentifier("missingNumbers")
            }
        }
        .card()
    }
}

private struct MacroColumn: View {
    let macro: DayMacro

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(macro.nutrient.name)
                .foregroundStyle(Theme.textSecondary)
            if let fraction = macro.fraction {
                ProgressBar(fraction: fraction, color: Theme.textPrimary)
            }
            Text(macro.text)
                .foregroundStyle(Theme.textPrimary)
                .ticking()
        }
        .font(.footnote)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(macro.spoken)
        .accessibilityIdentifier("macro.\(macro.nutrient.rawValue)")
    }
}

private struct EntryRow: View {
    let entry: DiaryEntry

    var body: some View {
        HStack(spacing: Theme.Space.m) {
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.name)
                    .foregroundStyle(Theme.textPrimary)
                if let detail = entry.detailText {
                    Text(detail)
                        .font(.footnote)
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            Spacer(minLength: 0)
            Text(Nutrient.kcal.text(entry.nutrients.kcal))
                .metric()
                .foregroundStyle(Theme.textPrimary)
        }
        .frame(minHeight: 44)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(entry.spoken)
        .accessibilityIdentifier("entry.\(entry.id)")
    }
}

/// Their licence asks for the name beside their foods.
struct OpenFoodFactsCredit: View {
    var body: some View {
        Text("Some of these foods come from Open Food Facts.")
            .font(.footnote)
            .foregroundStyle(Theme.textSecondary)
            .frame(maxWidth: .infinity)
            .bareRow(shadow: false)
    }
}

/// Floats over a food screen: a delete that can be taken back, or what went wrong.
struct MessageBar: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let text: String
    let action: String
    let identifier: String
    let perform: () -> Void

    var body: some View {
        // Beside the button, or above it where the text is too large, as in RestBar.
        let stacked = typeSize.isAccessibilitySize
        let layout = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.Space.m))
            : AnyLayout(HStackLayout(spacing: Theme.Space.m))
        layout {
            Text(text)
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(stacked ? nil : 4)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(action, action: perform)
                .buttonStyle(PillButtonStyle())
                .fixedSize()
                .accessibilityIdentifier(identifier)
        }
        .padding(.horizontal, Theme.Space.l)
        .padding(.vertical, Theme.Space.m)
        .floatingBar()
    }
}

/// The goals form, reached from a day that has no calorie goal.
private struct GoalsFromFoodView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ZStack {
            if let goals = model.goals {
                EditGoalsView(goals: goals)
            } else if let message = model.errorMessage {
                LoadFailedView(message: message) { await model.loadGoals() }
            } else {
                SkeletonList()
            }
        }
        .motion(value: model.goals == nil)
        .canvas()
        .task { await model.loadGoals() }
    }
}

/// What is left to eat today, on the Today tab. A tap opens the Food tab.
struct FoodTodayCard: View {
    let day: DiaryDay
    let open: () -> Void

    var body: some View {
        let calories = day.calories
        Button(action: open) {
            VStack(alignment: .leading, spacing: Theme.Space.s) {
                HStack {
                    Text("Food").sectionLabel()
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Theme.textSecondary)
                }
                // Side by side where it fits, and under each other in large text.
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: Theme.Space.s) {
                        numbers(calories)
                        Spacer(minLength: Theme.Space.s)
                        protein
                    }
                    VStack(alignment: .leading, spacing: Theme.Space.xs) {
                        numbers(calories)
                        protein
                    }
                }
                if let fraction = calories.fraction {
                    ProgressBar(fraction: fraction, color: Theme.textPrimary)
                }
            }
            .card()
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(["Food. \(calories.spoken)", day.proteinLeftText].compactMap { $0 }.joined(separator: ". "))
        .accessibilityHint("Opens the food diary")
        .accessibilityAction { open() }
        .accessibilityIdentifier("foodToday")
    }

    @ViewBuilder
    private func numbers(_ calories: DayCalories) -> some View {
        Text(calories.number)
            .font(.system(.title, design: .rounded, weight: .bold))
            .foregroundStyle(Theme.textPrimary)
            .ticking()
        Text(calories.title.lowercased())
            .font(.subheadline)
            .foregroundStyle(Theme.textSecondary)
    }

    @ViewBuilder
    private var protein: some View {
        if let text = day.proteinLeftText {
            Text(text)
                .font(.footnote)
                .foregroundStyle(Theme.textSecondary)
                .ticking()
        }
    }
}
