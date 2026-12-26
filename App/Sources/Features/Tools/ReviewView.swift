import SwiftData
import SwiftUI
import UIKit

/// One training week, computed by the server from its workout log and returned with each sync.
struct TrainingWeek: Codable, Equatable {
    /// "yyyy-MM-dd"
    var monday: String
    var sessions: Int
    /// Total weight lifted (kg).
    var volume: Double

    private static let storageKey = "training.weeks"

    static func stored() -> [TrainingWeek] {
        UserDefaults.standard.data(forKey: storageKey).flatMap { try? JSONDecoder().decode([TrainingWeek].self, from: $0) } ?? []
    }

    static func save(_ weeks: [TrainingWeek]) {
        if let data = try? JSONEncoder().encode(weeks) { UserDefaults.standard.set(data, forKey: storageKey) }
    }

    static func erase() { UserDefaults.standard.removeObject(forKey: storageKey) }
}

/// The last full week in one page: food, weight, training, recovery, and one decision.
struct ReviewView: View {
    private struct Week {
        var monday: Date
        var logged: [WeekBalance.Day]
        var proteinDays: Int
        var weightChange: Double?
        var weight: Double?

        var averageEaten: Double { mean(logged.map(\.eaten)) }
        var averageTarget: Double { mean(logged.map(\.base)) }
        var surplus: Double { logged.reduce(0) { $0 + $1.eaten - $1.base } }
        /// Days more than 15 % above their target.
        var peaks: [WeekBalance.Day] { logged.filter { $0.eaten > $0.base * 1.15 } }
        var peakSurplus: Double { peaks.reduce(0) { $0 + $1.eaten - $1.base } }

        private func mean(_ values: [Double]) -> Double { values.isEmpty ? 0 : values.reduce(0, +) / Double(values.count) }
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.weekdayCalorieTargets) private var overrides
    @Query private var entries: [JournalEntry]
    @Query private var weights: [WeightEntry]
    @Query(sort: \UserProfile.createdAt) private var profiles: [UserProfile]
    @State private var store = PlanStore.shared
    @Query private var checkIns: [CoachingCheckIn]
    /// Monday of the last week whose change was applied.
    @AppStorage("review.appliedWeek") private var appliedWeek = ""

