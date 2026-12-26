import AppIntents
import SwiftData
import SwiftUI

/// What is left to eat today, weekly balance included.
@MainActor
struct RemainingToday {
    var target: NutrientValues
    var left: NutrientValues

    init(profile: UserProfile, entries: [JournalEntry], overrides: WeekdayCalorieTargets) {
        let today = Date.now.startOfDay
        target = profile.targets(on: today, overrides: overrides)
        let eaten = NutrientValues.sum(entries.filter { $0.day.startOfDay == today }.map(\.nutrients))
        left = target + eaten.scaled(by: -1)
    }

    /// For the shortcuts, which run without any screen.
    init?(context: ModelContext) throws {
        guard let profile = try context.fetch(FetchDescriptor<UserProfile>(sortBy: [SortDescriptor(\.createdAt)])).first else { return nil }
        let start = Date.now.startOfDay.adding(days: -7)
        let entries = try context.fetch(FetchDescriptor<JournalEntry>(predicate: #Predicate { $0.day >= start }))
        let overrides = try Self.overrides(profile: profile, entries: entries, context: context)
        self.init(profile: profile, entries: entries, overrides: overrides)
    }

    /// Targets with this week's balance, as `WeekBalanceModifier` gives them to the screens.
    static func overrides(profile: UserProfile, entries: [JournalEntry], context: ModelContext) throws -> WeekdayCalorieTargets {
        var overrides = WeekdayCalorieTargets.current
        if PlanStore.shared.plan.carryEnabled, let since = PlanStore.shared.plan.carrySince, since <= EngineDayKey.string(.now) {
            let history = TargetHistory(try context.fetch(FetchDescriptor<CoachingCheckIn>()))
            for day in WeekBalance.week(of: .now, eaten: WeekBalance.eaten(entries), profile: profile, targets: overrides, history: history) {
                overrides.carry[day.date] = day.result.carry
            }
        }
        return overrides
    }
}

struct RemainingIntent: AppIntent {
    static var title: LocalizedStringResource = "Reste du jour"
    static var description = IntentDescription("Donne les calories et les macros restantes aujourd'hui.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let context = AssietteStore.container.mainContext
        // What was logged from the widget and not collected yet counts too.
        WidgetInbox.collect(into: context)
        guard let left = try RemainingToday(context: context)?.left else {
            return .result(dialog: "Ouvrez Assiette une première fois.")
        }
        let number = { (value: Double) in Formatters.number(value, maxFractionDigits: 0) }
        return .result(dialog: "Il reste \(number(left.calories)) kilocalories : \(number(left.carbs)) grammes de glucides, \(number(left.protein)) de protéines et \(number(left.fat)) de lipides.")
    }
}

struct LogBreakfastIntent: AppIntent {
    static var title: LocalizedStringResource = "Noter mon petit-déj habituel"
    static var description = IntentDescription("Note en une fois les aliments habituels du matin.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let context = AssietteStore.container.mainContext
        WidgetInbox.collect(into: context)
        let start = Date.now.startOfDay.adding(days: -21)
        let entries = try context.fetch(FetchDescriptor<JournalEntry>(predicate: #Predicate { $0.day >= start }))
        let today = Date.now.startOfDay
        // Asking twice must not log breakfast twice.
        if entries.contains(where: { $0.day.startOfDay == today && $0.meal == .breakfast }) {
            return .result(dialog: "Un petit-déj est déjà noté aujourd'hui.")
        }
        let foods = UsualBreakfast.foods(from: entries).filter(\.isOn)
        guard !foods.isEmpty else { return .result(dialog: "Pas encore assez de petits-déj notés pour connaître votre habitude.") }
        UsualBreakfast.log(foods, in: context)
        let kcal = Formatters.number(foods.reduce(0) { $0 + $1.kcal }, maxFractionDigits: 0)
        return .result(dialog: "Noté : \(foods.map(\.item.name).joined(separator: ", ")). \(kcal) kilocalories.")
    }
}

struct AssietteShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: LogBreakfastIntent(), phrases: ["Noter mon petit-déj dans \(.applicationName)"],
                    shortTitle: "Petit-déj habituel", systemImageName: "sunrise")
        AppShortcut(intent: RemainingIntent(), phrases: ["Combien il me reste dans \(.applicationName)"],
                    shortTitle: "Reste du jour", systemImageName: "flame")
    }
}
