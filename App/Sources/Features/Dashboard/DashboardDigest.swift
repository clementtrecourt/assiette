import Foundation

/// Everything Accueil shows, worked out once per change of the data. Swiping a page, typing on the
/// keypad or playing the opening animation then only draws.
struct DashboardDigest {
    static let regularityDays = 30

    let today: Date
    let profile: UserProfile?
    let snapshot: CoachingSnapshot
    /// Latest weigh-ins, oldest first.
    let weights: [WeightEntry]
    let totals: NutrientValues
    let targets: DashboardTargets
    /// Foods logged today.
    let entryCount: Int
    /// Estimate of a special day, nil on the others.
    let specialKcal: Double?
    let carry: Double
    let goal: DashboardGoalProgress?
    /// Monday → Sunday of the current week, with each day's totals and targets.
    let week: [DashboardWeekDay]
    /// Last 30 days of the energy balance page.
    let balance: [InsightBalanceDay]
    /// One flag per day of the last 30, today last.
    let weighedDays: [Bool]
    let loggedDays: [Bool]
    /// Calories of the days before today: they feed the engine, today's unfinished log does not.
    let pastKcal: Double
    private let estimatedKcal: Int

    private let history: TargetHistory
    private let overrides: WeekdayCalorieTargets

    @MainActor
    init(today: Date, profile: UserProfile?, entries: [JournalEntry], weights: [WeightEntry], checkIns: [CoachingCheckIn],
         overrides: WeekdayCalorieTargets, snapshot: CoachingSnapshot) {
        let plan = PlanStore.shared.plan
        let monday = today.adding(days: -CoachingFormat.mondayIndex(of: today)).startOfDay
        var totals: [Date: NutrientValues] = [:]
        var logged = Set<Date>(), past = 0.0, count = 0
        // Entries share a few dozen days: the calendar is asked once for each.
        var starts: [Date: Date] = [:]
        for entry in entries {
            let raw = entry.day
            let day = starts[raw] ?? raw.startOfDay
            starts[raw] = day
            logged.insert(day)
            if day >= monday { totals[day, default: NutrientValues()] += entry.nutrients }
            if day < today { past += entry.per100.calories * entry.grams / 100 }
            if day == today { count += 1 }
        }

        self.today = today
        self.profile = profile
        self.snapshot = snapshot
        self.weights = weights
        self.overrides = overrides
        history = TargetHistory(checkIns)
        self.totals = totals[today] ?? NutrientValues()
        targets = DashboardTargets(profile: profile, day: today, overrides: overrides)
        entryCount = count
        specialKcal = plan.specialDays[EngineDayKey.string(today)].map(Double.init)
        carry = overrides.carry(on: today)
        goal = DashboardGoalProgress.compute(profile: profile, checkIns: checkIns, weights: snapshot.scale, snapshot: snapshot,
                                             goalStart: plan.goalStart)
        week = (0..<7).map { offset in
            let day = monday.adding(days: offset).startOfDay
            return DashboardWeekDay(date: day, totals: totals[day] ?? NutrientValues(),
                                    targets: DashboardTargets(profile: profile, day: day, overrides: overrides),
                                    isFuture: day > today)
        }
        weighedDays = DashboardData.presence(of: Set(weights.map { $0.date.startOfDay }), count: Self.regularityDays, today: today)
        loggedDays = DashboardData.presence(of: logged, count: Self.regularityDays, today: today)
        pastKcal = past
        estimatedKcal = plan.specialDays.values.reduce(0, +)
        // Reference: ~30 days, bars ~5 pt wide on a ~12 pt pitch.
        balance = DashboardInsights.balanceDays(snapshot: snapshot, from: today.adding(days: -29).startOfDay, today: today,
                                                todayIntake: self.totals.calories,
                                                target: Self.calorieTarget(profile, history, overrides))
    }

    /// Calorie target of a past day: the check-in in effect that day when the targets changed
    /// since, else today's program (weekly distribution applied).
    var calorieTarget: (Date) -> Double { Self.calorieTarget(profile, history, overrides) }

    private static func calorieTarget(_ profile: UserProfile?, _ history: TargetHistory,
                                      _ overrides: WeekdayCalorieTargets) -> (Date) -> Double {
        let preferences = ProgramPreferences.current
        return { day in
            profile.map { history.calories(on: day, profile: $0, preferences: preferences, overrides: overrides) }
                ?? DashboardTargets(profile: nil, overrides: overrides).calories
        }
    }

    /// Changes with what the engine reads, apart from the changes that ask for a refresh themselves
    /// (weigh-ins, exceptions, imports).
    var engineKey: String {
        let past: [Double] = [today.timeIntervalSinceReferenceDate, pastKcal, Double(estimatedKcal), loggedDays.contains(true) ? 1 : 0]
        let weighIns: [Double] = [weights.last?.kg ?? 0, Double(weights.count)]
        let program: [Double] = [profile?.calorieTarget ?? 0, profile?.initialExpenditure ?? 0, profile?.expenditureAnchorKcal ?? 0]
        return (past + weighIns + program).map { String($0) }.joined(separator: "|")
    }
}