    init() {
        let start = Date.now.startOfDay.adding(days: -30)
        _entries = Query(filter: #Predicate<JournalEntry> { $0.day >= start })
        _weights = Query(filter: #Predicate<WeightEntry> { $0.date >= start }, sort: \WeightEntry.date)
    }

    private var isApplied: Bool { appliedWeek == EngineDayKey.string(monday) }

    /// The current week on Sunday, the previous one the other days.
    private var monday: Date {
        let current = WeekBalance.monday(of: .now)
        return CoachingFormat.mondayIndex(of: .now) == 6 ? current : current.adding(days: -7).startOfDay
    }

    private func week(_ profile: UserProfile) -> Week {
        let days = WeekBalance.week(of: monday, eaten: WeekBalance.eaten(entries), profile: profile, targets: overrides,
                                    history: TargetHistory(checkIns))
        let logged = days.filter { $0.result.status == .counted || $0.isSpecial }
        let protein = Dictionary(grouping: entries) { $0.day.startOfDay }.mapValues { NutrientValues.sum($0.map(\.nutrients)).protein }
        let sunday = monday.adding(days: 6).startOfDay
        let byDay = ToolWeights.byDay(weights)
        return Week(monday: monday, logged: logged,
                    proteinDays: logged.filter { !$0.isSpecial && (protein[$0.date] ?? 0) >= profile.proteinTarget * 0.93 }.count,
                    weightChange: EngineRoadmap.measuredRate(byDay, on: sunday),
                    weight: EngineRoadmap.weekAverage(byDay, endingOn: sunday))
    }

    var body: some View {
        ToolPage(title: AppTool.review.title) {
            if let profile = profiles.first {
                let week = week(profile)
                if week.logged.isEmpty {
                    ToolVerdict(title: "Semaine vide", detail: "Aucun jour complet n'est noté du \(range(week.monday)).")
                } else {
                    Text("Du \(range(week.monday))").foregroundStyle(Theme.textSecondary)
                    nutrition(week, profile)
                    training(week)
                    recovery(week)
                    decision(week, profile)
                }
            }
        }
    }

    private func range(_ monday: Date) -> String {
        "\(Formatters.shortDate(monday)) au \(Formatters.shortDate(monday.adding(days: 6)))"
    }

    private func nutrition(_ week: Week, _ profile: UserProfile) -> some View {
        ToolCard {
            VStack(spacing: 0) {
                InfoRow(label: "Calories par jour", value: "\(Formatters.number(week.averageEaten, maxFractionDigits: 0)) / \(Formatters.number(week.averageTarget, maxFractionDigits: 0))")
                ForEach(week.peaks) { day in
                    InfoRow(label: "Dont \(CoachingFormat.weekdayDay(day.date))", value: Formatters.kcal(day.eaten), color: Theme.fat)
                }
                InfoRow(label: "Protéines au rendez-vous", value: "\(week.proteinDays) jours sur \(week.logged.filter { !$0.isSpecial }.count)")
                if let weight = week.weight {
                    InfoRow(label: "Poids, moyenne 7 jours",
                            value: "\(Formatters.number(weight, maxFractionDigits: 2)) kg" + (week.weightChange.map { " (\(CoachingFormat.signed($0, digits: 2)))" } ?? ""))
                }
            }
        }
    }

    @ViewBuilder
    private func training(_ week: Week) -> some View {
        let weeks = TrainingWeek.stored()
        if let current = weeks.first(where: { $0.monday == EngineDayKey.string(week.monday) }) {
            let previous = weeks.first { $0.monday == EngineDayKey.string(week.monday.adding(days: -7)) }
            ToolCard {
                VStack(spacing: 0) {
                    InfoRow(label: "Séances", value: "\(current.sessions)")
                    if let previous, previous.volume > 0, current.volume > 0 {
                        let change = (current.volume / previous.volume - 1) * 100
                        InfoRow(label: "Volume soulevé", value: "\(CoachingFormat.signed(change)) %", color: change >= 0 ? Theme.good : Theme.textPrimary)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func recovery(_ week: Week) -> some View {
        let days = HealthRecovery.stored()
        let current = days.filter { $0.day >= week.monday && $0.day < week.monday.adding(days: 7) }
        let previous = days.filter { $0.day >= week.monday.adding(days: -7) && $0.day < week.monday }
        let rows: [(String, String)] = [
            row("VFC", "ms", current.compactMap(\.hrvMs), previous.compactMap(\.hrvMs)),
            row("Pouls au repos", "bpm", current.compactMap(\.restingHeartRate), previous.compactMap(\.restingHeartRate)),
            row("Pas par jour", "", current.compactMap(\.steps), previous.compactMap(\.steps)),
            // Under three hours the night was not really recorded.
            row("Sommeil", "h", current.compactMap(\.sleepMinutes).filter { $0 >= 180 }.map { $0 / 60 },
                previous.compactMap(\.sleepMinutes).filter { $0 >= 180 }.map { $0 / 60 }, digits: 1),
        ].compactMap { $0 }
        if !rows.isEmpty {
            ToolCard {
                VStack(spacing: 0) { ForEach(rows, id: \.0) { InfoRow(label: $0.0, value: $0.1) } }
            }
        }
    }

    /// nil under four measured days: an average of one or two says nothing about the week.
    private func row(_ label: String, _ unit: String, _ now: [Double], _ before: [Double], digits: Int = 0) -> (String, String)? {
        guard now.count >= 4 else { return nil }
        func mean(_ v: [Double]) -> String { Formatters.number(v.reduce(0, +) / Double(v.count), maxFractionDigits: digits) }
        let value = unit.isEmpty ? mean(now) : "\(mean(now)) \(unit)"
        return (label, before.count >= 4 ? "\(value) (avant : \(mean(before)))" : value)
    }

    @ViewBuilder
    private func decision(_ week: Week, _ profile: UserProfile) -> some View {
        let result = EngineReview.decide(phase: store.plan.phase(on: .now), today: Date.now.startOfDay, rate: week.weightChange,
                                         surplus: week.surplus, peakSurplus: week.peakSurplus)
        let isGain = store.plan.phase(on: .now)?.isGain ?? true
        switch result {
        case .noPhase:
            ToolVerdict(title: "Pas de décision", detail: "Ajoutez votre plan dans « Cap » pour comparer la semaine au rythme visé.")
        case .wait(let date):
            ToolVerdict(title: "Ne rien changer", detail: "La phase vient de commencer : l'eau brouille encore le poids. Première décision le \(Formatters.shortDate(date)).")
        case .keep:
            ToolVerdict(title: "Garder les objectifs", detail: "Le poids suit le rythme prévu.", color: Theme.good)
        case .keepFixPeaks:
            ToolVerdict(title: "Garder les objectifs", detail: "Le poids est au-dessus du rythme prévu, mais le surplus vient surtout de \(ProfileBackup.plural(week.peaks.count, "gros jour", "gros jours")). C'est là qu'il faut agir.", color: Theme.fat)
        case .add(let kcal): change(kcal, week, profile, reason: isGain ? "Le poids monte moins vite que prévu." : "Le poids descend plus vite que prévu.")
        case .remove(let kcal): change(-kcal, week, profile, reason: isGain ? "Le poids monte plus vite que prévu." : "Le poids descend moins vite que prévu.")
        }
    }

    @ViewBuilder
    private func change(_ delta: Int, _ week: Week, _ profile: UserProfile, reason: String) -> some View {
        ToolVerdict(title: "\(CoachingFormat.signed(Double(delta))) kcal tous les jours", detail: "\(reason) Le changement porte sur les glucides. Rien ne change sans votre accord.", color: Theme.fat)
        Button(isApplied ? "Objectifs modifiés" : "Appliquer \(CoachingFormat.signed(Double(delta))) kcal") { apply(delta, profile) }
            .buttonStyle(AppButtonStyle())
            .disabled(isApplied)
    }

    private func apply(_ delta: Int, _ profile: UserProfile) {
        guard !isApplied else { return }
        let targets = CoachingProposal(calories: profile.calorieTarget + Double(delta),
                                       carbs: max(0, profile.carbsTarget + Double(delta) / 4),
                                       protein: profile.proteinTarget, fat: profile.fatTarget)
        // Recorded like any other change of program, so that past days keep the target they had.
        CoachingService.apply(targets, snapshot: CoachingService.snapshot(profile: profile, context: modelContext),
                              profile: profile, context: modelContext, kind: "program")
        for (day, kcal) in WeekdayCalorieTargets.current.values {
            WeekdayCalorieTargets.set(kcal + delta, forISOWeekday: day)
        }
        appliedWeek = EngineDayKey.string(monday)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }
}
