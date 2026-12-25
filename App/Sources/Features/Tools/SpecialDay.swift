import SwiftUI

/// "Journée spéciale": the day is not logged, counts as an estimate, and is corrected afterwards.
@MainActor
enum SpecialDays {
    /// Special days older than this no longer weigh on new corrections.
    private static let memoryDays = 28
    private static let horizonDays = 60

    /// `kcal` nil: the day is counted normally again.
    static func set(_ kcal: Int?, on day: Date, profile: UserProfile, store: PlanStore? = nil, today: Date = .now) {
        let store = store ?? .shared
        var plan = store.plan
        plan.specialDays[EngineDayKey.string(day)] = kcal.map {
            min(max($0, EngineSpecialDay.allowedKcal.lowerBound), EngineSpecialDay.allowedKcal.upperBound)
        }
        store.plan = corrected(plan, profile: profile, today: today)
    }

    /// Works out the corrections again from today on. Past days keep the target they had.
    static func corrected(_ plan: AssiettePlan, profile: UserProfile, today: Date = .now) -> AssiettePlan {
        let today = today.startOfDay
        let todayKey = EngineDayKey.string(today)
        var targets = WeekdayCalorieTargets.current
        targets.dated = plan.datedTargets
        targets.corrections = [:]
        targets.carry = [:]
        func base(_ day: Date) -> Double { profile.targets(on: day, overrides: targets).calories }

        let oldest = EngineDayKey.string(today.adding(days: -memoryDays))
        let past = plan.specialDays.filter { $0.key >= oldest && $0.key < todayKey }
        var owed = past.reduce(0.0) { sum, item in
            guard let day = EngineDayKey.date(item.key) else { return sum }
            return sum + max(0, Double(item.value) - base(day))
        }
        if let first = past.keys.min() {
            owed -= plan.corrections.filter { $0.key > first && $0.key < todayKey }.reduce(0) { $0 + Double($1.value) }
        }

        let dates = (0..<horizonDays).map { today.adding(days: $0).startOfDay }
        let days = dates.map { date in
            let key = EngineDayKey.string(date)
            return EngineSpecialDay.Day(base: base(date), estimate: plan.specialDays[key].map(Double.init),
                                        isFeast: plan.datedTargets[key].map { Double($0) > profile.calorieTarget } ?? false)
        }
        let cuts = EngineSpecialDay.cuts(days, owed: owed, usual: profile.calorieTarget, floor: ProgramPreferences.current.floor.kcal)

        var plan = plan
        let kept = EngineDayKey.string(today.adding(days: -horizonDays))
        plan.corrections = plan.corrections.filter { $0.key >= kept && $0.key < todayKey }
        for (date, cut) in zip(dates, cuts) where cut > 0 { plan.corrections[EngineDayKey.string(date)] = cut }
        return plan
    }

    /// What is taken off after `day`, in one sentence; nil when nothing is.
    static func summary(_ plan: AssiettePlan, after day: Date) -> String? {
        let key = EngineDayKey.string(day)
        let next = plan.corrections.filter { $0.key > key }
        guard let cut = next.values.max(), let first = next.keys.min().flatMap({ EngineDayKey.date($0) }),
              let last = next.keys.max().flatMap({ EngineDayKey.date($0) }) else { return nil }
        if first == last { return "Correction : −\(cut) kcal le \(Formatters.shortDate(first))" }
        return "Correction : jusqu'à −\(cut) kcal/jour, du \(Formatters.shortDate(first)) au \(Formatters.shortDate(last))"
    }
}

/// Replaces the journal's remaining header on a special day: the estimate, −/+, and what follows.
struct SpecialDayBanner: View {
    let day: Date
    let kcal: Int
    let onChange: (Int) -> Void

    @State private var store = PlanStore.shared

    private var correction: String { SpecialDays.summary(store.plan, after: day) ?? "Rien à corriger ensuite" }

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Journée spéciale").font(Theme.headline).foregroundStyle(Theme.fat)
                Text(correction)
                    .font(Theme.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            stepButton("minus", label: "Moins", to: kcal - EngineSpecialDay.step)
            VStack(spacing: 0) {
                Text("≈ \(Formatters.number(Double(kcal), maxFractionDigits: 0))")
                    .font(Theme.font(17, .bold, relativeTo: .headline))
                    .contentTransition(.numericText())
                Text("kcal").font(Theme.caption).foregroundStyle(Theme.textSecondary)
            }
            .monospacedDigit()
            .fixedSize()
            stepButton("plus", label: "Plus", to: kcal + EngineSpecialDay.step)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
        .contentShape(Rectangle())
        .sensoryFeedback(.selection, trigger: kcal)
    }

    private func stepButton(_ icon: String, label: String, to value: Int) -> some View {
        Button { withAnimation(.quick) { onChange(value) } } label: { TodayRoundIcon(systemName: icon) }
            .buttonStyle(.plain)
            .disabled(!EngineSpecialDay.allowedKcal.contains(value))
            .accessibilityLabel("\(label) de calories estimées")
    }
}
