import Foundation

/// Everything Accueil shows, worked out in the background after a save (`HomeStore`). Swiping a page,
/// typing on the keypad or playing the opening animation then only draws.
struct DashboardDigest: Equatable, Sendable {
    static let regularityDays = 30

    let today: Date
    let snapshot: CoachingSnapshot
    /// Latest weigh-ins, oldest first, with their time.
    let weights: [ProgressChartPoint]
    let goalKind: WeightGoal?
    let targetKg: Double?
    let profileKg: Double?
    /// Planned weekly change of the current goal (kg, positive).
    let weeklyRateKg: Double
    /// Something is logged for this morning.
    let hasBreakfast: Bool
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
    /// Calorie target of each day of `snapshot` (the program in effect that day).
    let dayTargets: [Date: Double]
    /// Changes with what the engine reads, apart from the changes that ask for a refresh themselves
    /// (weigh-ins, exceptions, backups).
    let engineKey: String

    /// On the thread of the objects given; keeps none of them.
    init(today: Date, profile: UserProfile?, entries: [JournalEntry], weights: [ProgressChartPoint], checkIns: [CoachingCheckIn],
         overrides: WeekdayCalorieTargets, plan: AssiettePlan, snapshot: CoachingSnapshot) {
        let monday = today.adding(days: -CoachingFormat.mondayIndex(of: today)).startOfDay
        var totals: [Date: NutrientValues] = [:]
        var logged = Set<Date>(), past = 0.0, count = 0, breakfast = false
        // Entries share a few dozen days: the calendar is asked once for each.
        var starts: [Date: Date] = [:]
        for entry in entries {
            let raw = entry.day
            let day = starts[raw] ?? raw.startOfDay
            starts[raw] = day
            logged.insert(day)
            if day >= monday { totals[day, default: NutrientValues()] += entry.nutrients }
            if day < today { past += entry.per100.calories * entry.grams / 100 }
            if day == today {
                count += 1
                if entry.meal == .breakfast { breakfast = true }
            }
        }

        self.today = today
        self.snapshot = snapshot
        self.weights = weights
        goalKind = profile?.goal
        targetKg = profile?.targetWeightKg
        profileKg = profile?.weightKg
        if let profile, profile.goal != .maintain {
            weeklyRateKg = CoachingService.weeklyKg(ratePercent: profile.effectiveRatePercent, weightKg: snapshot.trendKg ?? profile.weightKg)
        } else {
            weeklyRateKg = 0
        }
        hasBreakfast = breakfast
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

        let history = TargetHistory(checkIns), preferences = ProgramPreferences.current, usual = targets.calories
        var dayTargets: [Date: Double] = [:]
        for day in snapshot.days {
            dayTargets[day.date] = profile.map { history.calories(on: day.date, profile: $0, preferences: preferences, overrides: overrides) } ?? usual
        }
        self.dayTargets = dayTargets
        // Reference: ~30 days, bars ~5 pt wide on a ~12 pt pitch.
        balance = DashboardInsights.balanceDays(snapshot: snapshot, from: today.adding(days: -29).startOfDay, today: today,
                                                todayIntake: self.totals.calories, target: { dayTargets[$0] ?? usual })

        let estimated = Double(plan.specialDays.values.reduce(0, +))
        let journal: [Double] = [today.timeIntervalSinceReferenceDate, past, estimated, entries.isEmpty ? 0 : 1, Double(checkIns.count)]
        let weighIns: [Double] = [weights.last?.value ?? 0, Double(weights.count)]
        let program: [Double] = [profile?.calorieTarget ?? 0, profile?.initialExpenditure ?? 0, profile?.expenditureAnchorKcal ?? 0]
        engineKey = (journal + weighIns + program).map { String($0) }.joined(separator: "|")
    }

    var calorieTarget: (Date) -> Double {
        let known = dayTargets, usual = targets.calories
        return { known[$0] ?? usual }
    }
}
