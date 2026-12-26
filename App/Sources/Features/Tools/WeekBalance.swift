import SwiftData
import SwiftUI

/// Weekly calorie balance (`EngineWeekCarry`): 200 kcal left on Monday are added to Tuesday's
/// target, 200 too many are taken off, until Sunday.
enum WeekBalance {
    /// Days shown with their balance; the journal is rarely opened further back.
    private static let historyDays = 35

    struct Day: Identifiable {
        var date: Date
        var base: Double
        var eaten: Double
        var result: EngineWeekCarry.Result
        var isFuture: Bool
        /// Not logged: `eaten` is an estimate, corrected apart from the balance.
        var isSpecial = false
        var id: Date { date }
    }

    static func monday(of day: Date) -> Date {
        day.startOfDay.adding(days: -CoachingFormat.mondayIndex(of: day)).startOfDay
    }

    /// The seven days of the week of `day`. Days after today get no carry: today's journal is open.
    static func week(of day: Date, eaten: [Date: Double], profile: UserProfile,
                     targets: WeekdayCalorieTargets, history: TargetHistory, special: [String: Int]? = nil,
                     today: Date = .now) -> [Day] {
        let special = special ?? AssiettePlan.stored().specialDays
        var planned = targets
        planned.carry = [:]
        let preferences = ProgramPreferences.current
        let start = monday(of: day)
        let today = today.startOfDay
        let dates = (0..<7).map { start.adding(days: $0).startOfDay }
        let bases = dates.map { history.calories(on: $0, profile: profile, preferences: preferences, overrides: planned) }
        let past = zip(dates, bases).filter { $0.0 <= today }
        let results = EngineWeekCarry.run(past.map { .init(base: $0.1, eaten: special[EngineDayKey.string($0.0)] == nil ? eaten[$0.0] : nil) }, floor: preferences.floor.kcal)
        return dates.indices.map { i in
            let logged = eaten[dates[i]] ?? 0
            let estimate = dates[i] > today ? nil : special[EngineDayKey.string(dates[i])].map(Double.init)
            return Day(date: dates[i], base: bases[i], eaten: max(logged, estimate ?? 0),
                result: i < results.count ? results[i]
                    : .init(carry: 0, target: bases[i], status: .empty, balanceAfter: 0),
                isFuture: dates[i] > today, isSpecial: special[EngineDayKey.string(dates[i])] != nil)
        }
    }

    static func eaten(_ entries: [JournalEntry]) -> [Date: Double] {
        entries.reduce(into: [:]) { $0[$1.day.startOfDay, default: 0] += $1.per100.calories * $1.grams / 100 }
    }

    /// Balance of the last weeks, per day (start of day), without the days that have none.
    static func carry(entries: [JournalEntry], checkIns: [CoachingCheckIn], profile: UserProfile?, targets: WeekdayCalorieTargets,
                      plan: AssiettePlan, today: Date) -> [Date: Double] {
        guard plan.carryEnabled, let profile, let since = plan.carrySince.flatMap({ EngineDayKey.date($0) }) else { return [:] }
        let eaten = Self.eaten(entries), history = TargetHistory(checkIns)
        var monday = max(Self.monday(of: since), Self.monday(of: today.adding(days: -historyDays)))
        var carry: [Date: Double] = [:]
        while monday <= today {
            for day in week(of: monday, eaten: eaten, profile: profile, targets: targets, history: history,
                            special: plan.specialDays, today: today) where day.result.carry != 0 {
                carry[day.date] = day.result.carry
            }
            monday = monday.adding(days: 7).startOfDay
        }
        return carry
    }
}

/// Gives every screen below it the targets of the day: weekday targets, dated targets and balance.
struct WeekBalanceModifier: ViewModifier {
    @AppStorage(WeekdayCalorieTargets.storageKey) private var weekdayData: Data?
    @AppStorage(ProgramPreferences.storageKey) private var preferences: Data?
    @AppStorage(CoachingSettings.collaborativeKey) private var collaborative = false
    @Environment(AppState.self) private var appState
    @State private var home = HomeStore.shared
    @State private var last = Last()

    /// Targets given last: food logged today changes none of them, and the screens then have nothing
    /// to do.
    private final class Last {
        private var targets = WeekdayCalorieTargets()

        func updated(_ new: WeekdayCalorieTargets) -> WeekdayCalorieTargets {
            if new != targets { targets = new }
            return targets
        }
    }

    func body(content: Content) -> some View {
        content
            .environment(\.weekdayCalorieTargets, last.updated(targets))
            // Settings live outside the store: a save does not tell about them.
            .onChange(of: weekdayData) { _, _ in home.refresh() }
            .onChange(of: preferences) { _, _ in home.refresh() }
            .onChange(of: collaborative) { _, _ in home.refresh() }
            .onChange(of: PlanStore.shared.plan) { _, _ in home.refresh() }
            .onChange(of: appState.today) { _, _ in home.refresh() }
    }

    private var targets: WeekdayCalorieTargets {
        let plan = PlanStore.shared.plan
        var targets = WeekdayCalorieTargets(data: weekdayData, plan: plan)
        if plan.carryEnabled { targets.carry = home.carry }
        return targets
    }
}

/// "2 000 +200": the planned target, then what the week adds or takes off.
struct CarryLabel: View {
    let target: Double
    let carry: Double
    var size: CGFloat = 12

