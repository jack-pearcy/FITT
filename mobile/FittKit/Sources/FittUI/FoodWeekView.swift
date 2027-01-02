import Charts
import FittCore
import SwiftUI

/// Seven days of food against the goal, and what they come to a day on average.
struct FoodWeekView: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var model: FoodWeekModel
    private let food: FoodModel
    private let open: (CalendarDate) -> Void

    /// `open` shows one day in the diary.
    init(food: FoodModel, open: @escaping (CalendarDate) -> Void) {
        _model = State(initialValue: FoodWeekModel(food: food))
        self.food = food
        self.open = open
    }

    var body: some View {
        ZStack {
            if let week = model.week {
                content(week)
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
        .motion(value: model.week == nil)
        .motion(value: model.problem)
        .canvas()
        .navigationTitle("Food Week")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task(id: model.reading) { await model.load() }
        .onChange(of: model.problem) { _, problem in
            if let problem { AccessibilityNotification.Announcement(problem.message).post() }
        }
    }

    private func content(_ week: FoodSummaryOfDays) -> some View {
        ThemedList {
            Section {
                WeekSwitcher(model: model)
                    .bareRow(shadow: false)
            }
            if model.isStale, let problem = model.problem {
                // The numbers of another week must not stand under these dates.
                Section {
                    Text(problem.message)
                        .foregroundStyle(Theme.textSecondary)
                        .accessibilityIdentifier("error")
                    Button("Try Again") { Task { await model.load() } }
                        .accessibilityIdentifier("retry")
                }
            } else {
                days(week)
            }
        }
        .refreshable { await model.load() }
    }

    @ViewBuilder
    private func days(_ week: FoodSummaryOfDays) -> some View {
        Group {
            Section {
                WeekCard(model: model, week: week, today: food.today)
                    .opacity(model.isStale ? 0.4 : 1)
                    .motion(Theme.quick, value: model.isStale)
                    .accessibilityHidden(model.isStale)
                    .bareRow()
            } footer: {
                if let message = model.problem?.message {
                    Text(message)
                        .foregroundStyle(Theme.negative)
                        .accessibilityIdentifier("error")
                }
            }
            Section {
                NavigationLink("Daily Targets", value: FoodRoute.targets)
                    .accessibilityIdentifier("foodTargets")
            }
            LabeledSection("Days") {
                // Newest first, like every other list of days.
                ForEach(week.days.reversed()) { day in
                    Button { open(day.date) } label: {
                        HStack(spacing: Theme.Space.m) {
                            // Beside each other, or under each other where the text is too large.
                            let layout = typeSize.isAccessibilitySize
                                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                                : AnyLayout(HStackLayout(spacing: Theme.Space.m))
                            layout {
                                Text(day.date.relativeText(to: food.today))
                                    .foregroundStyle(Theme.textPrimary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                Text(day.kcalText)
                                    .monospacedDigit()
                                    .foregroundStyle(day.kcal == nil ? Theme.textSecondary : Theme.textPrimary)
                            }
                            Image(systemName: "chevron.right")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(Theme.textSecondary)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .ignore)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityLabel(day.spoken(today: food.today))
                    .accessibilityHint("Opens this day")
                    .accessibilityAction { open(day.date) }
                    .accessibilityIdentifier("weekDay.\(day.date.iso)")
                }
            }
            .disabled(model.isStale)
            .accessibilityHidden(model.isStale)
        }
    }
}

private struct WeekSwitcher: View {
    let model: FoodWeekModel

    var body: some View {
        HStack {
            Button("7 days before", systemImage: "chevron.left") { model.step(forward: false) }
                .disabled(!model.canGoBack)
                .accessibilityIdentifier("weekBefore")
            Spacer()
            Text(model.title)
                .font(.headline)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .foregroundStyle(Theme.textPrimary)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("foodWeek")
            Spacer()
            Button("7 days after", systemImage: "chevron.right") { model.step(forward: true) }
                .disabled(!model.canGoForward)
                .accessibilityIdentifier("weekAfter")
        }
        .labelStyle(.iconOnly)
        .buttonStyle(StepButtonStyle())
    }
}

/// The average, one bar for each day, and the macros. A finger along the bars puts
/// that day in the place of the average.
private struct WeekCard: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let model: FoodWeekModel
    let week: FoodSummaryOfDays
    let today: CalendarDate

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            VStack(alignment: .leading, spacing: Theme.Space.s) {
                // A day takes the room of the longer title, or the bars would move
                // under the finger.
                Text("Average calories a day")
                    .sectionLabel()
                    .opacity(model.touched == nil ? 1 : 0)
                    .overlay(alignment: .bottomLeading) {
                        if let day = model.touched { Text(day.date.relativeText(to: today)).sectionLabel() }
                    }
                Text(model.touched.map { Nutrient.kcal.text($0.kcal) } ?? week.averageText)
                    .heroMetric()
                    // A list row that is short of height would shrink it.
                    .fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(Theme.textPrimary)
                    .ticking()
                Text(week.loggedText(today: today))
                    .font(.footnote)
                    .foregroundStyle(Theme.textSecondary)
                    // It is about the week and not about the day under the finger.
                    .opacity(model.touched == nil ? 1 : 0)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Average calories a day: \(week.hasAverage ? week.averageText : "not enough days yet"). \(week.loggedText(today: today))")
            .accessibilityIdentifier("weekAverage")

            WeekChart(model: model, week: week)

            if let goal = week.goalText {
                HStack(spacing: Theme.Space.s) {
                    Rectangle()
                        .fill(Theme.textPrimary)
                        .frame(width: 16, height: 2)
                        .accessibilityHidden(true)
                    Text(goal)
                }
                .font(.footnote)
                .foregroundStyle(Theme.textSecondary)
                .accessibilityIdentifier("weekGoal")
            }

            if week.hasAverage {
                // Three columns are too narrow at the accessibility sizes.
                let layout = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: Theme.Space.m))
                    : AnyLayout(HStackLayout(alignment: .top, spacing: Theme.Space.l))
                layout {
                    ForEach(week.averageMacros, id: \.nutrient) { nutrient, text in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(nutrient.name).foregroundStyle(Theme.textSecondary)
                            Text(text).foregroundStyle(Theme.textPrimary).ticking()
                        }
                        .font(.footnote)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(nutrient.name) a day, \(text == "–" ? "not known" : text)")
                    }
                }
            } else {
                Text("An average shows once two days are logged.")
                    .font(.footnote)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .card()
    }
}