    static func isShown(_ carry: Double) -> Bool { abs(carry) >= 0.5 }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(Formatters.number(target - carry, maxFractionDigits: 0))
                .font(Theme.font(size, .regular, relativeTo: .caption))
                .foregroundStyle(Theme.textSecondary)
            Text(CoachingFormat.signed(carry))
                .font(Theme.font(size - 1, .bold, relativeTo: .caption2))
                .foregroundStyle(carry > 0 ? Theme.good : Theme.protein)
                .baselineOffset(size * 0.32)
        }
        .monospacedDigit()
        .lineLimit(1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Objectif prévu \(Formatters.kcal(target - carry)), report de la semaine \(CoachingFormat.signed(carry)) kilocalories")
    }
}

/// The week day by day: planned target, balance, eaten, and the switch.
struct WeekBalanceView: View {
    @Environment(\.weekdayCalorieTargets) private var targets
    @Query private var entries: [JournalEntry]
    @Query private var checkIns: [CoachingCheckIn]
    @Query(sort: \UserProfile.createdAt) private var profiles: [UserProfile]
    @State private var store = PlanStore.shared

    init() {
        let start = Date.now.startOfDay.adding(days: -7)
        _entries = Query(filter: #Predicate<JournalEntry> { $0.day >= start })
    }

    var body: some View {
        ToolPage(title: "Ma semaine") {
            if let profile = profiles.first {
                let days = WeekBalance.week(of: .now, eaten: WeekBalance.eaten(entries), profile: profile, targets: targets,
                                            history: TargetHistory(checkIns))
                summary(days)
                ToolCard {
                    VStack(spacing: 0) {
                        ForEach(days) { row($0) }
                    }
                }
                // The correction may run past Sunday, out of this screen.
                if let correction = SpecialDays.summary(store.plan, after: .now) {
                    ToolNote("Journées spéciales. \(correction)")
                }
            }
            ToolCard {
                Toggle(isOn: $store.plan.carryEnabled) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Reporter les calories").font(Theme.headline)
                        Text("Ce que vous n'avez pas mangé s'ajoute au jour suivant, ce que vous avez mangé en trop se retire. Tout repart de zéro le lundi.")
                            .font(Theme.caption)
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
            }
            ToolNote("Un jour sans repas noté ne change rien. Un jour noté à moins de 40 % de son objectif est considéré comme inachevé et ne compte pas non plus.")
        }
    }

    private func summary(_ days: [WeekBalance.Day]) -> some View {
        let today = days.last { !$0.isFuture }
        let carry = store.plan.carryEnabled ? today?.result.carry ?? 0 : 0
        let total = (today?.base ?? 0) + carry
        return ToolCard {
            VStack(alignment: .leading, spacing: 6) {
                Text("Objectif d'aujourd'hui").font(Theme.callout).foregroundStyle(Theme.textSecondary)
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(Formatters.kcal(total)).font(Theme.font(28, .bold, relativeTo: .title)).monospacedDigit()
                    if CarryLabel.isShown(carry) { CarryLabel(target: total, carry: carry, size: 16) }
                }
                Text("Semaine : \(Formatters.number(days.reduce(0) { $0 + $1.eaten }, maxFractionDigits: 0)) sur \(Formatters.kcal(days.reduce(0) { $0 + $1.base }))")
                    .font(Theme.callout).foregroundStyle(Theme.textSecondary).monospacedDigit()
            }
        }
    }

    private func row(_ day: WeekBalance.Day) -> some View {
        let isToday = Calendar.current.isDateInToday(day.date)
        let carry = store.plan.carryEnabled ? day.result.carry : 0
        return HStack(spacing: 8) {
            Text(CoachingFormat.capitalized(CoachingFormat.shortWeekdayDay(day.date)))
                .font(Theme.font(14, isToday ? .bold : .regular, relativeTo: .subheadline))
                .foregroundStyle(day.isFuture ? Theme.textTertiary : Theme.textPrimary)
            Spacer(minLength: 4)
            if CarryLabel.isShown(carry) {
                CarryLabel(target: day.base + carry, carry: carry, size: 13)
            }
            VStack(alignment: .trailing, spacing: 1) {
                Text(Formatters.number(day.base + carry, maxFractionDigits: 0))
                    .font(Theme.font(15, .bold, relativeTo: .body))
                Text(detail(day))
                    .font(Theme.font(11, .regular, relativeTo: .caption2))
                    .foregroundStyle(Theme.textTertiary)
            }
            .frame(width: 104, alignment: .trailing)
        }
        .monospacedDigit()
        .padding(.vertical, 9)
        .overlay(alignment: .bottom) {
            if CoachingFormat.mondayIndex(of: day.date) < 6 {
                Rectangle().fill(Theme.separator).frame(height: Theme.hairline)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func detail(_ day: WeekBalance.Day) -> String {
        if day.isSpecial { return day.isFuture ? "spéciale" : "spéciale ≈ \(Formatters.number(day.eaten, maxFractionDigits: 0))" }
        if day.isFuture {
            let cut = store.plan.corrections[EngineDayKey.string(day.date)] ?? 0
            return cut > 0 ? "correction −\(cut)" : "prévu"
        }
        if Calendar.current.isDateInToday(day.date) { return "mangé \(Formatters.number(day.eaten, maxFractionDigits: 0))" }
        switch day.result.status {
        case .counted: return "mangé \(Formatters.number(day.eaten, maxFractionDigits: 0))"
        case .empty: return "rien de noté"
        case .incomplete: return "journal inachevé"
        }
    }
}