/// The list under it says the same numbers, so VoiceOver skips the bars.
private struct WeekChart: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let model: FoodWeekModel
    let week: FoodSummaryOfDays
    @State private var drawn = false

    /// The bars are named by date, since two weeks share their weekdays.
    private var touched: Binding<String?> {
        Binding { model.touched?.date.iso } set: { model.touch($0.flatMap(CalendarDate.init(iso:))) }
    }

    var body: some View {
        // Read here: what only the chart's own closure reads does not redraw it.
        let held = model.touched
        Chart(week.days) { day in
            if let kcal = day.kcal {
                BarMark(
                    x: .value("Day", day.date.iso), y: .value("Calories", NSDecimalNumber(decimal: kcal).doubleValue),
                    width: .ratio(0.6))
                    .cornerRadius(4)
                    .foregroundStyle(Theme.accent)
                    .opacity(held == nil || held == day ? 1 : 0.4)
            }
            // Each day has its own goal. The pieces make one line where they are the same.
            if let goal = day.goalKcal {
                RectangleMark(
                    x: .value("Day", day.date.iso), y: .value("Goal", Double(goal)), width: .ratio(1), height: .fixed(2))
                    .foregroundStyle(Theme.textPrimary)
            }
        }
        // All seven, also the days that have neither.
        .chartXScale(domain: week.days.map(\.date.iso))
        .chartYScale(domain: 0...week.chartTop)
        .chartYAxis(.hidden)
        .chartXAxis {
            AxisMarks { value in
                AxisValueLabel {
                    if let date = value.as(String.self).flatMap(CalendarDate.init(iso:)) {
                        Text(date.weekdayText).foregroundStyle(Theme.textSecondary)
                    }
                }
            }
        }
        .chartXSelection(value: touched)
        .frame(height: 160)
        // The bars grow once, when the screen opens.
        .mask(alignment: .bottom) {
            Rectangle().scaleEffect(y: drawn || reduceMotion ? 1 : 0, anchor: .bottom)
        }
        .opacity(drawn ? 1 : 0)
        .onAppear {
            withAnimation(reduceMotion ? Theme.calm : .easeOut(duration: 0.7)) { drawn = true }
        }
        .motion(Theme.quick, value: held)
        // The weekdays would run into each other at the accessibility sizes.
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        // A chart makes an element of each bar, which hiding alone leaves there.
        .accessibilityElement(children: .ignore)
        .accessibilityHidden(true)
    }
}
